// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ISwapAdapter} from "./interfaces/ISwapAdapter.sol";
import {OracleRegistry} from "./OracleRegistry.sol";

/// @notice The parts of the factory a vault reads at call time (so the protocol can change the
///         swap venue or treasury without migrating vaults).
interface IBasketFactoryView {
    function swapAdapter() external view returns (address);
    function treasury() external view returns (address);
}

/// @title BasketVault
/// @notice One basket of tokenized stocks. The vault is itself an ERC-20: one share is a claim on
///         a fixed, publicly readable quantity of every token in the basket.
///
/// @dev HOW IT WORKS
///
///      Unitised backing. `unitsPerShare[token]` is the raw amount of `token` that backs one
///      whole share (1e18). It only changes when the creator rebalances. Because backing is a
///      fixed recipe rather than "your slice of whatever the vault is worth", minting and
///      burning never need a price oracle:
///        - deposit: the vault buys exactly the recipe for the shares being minted, paying with
///          the investor's USDC, and refunds what it did not spend.
///        - redeem:  the vault sells exactly the recipe for the shares being burned and pays out
///          the USDC it actually received.
///      Solvency invariant, for every constituent:
///          freeBalance(token) >= unitsPerShare[token] * totalSupply / 1e18
///      Deposits round the recipe up and redemptions round it down, so rounding dust accrues to
///      the vault and is folded into the recipe at the next rebalance.
///
///      Profit-share fee. The vault records what every holder paid, in USDC (`costBasis`). When
///      shares are redeemed the creator earns `performanceFeeBps` of the realised profit on
///      those shares, and nothing if they are redeemed at a loss:
///          profit = max(0, proceeds - costBasisOfSharesRedeemed)
///          fee    = profit * performanceFeeBps / 10_000
///      A fixed slice of that fee (`protocolFeeShareBps`) goes to the protocol treasury. Fees are
///      accrued inside the vault and claimed later (pull payments), so a problem with the
///      creator's address can never block a redemption. There is no entry fee and no exit fee.
///      Cost basis travels with shares when they are transferred, so moving shares to another
///      wallet does not reset or dodge the fee.
///
///      Holding fee. The creator may also charge an annual fee on everything the basket holds,
///      like an ETF's expense ratio, and may change it at any time within MAX_MANAGEMENT_FEE_BPS.
///      A cut applies at once; a rise only takes effect FEE_INCREASE_DELAY after it is announced,
///      so holders can see it coming and leave first. The fee is taken in kind: a time-pro-rata
///      slice of every holding moves into the accrued fees (split with the protocol like the
///      profit share) and the per-share recipe shrinks to match:
///          fraction = managementFeeBps * elapsed / (10_000 * 365 days)
///      It accrues at most once per MIN_FEE_ACCRUAL_INTERVAL, before every deposit, redemption
///      and rebalance, so a new investor never pays for time before they joined.
///
///      Rebalancing. Only the creator can trade the vault's holdings, only into tokens the
///      oracle registry supports, only through the protocol's swap adapter, and every trade must
///      execute within `rebalanceSlippageBps` of the oracle price using a fresh feed answer.
///      The creator can never withdraw assets: the only way value leaves the vault is a
///      redemption by a shareholder or a fee claim.
contract BasketVault is ERC20, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ------------------------------------------------------------------------------------------
    // Types
    // ------------------------------------------------------------------------------------------

    struct InitParams {
        string name;
        string symbol;
        string description;
        address creator;
        address baseAsset;
        address oracle;
        address[] tokens;
        uint256[] unitsPerShare;
        uint16 performanceFeeBps;
        uint16 managementFeeBps;
        uint16 protocolFeeShareBps;
        uint16 rebalanceSlippageBps;
        uint32 rebalanceCooldown;
    }

    /// @notice One leg of a rebalance: sell `amountIn` of `tokenIn` for `tokenOut`.
    struct Trade {
        address tokenIn; // must already be a constituent
        address tokenOut; // must be supported by the oracle registry
        uint256 amountIn; // type(uint256).max means "the vault's whole balance"
        uint256 minAmountOut; // creator's own slippage limit, on top of the oracle bound
        bytes data; // routing hint forwarded to the swap adapter
    }

    // ------------------------------------------------------------------------------------------
    // Constants and immutables
    // ------------------------------------------------------------------------------------------

    uint256 public constant BPS = 10_000;
    uint256 public constant SHARE_UNIT = 1e18;
    /// @notice Upper bound on basket size. Keeps deposit and redeem gas bounded.
    uint256 public constant MAX_TOKENS = 12;
    /// @notice Hard cap on the annual holding fee (2% a year).
    uint16 public constant MAX_MANAGEMENT_FEE_BPS = 200;
    /// @notice Notice period before a holding-fee rise takes effect.
    uint256 public constant FEE_INCREASE_DELAY = 7 days;
    /// @notice The holding fee is charged at most this often. Keeps rounding from erasing the fee
    ///         on busy baskets; a holder entering or leaving inside one interval gains or loses
    ///         at most an hour of fee.
    uint256 public constant MIN_FEE_ACCRUAL_INTERVAL = 1 hours;
    uint256 public constant YEAR = 365 days;

    address public immutable factory;
    /// @notice The currency investors pay and are paid in (USDC).
    IERC20 public immutable baseAsset;
    OracleRegistry public immutable oracle;
    /// @notice Share of realised profit paid as a fee, in basis points. Fixed forever at creation.
    uint16 public immutable performanceFeeBps;
    /// @notice Share of that fee that goes to the protocol treasury. Fixed forever at creation.
    uint16 public immutable protocolFeeShareBps;
    /// @notice Maximum loss versus oracle value the creator may accept on a rebalance trade.
    uint16 public immutable rebalanceSlippageBps;
    /// @notice Minimum time between two rebalances, in seconds.
    uint32 public immutable rebalanceCooldown;
    uint64 public immutable createdAt;

    // ------------------------------------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------------------------------------

    /// @notice Human-readable investment thesis, stored on-chain so it cannot be quietly edited.
    string public description;

    /// @notice Manages the basket and receives the creator share of fees.
    address public creator;
    address public pendingCreator;

    address[] private _tokens;
    mapping(address token => bool) public isConstituent;
    /// @notice Raw amount of `token` backing one whole share (1e18 share units).
    mapping(address token => uint256) public unitsPerShare;

    /// @notice What `account` paid for the shares it currently holds, in base-asset units.
    mapping(address account => uint256) public costBasis;
    uint256 public totalCostBasis;

    /// @notice Fees earned but not yet claimed, per token. Base asset for cash redemptions,
    ///         basket tokens for in-kind redemptions. Excluded from the vault's backing.
    mapping(address token => uint256) public accruedCreatorFees;
    mapping(address token => uint256) public accruedProtocolFees;

    /// @notice Running totals for transparency, in base-asset units (in-kind fees are counted at
    ///         their oracle value on the day they were charged).
    uint256 public lifetimeCreatorFees;
    uint256 public lifetimeProtocolFees;
    uint256 public lifetimeDeposits;
    uint256 public lifetimeRedemptions;

    uint64 public lastRebalanceAt;
    uint32 public rebalanceCount;

    /// @notice Annual holding fee in force, in basis points of the basket's holdings.
    uint16 public managementFeeBps;
    /// @notice An announced rise, and when it takes effect (0 when none is pending).
    uint16 public pendingManagementFeeBps;
    uint64 public pendingManagementFeeAt;
    /// @notice When the holding fee was last charged.
    uint64 public lastFeeAccrual;

    // ------------------------------------------------------------------------------------------
    // Events
    // ------------------------------------------------------------------------------------------

    event Deposited(address indexed payer, address indexed receiver, uint256 shares, uint256 baseSpent);
    /// @param grossProceeds USDC raised by selling the redeemed backing
    /// @param costBasisRedeemed what the holder originally paid for the redeemed shares
    /// @param creatorFee creator's part of the performance fee
    /// @param protocolFee protocol's part of the performance fee
    /// @param netProceeds USDC sent to the receiver (grossProceeds - creatorFee - protocolFee)
    event Redeemed(
        address indexed holder,
        address indexed receiver,
        uint256 shares,
        uint256 grossProceeds,
        uint256 costBasisRedeemed,
        uint256 creatorFee,
        uint256 protocolFee,
        uint256 netProceeds
    );
    /// @param oracleValue oracle value of the redeemed backing, in base-asset units
    /// @param feeValue oracle value of the tokens withheld as the performance fee
    event RedeemedInKind(
        address indexed holder,
        address indexed receiver,
        uint256 shares,
        uint256 oracleValue,
        uint256 costBasisRedeemed,
        uint256 feeValue
    );
    event CostBasisMoved(address indexed from, address indexed to, uint256 shares, uint256 costBasis);
    event TradeExecuted(
        address indexed tokenIn,
        address indexed tokenOut,
        uint256 amountIn,
        uint256 amountOut,
        uint256 oracleValueIn,
        uint256 oracleValueOut
    );
    event Rebalanced(uint256 indexed rebalanceId, address[] tokens, uint256[] unitsPerShare);
    event CreatorFeesClaimed(address indexed creator, address indexed token, uint256 amount);
    event ProtocolFeesClaimed(address indexed treasury, address indexed token, uint256 amount);
    /// @param fraction share of every holding taken, 1e18 = 100%
    /// @param value oracle value of what was taken, in base-asset units
    event ManagementFeeCharged(uint256 fraction, uint256 value, uint256 creatorValue, uint256 protocolValue);
    event ManagementFeeChangeScheduled(uint16 currentBps, uint16 newBps, uint256 effectiveAt);
    event ManagementFeeChanged(uint16 previousBps, uint16 newBps);
    event CreatorTransferStarted(address indexed creator, address indexed pendingCreator);
    event CreatorTransferred(address indexed previousCreator, address indexed newCreator);

    // ------------------------------------------------------------------------------------------
    // Errors
    // ------------------------------------------------------------------------------------------

    error NotCreator();
    error NotPendingCreator();
    error ZeroShares();
    error ZeroAddress();
    error InvalidComposition();
    error SwapDataLengthMismatch();
    error MaxBaseInExceeded();
    error ShortDelivery(address token);
    error InsufficientOutput(uint256 baseOut, uint256 minBaseOut);
    error NoSupply();
    error CooldownActive(uint256 nextRebalanceAt);
    error NotConstituent(address token);
    error UnsupportedToken(address token);
    error SameToken();
    error AmountExceedsBalance(address token);
    error TradeBelowMinimum(uint256 amountOut, uint256 minAmountOut);
    error OracleSlippageExceeded(uint256 oracleValueIn, uint256 oracleValueOut);
    error TooManyTokens();
    error FeeTooHigh();

    modifier onlyCreator() {
        if (msg.sender != creator) revert NotCreator();
        _;
    }

    // ------------------------------------------------------------------------------------------
    // Construction (deployed by BasketFactory only)
    // ------------------------------------------------------------------------------------------

    constructor(InitParams memory p) ERC20(p.name, p.symbol) {
        uint256 n = p.tokens.length;
        if (n == 0 || n > MAX_TOKENS || n != p.unitsPerShare.length) revert InvalidComposition();
        if (p.creator == address(0)) revert ZeroAddress();

        factory = msg.sender;
        baseAsset = IERC20(p.baseAsset);
        oracle = OracleRegistry(p.oracle);
        performanceFeeBps = p.performanceFeeBps;
        if (p.managementFeeBps > MAX_MANAGEMENT_FEE_BPS) revert FeeTooHigh();
        managementFeeBps = p.managementFeeBps;
        lastFeeAccrual = uint64(block.timestamp);
        emit ManagementFeeChanged(0, p.managementFeeBps);
        protocolFeeShareBps = p.protocolFeeShareBps;
        rebalanceSlippageBps = p.rebalanceSlippageBps;
        rebalanceCooldown = p.rebalanceCooldown;
        createdAt = uint64(block.timestamp);
        description = p.description;
        creator = p.creator;

        for (uint256 i; i < n; ++i) {
            address token = p.tokens[i];
            if (token == address(0) || isConstituent[token] || p.unitsPerShare[i] == 0) revert InvalidComposition();
            isConstituent[token] = true;
            unitsPerShare[token] = p.unitsPerShare[i];
            _tokens.push(token);
        }
        emit Rebalanced(0, p.tokens, p.unitsPerShare);
    }

    // ------------------------------------------------------------------------------------------
    // Investing
    // ------------------------------------------------------------------------------------------

    /// @notice Buy `shares` of the basket with USDC.
    /// @dev The caller approves this vault for `maxBaseIn` USDC first. The vault buys the exact
    ///      backing for `shares` and refunds whatever it did not spend, so `maxBaseIn` is the
    ///      investor's slippage limit, not the price.
    /// @param shares Amount of basket shares to mint (18 decimals).
    /// @param maxBaseIn Most USDC the caller is willing to spend.
    /// @param receiver Address that receives the shares and their cost basis.
    /// @param swapData Optional routing hints, one per constituent in `getTokens()` order.
    ///        Pass an empty array to use the adapter's default route for every token.
    /// @return baseSpent USDC actually spent, which becomes the receiver's cost basis.
    function deposit(uint256 shares, uint256 maxBaseIn, address receiver, bytes[] calldata swapData)
        external
        nonReentrant
        returns (uint256 baseSpent)
    {
        if (shares == 0) revert ZeroShares();
        if (receiver == address(0)) revert ZeroAddress();
        _accrueManagementFee();
        uint256 n = _tokens.length;
        if (swapData.length != 0 && swapData.length != n) revert SwapDataLengthMismatch();

        IERC20 base = baseAsset;
        uint256 baseBefore = base.balanceOf(address(this));
        base.safeTransferFrom(msg.sender, address(this), maxBaseIn);

        address adapter = IBasketFactoryView(factory).swapAdapter();

        // USDC that stays in the vault because USDC itself is a constituent (a cash sleeve).
        uint256 baseKept;
        for (uint256 i; i < n; ++i) {
            address token = _tokens[i];
            uint256 need = Math.mulDiv(unitsPerShare[token], shares, SHARE_UNIT, Math.Rounding.Ceil);
            if (token == address(base)) {
                baseKept = need;
                continue;
            }
            // The adapter may spend at most what is left of the caller's own USDC.
            uint256 budget = base.balanceOf(address(this)) - baseBefore;
            uint256 tokenBefore = IERC20(token).balanceOf(address(this));
            base.forceApprove(adapter, budget);
            ISwapAdapter(adapter)
                .swapExactOut(
                    address(base), token, need, budget, address(this), swapData.length == 0 ? bytes("") : swapData[i]
                );
            // Never trust the adapter: check what actually arrived.
            if (IERC20(token).balanceOf(address(this)) - tokenBefore < need) revert ShortDelivery(token);
        }
        base.forceApprove(adapter, 0);

        // Whatever is left of the caller's USDC beyond the cash sleeve goes straight back.
        uint256 baseNow = base.balanceOf(address(this));
        if (baseNow < baseBefore + baseKept) revert MaxBaseInExceeded();
        uint256 refund = baseNow - baseBefore - baseKept;
        baseSpent = maxBaseIn - refund;

        costBasis[receiver] += baseSpent;
        totalCostBasis += baseSpent;
        lifetimeDeposits += baseSpent;
        _mint(receiver, shares);

        if (refund != 0) base.safeTransfer(msg.sender, refund);
        emit Deposited(msg.sender, receiver, shares, baseSpent);
    }

    /// @notice Sell `shares` back to USDC.
    /// @dev The vault sells the backing of the redeemed shares, takes the performance fee out of
    ///      the realised profit (if any) and pays the rest to `receiver`.
    /// @param shares Amount of the caller's shares to burn.
    /// @param minBaseOut Least USDC the caller accepts after fees (slippage limit).
    /// @param receiver Address that receives the USDC.
    /// @param swapData Optional routing hints, one per constituent in `getTokens()` order.
    /// @return baseOut USDC paid to `receiver`.
    /// @return fee Total performance fee charged (creator part + protocol part).
    function redeem(uint256 shares, uint256 minBaseOut, address receiver, bytes[] calldata swapData)
        external
        nonReentrant
        returns (uint256 baseOut, uint256 fee)
    {
        if (receiver == address(0)) revert ZeroAddress();
        _accrueManagementFee();
        uint256 n = _tokens.length;
        if (swapData.length != 0 && swapData.length != n) revert SwapDataLengthMismatch();

        uint256 basisRedeemed = _burnWithBasis(msg.sender, shares);

        IERC20 base = baseAsset;
        address adapter = IBasketFactoryView(factory).swapAdapter();
        uint256 gross;
        for (uint256 i; i < n; ++i) {
            address token = _tokens[i];
            uint256 amount = Math.mulDiv(unitsPerShare[token], shares, SHARE_UNIT);
            if (amount == 0) continue;
            if (token == address(base)) {
                gross += amount;
                continue;
            }
            uint256 baseBefore = base.balanceOf(address(this));
            IERC20(token).forceApprove(adapter, amount);
            // No per-leg minimum: the investor's protection is `minBaseOut` on the total.
            ISwapAdapter(adapter)
                .swapExactIn(
                    token, address(base), amount, 0, address(this), swapData.length == 0 ? bytes("") : swapData[i]
                );
            IERC20(token).forceApprove(adapter, 0);
            gross += base.balanceOf(address(this)) - baseBefore;
        }

        (uint256 creatorFee, uint256 protocolFee) = _splitFee(gross, basisRedeemed);
        fee = creatorFee + protocolFee;
        baseOut = gross - fee;
        if (baseOut < minBaseOut) revert InsufficientOutput(baseOut, minBaseOut);

        if (fee != 0) {
            accruedCreatorFees[address(base)] += creatorFee;
            accruedProtocolFees[address(base)] += protocolFee;
            lifetimeCreatorFees += creatorFee;
            lifetimeProtocolFees += protocolFee;
        }
        lifetimeRedemptions += gross;

        base.safeTransfer(receiver, baseOut);
        emit Redeemed(msg.sender, receiver, shares, gross, basisRedeemed, creatorFee, protocolFee, baseOut);
    }

    /// @notice Withdraw the underlying tokens themselves instead of USDC.
    /// @dev The escape hatch: it performs no swaps, so it works even if DEX liquidity is gone or
    ///      the swap adapter is broken. The performance fee is still owed, so the redeemed
    ///      backing is valued at the oracle's last price and the same fraction of every token is
    ///      withheld as the fee.
    /// @return tokens The tokens sent, in `getTokens()` order.
    /// @return amounts Amount of each token sent to `receiver`, after the fee.
    function redeemInKind(uint256 shares, address receiver)
        external
        nonReentrant
        returns (address[] memory tokens, uint256[] memory amounts)
    {
        if (receiver == address(0)) revert ZeroAddress();
        _accrueManagementFee();
        uint256 basisRedeemed = _burnWithBasis(msg.sender, shares);

        tokens = _tokens;
        uint256 n = tokens.length;
        amounts = new uint256[](n);
        uint256 value;
        for (uint256 i; i < n; ++i) {
            amounts[i] = Math.mulDiv(unitsPerShare[tokens[i]], shares, SHARE_UNIT);
            value += oracle.quote(tokens[i], amounts[i]);
        }

        (uint256 creatorFee, uint256 protocolFee) = _splitFee(value, basisRedeemed);
        uint256 fee = creatorFee + protocolFee;
        if (fee != 0) {
            lifetimeCreatorFees += creatorFee;
            lifetimeProtocolFees += protocolFee;
        }

        for (uint256 i; i < n; ++i) {
            if (fee != 0) {
                // Withhold fee/value of each token, split between creator and protocol.
                uint256 withheld = Math.mulDiv(amounts[i], fee, value);
                uint256 toProtocol = Math.mulDiv(withheld, protocolFee, fee);
                accruedProtocolFees[tokens[i]] += toProtocol;
                accruedCreatorFees[tokens[i]] += withheld - toProtocol;
                amounts[i] -= withheld;
            }
            if (amounts[i] != 0) IERC20(tokens[i]).safeTransfer(receiver, amounts[i]);
        }
        emit RedeemedInKind(msg.sender, receiver, shares, value, basisRedeemed, fee);
    }

    // ------------------------------------------------------------------------------------------
    // Creator: rebalancing
    // ------------------------------------------------------------------------------------------

    /// @notice Change what the basket holds by trading its tokens for other supported tokens.
    /// @dev Guard rails:
    ///      - every trade sells a current constituent and buys an oracle-supported token;
    ///      - every trade is bounded twice: by the creator's `minAmountOut`, and by the oracle
    ///        (value received >= value sold less `rebalanceSlippageBps`), using fresh prices;
    ///      - at most one rebalance per `rebalanceCooldown`;
    ///      - nothing can be sent out of the vault, trades settle to the vault itself.
    ///      Afterwards the per-share recipe is recomputed from what the vault actually holds.
    ///      To route A -> B, sell A for USDC and then buy B with that USDC in the same call.
    function rebalance(Trade[] calldata trades) external onlyCreator nonReentrant {
        _accrueManagementFee();
        uint256 supply = totalSupply();
        if (supply == 0) revert NoSupply();
        if (lastRebalanceAt != 0 && block.timestamp < uint256(lastRebalanceAt) + rebalanceCooldown) {
            revert CooldownActive(uint256(lastRebalanceAt) + rebalanceCooldown);
        }

        address adapter = IBasketFactoryView(factory).swapAdapter();
        for (uint256 i; i < trades.length; ++i) {
            _executeTrade(adapter, trades[i]);
        }

        // Recompute the recipe from real balances and drop tokens that were sold out.
        uint256 n = _tokens.length;
        address[] memory kept = new address[](n);
        uint256[] memory units = new uint256[](n);
        uint256 count;
        for (uint256 i; i < n; ++i) {
            address token = _tokens[i];
            uint256 u = Math.mulDiv(_freeBalance(token), SHARE_UNIT, supply);
            if (u == 0) {
                isConstituent[token] = false;
                unitsPerShare[token] = 0;
            } else {
                unitsPerShare[token] = u;
                kept[count] = token;
                units[count] = u;
                ++count;
            }
        }
        if (count == 0) revert InvalidComposition();
        if (count > MAX_TOKENS) revert TooManyTokens();
        assembly ("memory-safe") {
            mstore(kept, count)
            mstore(units, count)
        }
        _tokens = kept;

        lastRebalanceAt = uint64(block.timestamp);
        emit Rebalanced(++rebalanceCount, kept, units);
    }

    function _executeTrade(address adapter, Trade calldata t) private {
        if (!isConstituent[t.tokenIn]) revert NotConstituent(t.tokenIn);
        if (t.tokenIn == t.tokenOut) revert SameToken();
        if (!isConstituent[t.tokenOut]) {
            if (!oracle.isSupported(t.tokenOut)) revert UnsupportedToken(t.tokenOut);
            isConstituent[t.tokenOut] = true;
            _tokens.push(t.tokenOut);
        }

        uint256 available = _freeBalance(t.tokenIn);
        uint256 amountIn = t.amountIn == type(uint256).max ? available : t.amountIn;
        if (amountIn > available) revert AmountExceedsBalance(t.tokenIn);

        uint256 valueIn = oracle.quoteFresh(t.tokenIn, amountIn);
        uint256 outBefore = IERC20(t.tokenOut).balanceOf(address(this));
        IERC20(t.tokenIn).forceApprove(adapter, amountIn);
        ISwapAdapter(adapter).swapExactIn(t.tokenIn, t.tokenOut, amountIn, t.minAmountOut, address(this), t.data);
        IERC20(t.tokenIn).forceApprove(adapter, 0);
        uint256 amountOut = IERC20(t.tokenOut).balanceOf(address(this)) - outBefore;

        if (amountOut < t.minAmountOut) revert TradeBelowMinimum(amountOut, t.minAmountOut);
        uint256 valueOut = oracle.quoteFresh(t.tokenOut, amountOut);
        if (valueOut * BPS < valueIn * (BPS - rebalanceSlippageBps)) {
            revert OracleSlippageExceeded(valueIn, valueOut);
        }
        emit TradeExecuted(t.tokenIn, t.tokenOut, amountIn, amountOut, valueIn, valueOut);
    }

    // ------------------------------------------------------------------------------------------
    // Fees and creator role
    // ------------------------------------------------------------------------------------------

    /// @notice Set the annual holding fee. A cut (or no change) applies at once and cancels any
    ///         announced rise. A rise is announced now and takes effect after FEE_INCREASE_DELAY.
    function setManagementFee(uint16 newBps) external onlyCreator nonReentrant {
        if (newBps > MAX_MANAGEMENT_FEE_BPS) revert FeeTooHigh();
        _accrueManagementFee();
        if (newBps <= managementFeeBps) {
            emit ManagementFeeChanged(managementFeeBps, newBps);
            managementFeeBps = newBps;
            pendingManagementFeeBps = 0;
            pendingManagementFeeAt = 0;
        } else {
            uint256 effectiveAt = block.timestamp + FEE_INCREASE_DELAY;
            pendingManagementFeeBps = newBps;
            pendingManagementFeeAt = uint64(effectiveAt);
            emit ManagementFeeChangeScheduled(managementFeeBps, newBps, effectiveAt);
        }
    }

    /// @notice Charge the holding fee owed so far. Anyone may call it; it also runs before every
    ///         deposit, redemption, rebalance and fee claim.
    function accrueManagementFee() external nonReentrant {
        _accrueManagementFee();
    }

    /// @notice Pay the creator's accrued fees for the given tokens. Anyone may call it.
    function claimCreatorFees(address[] calldata tokens) external nonReentrant {
        _accrueManagementFee();
        address to = creator;
        for (uint256 i; i < tokens.length; ++i) {
            uint256 amount = accruedCreatorFees[tokens[i]];
            if (amount == 0) continue;
            accruedCreatorFees[tokens[i]] = 0;
            IERC20(tokens[i]).safeTransfer(to, amount);
            emit CreatorFeesClaimed(to, tokens[i], amount);
        }
    }

    /// @notice Pay the protocol's accrued fees for the given tokens to the treasury. Anyone may call it.
    function claimProtocolFees(address[] calldata tokens) external nonReentrant {
        _accrueManagementFee();
        address to = IBasketFactoryView(factory).treasury();
        for (uint256 i; i < tokens.length; ++i) {
            uint256 amount = accruedProtocolFees[tokens[i]];
            if (amount == 0) continue;
            accruedProtocolFees[tokens[i]] = 0;
            IERC20(tokens[i]).safeTransfer(to, amount);
            emit ProtocolFeesClaimed(to, tokens[i], amount);
        }
    }

    /// @notice Start handing the creator role (management rights and future fees) to `newCreator`.
    function transferCreator(address newCreator) external onlyCreator {
        pendingCreator = newCreator;
        emit CreatorTransferStarted(creator, newCreator);
    }

    /// @notice Finish the hand-over. Must be called by the address named in `transferCreator`.
    function acceptCreator() external {
        if (msg.sender != pendingCreator) revert NotPendingCreator();
        emit CreatorTransferred(creator, msg.sender);
        creator = msg.sender;
        pendingCreator = address(0);
    }

    // ------------------------------------------------------------------------------------------
    // Views
    // ------------------------------------------------------------------------------------------

    /// @notice The basket's constituents. Order matters for the `swapData` arrays.
    function getTokens() external view returns (address[] memory) {
        return _tokens;
    }

    /// @notice Everything needed to draw the basket: constituents, recipe, holdings and values.
    /// @return tokens Constituent addresses.
    /// @return units Raw amount of each token backing one whole share.
    /// @return balances Raw amount of each token the vault holds as backing (fees excluded).
    /// @return values Oracle value of each holding, in base-asset units.
    function getComposition()
        external
        view
        returns (address[] memory tokens, uint256[] memory units, uint256[] memory balances, uint256[] memory values)
    {
        tokens = _tokens;
        uint256 n = tokens.length;
        units = new uint256[](n);
        balances = new uint256[](n);
        values = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            units[i] = unitsPerShare[tokens[i]];
            balances[i] = _freeBalance(tokens[i]);
            values[i] = oracle.quote(tokens[i], balances[i]);
        }
    }

    /// @notice Oracle value of one whole share, in base-asset units. Informational only.
    function navPerShare() public view returns (uint256 nav) {
        uint256 n = _tokens.length;
        for (uint256 i; i < n; ++i) {
            nav += oracle.quote(_tokens[i], unitsPerShare[_tokens[i]]);
        }
    }

    /// @notice Oracle value of all outstanding shares, in base-asset units. Informational only.
    function totalValue() external view returns (uint256) {
        return Math.mulDiv(navPerShare(), totalSupply(), SHARE_UNIT);
    }

    /// @notice What a deposit of `shares` will buy and roughly what it will cost.
    /// @return tokens Constituent addresses.
    /// @return amounts Raw amount of each token the vault will buy.
    /// @return baseEstimate Oracle value of those amounts, in base-asset units. The real cost
    ///         also includes DEX fees and price impact, so callers should add a slippage buffer
    ///         when choosing `maxBaseIn`.
    function quoteDeposit(uint256 shares)
        external
        view
        returns (address[] memory tokens, uint256[] memory amounts, uint256 baseEstimate)
    {
        tokens = _tokens;
        uint256 n = tokens.length;
        amounts = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            amounts[i] = Math.mulDiv(unitsPerShare[tokens[i]], shares, SHARE_UNIT, Math.Rounding.Ceil);
            baseEstimate += oracle.quote(tokens[i], amounts[i]);
        }
    }

    /// @notice A holder's position at oracle prices.
    /// @return shares Shares held.
    /// @return basis What the holder paid for them, in base-asset units.
    /// @return value What they are worth at oracle prices, in base-asset units.
    /// @return feeIfExited Performance fee that would be charged if all of it were redeemed at `value`.
    function positionOf(address account)
        external
        view
        returns (uint256 shares, uint256 basis, uint256 value, uint256 feeIfExited)
    {
        shares = balanceOf(account);
        basis = costBasis[account];
        value = Math.mulDiv(navPerShare(), shares, SHARE_UNIT);
        (uint256 creatorFee, uint256 protocolFee) = _splitFee(value, basis);
        feeIfExited = creatorFee + protocolFee;
    }

    /// @notice The holding-fee terms, for display.
    /// @return currentBps annual fee in force now (an announced rise counts once its time has come)
    /// @return pendingBps announced rise, 0 if none is waiting
    /// @return pendingAt when the announced rise takes effect, 0 if none is waiting
    /// @return accruedFraction share of every holding (1e18 = 100%) that the next accrual will take
    function managementFeeInfo()
        external
        view
        returns (uint16 currentBps, uint16 pendingBps, uint64 pendingAt, uint256 accruedFraction)
    {
        (uint256 fraction, uint16 rateNow, bool switched) = _pendingFeeFraction();
        currentBps = rateNow;
        if (!switched && pendingManagementFeeAt != 0) {
            pendingBps = pendingManagementFeeBps;
            pendingAt = pendingManagementFeeAt;
        }
        accruedFraction = totalSupply() == 0 ? 0 : fraction;
    }

    // ------------------------------------------------------------------------------------------
    // Internals
    // ------------------------------------------------------------------------------------------

    /// @dev Fraction of holdings (1e18 = 100%) owed since the last accrual, the rate in force
    ///      now, and whether an announced rise has come into force since then.
    function _pendingFeeFraction() private view returns (uint256 fraction, uint16 rateNow, bool switched) {
        uint256 last = lastFeeAccrual;
        uint256 rate = managementFeeBps;
        uint256 at = pendingManagementFeeAt;
        rateNow = managementFeeBps;
        uint256 weighted; // bps * seconds
        if (at != 0 && block.timestamp >= at) {
            // Old rate until the rise took effect, new rate since.
            uint256 switchAt = at > last ? at : last;
            weighted = rate * (switchAt - last) + uint256(pendingManagementFeeBps) * (block.timestamp - switchAt);
            rateNow = pendingManagementFeeBps;
            switched = true;
        } else {
            weighted = rate * (block.timestamp - last);
        }
        fraction = Math.mulDiv(weighted, SHARE_UNIT, BPS * YEAR);
    }

    /// @dev Moves the holding fee owed since the last accrual out of the backing and into the
    ///      accrued fees, then shrinks the recipe to what is left.
    function _accrueManagementFee() private {
        if (block.timestamp < uint256(lastFeeAccrual) + MIN_FEE_ACCRUAL_INTERVAL) return;
        (uint256 fraction, uint16 rateNow, bool switched) = _pendingFeeFraction();
        if (switched) {
            emit ManagementFeeChanged(managementFeeBps, rateNow);
            managementFeeBps = rateNow;
            pendingManagementFeeBps = 0;
            pendingManagementFeeAt = 0;
        }
        lastFeeAccrual = uint64(block.timestamp);

        uint256 supply = totalSupply();
        if (supply == 0 || fraction == 0) return;

        uint256 n = _tokens.length;
        uint256 creatorValue;
        uint256 protocolValue;
        for (uint256 i; i < n; ++i) {
            address token = _tokens[i];
            // Charge on the backing that shares are owed, not on rounding dust.
            uint256 backing = Math.mulDiv(unitsPerShare[token], supply, SHARE_UNIT);
            uint256 fee = Math.mulDiv(backing, fraction, SHARE_UNIT);
            if (fee != 0) {
                uint256 toProtocol = fee * protocolFeeShareBps / BPS;
                accruedProtocolFees[token] += toProtocol;
                accruedCreatorFees[token] += fee - toProtocol;
                uint256 value = oracle.quote(token, fee);
                uint256 protocolPart = value * protocolFeeShareBps / BPS;
                protocolValue += protocolPart;
                creatorValue += value - protocolPart;
            }
            // Recompute from what is really left, rounding down, so the solvency invariant holds.
            unitsPerShare[token] = Math.mulDiv(_freeBalance(token), SHARE_UNIT, supply);
        }
        lifetimeCreatorFees += creatorValue;
        lifetimeProtocolFees += protocolValue;
        emit ManagementFeeCharged(fraction, creatorValue + protocolValue, creatorValue, protocolValue);
    }

    /// @dev Balance that backs shares: what the vault holds minus fees waiting to be claimed.
    function _freeBalance(address token) private view returns (uint256) {
        return IERC20(token).balanceOf(address(this)) - accruedCreatorFees[token] - accruedProtocolFees[token];
    }

    /// @dev The fee formula. `proceeds` and `basis` are in base-asset units.
    function _splitFee(uint256 proceeds, uint256 basis) private view returns (uint256 creatorFee, uint256 protocolFee) {
        if (proceeds <= basis) return (0, 0);
        uint256 fee = (proceeds - basis) * performanceFeeBps / BPS;
        protocolFee = fee * protocolFeeShareBps / BPS;
        creatorFee = fee - protocolFee;
    }

    /// @dev Burns `shares` from `holder` and removes the matching slice of their cost basis.
    function _burnWithBasis(address holder, uint256 shares) private returns (uint256 basisRedeemed) {
        if (shares == 0) revert ZeroShares();
        uint256 balance = balanceOf(holder);
        if (shares > balance) revert ERC20InsufficientBalance(holder, balance, shares);
        basisRedeemed = Math.mulDiv(costBasis[holder], shares, balance);
        costBasis[holder] -= basisRedeemed;
        totalCostBasis -= basisRedeemed;
        _burn(holder, shares);
    }

    /// @dev On a wallet-to-wallet transfer the cost basis moves with the shares, pro rata. Mints
    ///      and burns handle their own basis in `deposit` and `_burnWithBasis`.
    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0) && from != to && value != 0) {
            uint256 moved = Math.mulDiv(costBasis[from], value, balanceOf(from));
            costBasis[from] -= moved;
            costBasis[to] += moved;
            emit CostBasisMoved(from, to, value, moved);
        }
        super._update(from, to, value);
    }
}
