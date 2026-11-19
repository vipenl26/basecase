// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {BasketVault} from "./BasketVault.sol";
import {OracleRegistry} from "./OracleRegistry.sol";

/// @title BasketFactory
/// @notice Where creators launch baskets, and the on-chain directory of every basket.
///
/// @dev A creator describes a basket the way people think about one: a list of tokens and the
///      percentage each should make up. The factory converts those weights into the fixed
///      per-share recipe the vault uses, pricing every new basket at 100 USDC per share at the
///      oracle prices of the moment it is created.
///
///      The owner (the protocol) controls only protocol-wide plumbing:
///        - which swap adapter vaults trade through,
///        - where the protocol's fee share is paid,
///        - the defaults new baskets are created with.
///      Fee and rebalance terms are copied into each vault when it is created, so nothing the
///      owner does later can change the deal for an existing basket. (The basket's own creator
///      can change its holding fee, within a hard cap and with notice before any rise.)
contract BasketFactory is Ownable2Step {
    uint256 public constant BPS = 10_000;
    /// @notice Hard cap on the profit share a creator can charge (20% of realised profit).
    uint16 public constant MAX_PERFORMANCE_FEE_BPS = 2_000;
    /// @notice Hard cap on the protocol's slice of that fee (25% of the fee).
    uint16 public constant MAX_PROTOCOL_FEE_SHARE_BPS = 2_500;
    /// @notice Hard cap on the oracle slippage allowed for rebalance trades (5%).
    uint16 public constant MAX_REBALANCE_SLIPPAGE_BPS = 500;
    /// @notice Every basket starts at 100 whole base-asset units per share.
    uint256 public constant INITIAL_SHARE_PRICE = 100;

    address public immutable baseAsset;
    OracleRegistry public immutable oracle;
    /// @dev INITIAL_SHARE_PRICE in raw base-asset units (100e6 for USDC).
    uint256 public immutable initialSharePriceBase;

    /// @notice Swap adapter every vault trades through. Read by vaults at call time.
    address public swapAdapter;
    /// @notice Receives the protocol's share of performance fees.
    address public treasury;
    /// @notice Defaults stamped into each new vault.
    uint16 public protocolFeeShareBps;
    uint16 public rebalanceSlippageBps;
    uint32 public rebalanceCooldown;

    address[] private _baskets;
    mapping(address vault => bool) public isBasket;
    mapping(address creator => address[]) private _basketsByCreator;

    event BasketCreated(
        address indexed vault,
        address indexed creator,
        string name,
        string symbol,
        address[] tokens,
        uint256[] weightsBps,
        uint256[] unitsPerShare,
        uint16 performanceFeeBps,
        uint16 managementFeeBps
    );
    event SwapAdapterSet(address indexed swapAdapter);
    event TreasurySet(address indexed treasury);
    event DefaultsSet(uint16 protocolFeeShareBps, uint16 rebalanceSlippageBps, uint32 rebalanceCooldown);

    error ZeroAddress();
    error FeeTooHigh();
    error InvalidDefaults();
    error InvalidWeights();
    error LengthMismatch();
    error UnsupportedToken(address token);
    error DuplicateToken(address token);
    error WeightTooSmall(address token);
    error EmptyName();

    constructor(
        address owner_,
        address oracle_,
        address swapAdapter_,
        address treasury_,
        uint16 protocolFeeShareBps_,
        uint16 rebalanceSlippageBps_,
        uint32 rebalanceCooldown_
    ) Ownable(owner_) {
        if (oracle_ == address(0) || swapAdapter_ == address(0) || treasury_ == address(0)) revert ZeroAddress();
        oracle = OracleRegistry(oracle_);
        baseAsset = OracleRegistry(oracle_).baseAsset();
        initialSharePriceBase = INITIAL_SHARE_PRICE * 10 ** IERC20Metadata(baseAsset).decimals();
        swapAdapter = swapAdapter_;
        treasury = treasury_;
        _setDefaults(protocolFeeShareBps_, rebalanceSlippageBps_, rebalanceCooldown_);
        emit SwapAdapterSet(swapAdapter_);
        emit TreasurySet(treasury_);
    }

    // ------------------------------------------------------------------------------------------
    // Creating baskets
    // ------------------------------------------------------------------------------------------

    /// @notice Launch a new basket. The caller becomes its creator.
    /// @param name Share-token name, e.g. "AI Infrastructure".
    /// @param symbol Share-token symbol, e.g. "AIINFRA".
    /// @param description The investment thesis. Stored on-chain and immutable.
    /// @param tokens Constituents. Each must be supported by the oracle registry. No duplicates.
    /// @param weightsBps Target weight of each constituent in basis points. Must sum to 10,000.
    /// @param performanceFeeBps Share of investors' realised profit the creator earns
    ///        (at most MAX_PERFORMANCE_FEE_BPS). Immutable.
    /// @param managementFeeBps Annual holding fee on the basket's assets (at most
    ///        BasketVault.MAX_MANAGEMENT_FEE_BPS). The creator can change it later; rises take
    ///        effect only after a notice period.
    /// @return vault Address of the new basket vault (which is also its share token).
    function createBasket(
        string calldata name,
        string calldata symbol,
        string calldata description,
        address[] calldata tokens,
        uint256[] calldata weightsBps,
        uint16 performanceFeeBps,
        uint16 managementFeeBps
    ) external returns (address vault) {
        if (bytes(name).length == 0 || bytes(symbol).length == 0) revert EmptyName();
        if (performanceFeeBps > MAX_PERFORMANCE_FEE_BPS) revert FeeTooHigh();
        uint256 n = tokens.length;
        if (n != weightsBps.length) revert LengthMismatch();

        uint256[] memory units = new uint256[](n);
        uint256 totalWeight;
        for (uint256 i; i < n; ++i) {
            address token = tokens[i];
            if (!oracle.isSupported(token)) revert UnsupportedToken(token);
            for (uint256 j; j < i; ++j) {
                if (tokens[j] == token) revert DuplicateToken(token);
            }
            totalWeight += weightsBps[i];
            // The slice of the 100 USDC share price this token gets, converted to token units.
            units[i] = oracle.toTokenAmount(token, initialSharePriceBase * weightsBps[i] / BPS);
            if (units[i] == 0) revert WeightTooSmall(token);
        }
        if (totalWeight != BPS) revert InvalidWeights();

        vault = address(
            new BasketVault(
                BasketVault.InitParams({
                    name: name,
                    symbol: symbol,
                    description: description,
                    creator: msg.sender,
                    baseAsset: baseAsset,
                    oracle: address(oracle),
                    tokens: tokens,
                    unitsPerShare: units,
                    performanceFeeBps: performanceFeeBps,
                    managementFeeBps: managementFeeBps,
                    protocolFeeShareBps: protocolFeeShareBps,
                    rebalanceSlippageBps: rebalanceSlippageBps,
                    rebalanceCooldown: rebalanceCooldown
                })
            )
        );

        isBasket[vault] = true;
        _baskets.push(vault);
        _basketsByCreator[msg.sender].push(vault);
        emit BasketCreated(
            vault, msg.sender, name, symbol, tokens, weightsBps, units, performanceFeeBps, managementFeeBps
        );
    }

    // ------------------------------------------------------------------------------------------
    // Directory
    // ------------------------------------------------------------------------------------------

    function basketCount() external view returns (uint256) {
        return _baskets.length;
    }

    /// @notice Every basket ever created, oldest first.
    function allBaskets() external view returns (address[] memory) {
        return _baskets;
    }

    /// @notice Baskets launched by `creator`. Not updated if the creator role is later transferred.
    function basketsByCreator(address creator) external view returns (address[] memory) {
        return _basketsByCreator[creator];
    }

    // ------------------------------------------------------------------------------------------
    // Protocol admin
    // ------------------------------------------------------------------------------------------

    /// @notice Point every vault at a new swap adapter (e.g. when liquidity moves to another DEX).
    /// @dev Vaults verify balances themselves, so a bad adapter can make swaps fail but cannot
    ///      take more than the limits each caller sets. See docs/SECURITY.md.
    function setSwapAdapter(address swapAdapter_) external onlyOwner {
        if (swapAdapter_ == address(0)) revert ZeroAddress();
        swapAdapter = swapAdapter_;
        emit SwapAdapterSet(swapAdapter_);
    }

    function setTreasury(address treasury_) external onlyOwner {
        if (treasury_ == address(0)) revert ZeroAddress();
        treasury = treasury_;
        emit TreasurySet(treasury_);
    }

    /// @notice Change the terms stamped into baskets created from now on. Existing baskets keep theirs.
    function setDefaults(uint16 protocolFeeShareBps_, uint16 rebalanceSlippageBps_, uint32 rebalanceCooldown_)
        external
        onlyOwner
    {
        _setDefaults(protocolFeeShareBps_, rebalanceSlippageBps_, rebalanceCooldown_);
    }

    function _setDefaults(uint16 protocolFeeShareBps_, uint16 rebalanceSlippageBps_, uint32 rebalanceCooldown_)
        private
    {
        if (protocolFeeShareBps_ > MAX_PROTOCOL_FEE_SHARE_BPS || rebalanceSlippageBps_ > MAX_REBALANCE_SLIPPAGE_BPS) {
            revert InvalidDefaults();
        }
        protocolFeeShareBps = protocolFeeShareBps_;
        rebalanceSlippageBps = rebalanceSlippageBps_;
        rebalanceCooldown = rebalanceCooldown_;
        emit DefaultsSet(protocolFeeShareBps_, rebalanceSlippageBps_, rebalanceCooldown_);
    }
}
