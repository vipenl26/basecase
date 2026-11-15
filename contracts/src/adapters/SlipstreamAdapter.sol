// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ISwapAdapter} from "../interfaces/ISwapAdapter.sol";

/// @notice Aerodrome Slipstream (concentrated-liquidity) swap router. Same shape as the Uniswap
///         v3 router, except pools are identified by tick spacing instead of fee tier.
interface ICLSwapRouter {
    struct ExactInputSingleParams {
        address tokenIn;
        address tokenOut;
        int24 tickSpacing;
        address recipient;
        uint256 deadline;
        uint256 amountIn;
        uint256 amountOutMinimum;
        uint160 sqrtPriceLimitX96;
    }

    struct ExactOutputSingleParams {
        address tokenIn;
        address tokenOut;
        int24 tickSpacing;
        address recipient;
        uint256 deadline;
        uint256 amountOut;
        uint256 amountInMaximum;
        uint160 sqrtPriceLimitX96;
    }

    /// @dev `path` is tokenIn, tickSpacing (3 bytes), token, tickSpacing, ..., tokenOut, tightly packed.
    struct ExactInputParams {
        bytes path;
        address recipient;
        uint256 deadline;
        uint256 amountIn;
        uint256 amountOutMinimum;
    }

    /// @dev Same encoding as above but in reverse: `path` starts with tokenOut and ends with tokenIn.
    struct ExactOutputParams {
        bytes path;
        address recipient;
        uint256 deadline;
        uint256 amountOut;
        uint256 amountInMaximum;
    }

    function exactInputSingle(ExactInputSingleParams calldata params) external payable returns (uint256 amountOut);

    function exactOutputSingle(ExactOutputSingleParams calldata params) external payable returns (uint256 amountIn);

    function exactInput(ExactInputParams calldata params) external payable returns (uint256 amountOut);

    function exactOutput(ExactOutputParams calldata params) external payable returns (uint256 amountIn);
}

/// @title SlipstreamAdapter
/// @notice Swap adapter for trades through an Aerodrome Slipstream router on Base.
///
/// @dev Tokenized stocks on Base trade against USDC in Slipstream pools; there are no direct
///      stock/stock pools. So the adapter knows one `hub` token (USDC) and picks a route like this:
///        1. `data`, if the caller passes `abi.encode(int24 tickSpacing)`: one hop through that pool.
///        2. Otherwise the pool the owner configured for the pair with `setTickSpacing`: one hop.
///        3. Otherwise, if both tokens have a configured pool against the hub: two hops,
///           tokenIn -> hub -> tokenOut. This is what a stock-to-stock rebalance uses.
///        4. Otherwise revert with `NoRoute`.
///      A pool is identified by its two tokens and its tick spacing. The adapter holds no funds
///      between calls.
///
///      STATUS: the single-hop and two-hop paths are covered by fork tests on ordinary tokens,
///      and the whole deposit / redeem / rebalance flow has been dry-run against the real stock
///      pools with `npm run simulate:base` (see docs/BASE-INTEGRATION.md). It has not been used
///      with real funds and is unaudited.
contract SlipstreamAdapter is ISwapAdapter, Ownable2Step {
    using SafeERC20 for IERC20;

    ICLSwapRouter public immutable router;

    /// @notice The token every other token is paired with (USDC). Used as the middle of two-hop routes.
    address public immutable hub;

    mapping(bytes32 pairKey => int24) private _tickSpacing;

    event TickSpacingSet(address indexed tokenA, address indexed tokenB, int24 tickSpacing);

    error NoRoute(address tokenIn, address tokenOut);

    error ZeroAddress();

    constructor(address owner_, address router_, address hub_) Ownable(owner_) {
        if (router_ == address(0) || hub_ == address(0)) revert ZeroAddress();
        router = ICLSwapRouter(router_);
        hub = hub_;
    }

    /// @notice Set the default pool (by tick spacing) for a pair. Order of the tokens does not matter.
    function setTickSpacing(address tokenA, address tokenB, int24 tickSpacing_) external onlyOwner {
        _tickSpacing[_pairKey(tokenA, tokenB)] = tickSpacing_;
        emit TickSpacingSet(tokenA, tokenB, tickSpacing_);
    }

    /// @notice The default tick spacing configured for a pair (0 if none).
    function tickSpacingOf(address tokenA, address tokenB) external view returns (int24) {
        return _tickSpacing[_pairKey(tokenA, tokenB)];
    }

    /// @inheritdoc ISwapAdapter
    function swapExactIn(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 minAmountOut,
        address recipient,
        bytes calldata data
    ) external returns (uint256 amountOut) {
        (int24 direct, int24 legIn, int24 legOut) = _route(tokenIn, tokenOut, data);
        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);
        IERC20(tokenIn).forceApprove(address(router), amountIn);
        if (direct != 0) {
            amountOut = router.exactInputSingle(
                ICLSwapRouter.ExactInputSingleParams({
                    tokenIn: tokenIn,
                    tokenOut: tokenOut,
                    tickSpacing: direct,
                    recipient: recipient,
                    deadline: block.timestamp,
                    amountIn: amountIn,
                    amountOutMinimum: minAmountOut,
                    sqrtPriceLimitX96: 0
                })
            );
        } else {
            amountOut = router.exactInput(
                ICLSwapRouter.ExactInputParams({
                    path: abi.encodePacked(tokenIn, legIn, hub, legOut, tokenOut),
                    recipient: recipient,
                    deadline: block.timestamp,
                    amountIn: amountIn,
                    amountOutMinimum: minAmountOut
                })
            );
        }
    }

    /// @inheritdoc ISwapAdapter
    function swapExactOut(
        address tokenIn,
        address tokenOut,
        uint256 amountOut,
        uint256 maxAmountIn,
        address recipient,
        bytes calldata data
    ) external returns (uint256 amountIn) {
        (int24 direct, int24 legIn, int24 legOut) = _route(tokenIn, tokenOut, data);
        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), maxAmountIn);
        IERC20(tokenIn).forceApprove(address(router), maxAmountIn);
        if (direct != 0) {
            amountIn = router.exactOutputSingle(
                ICLSwapRouter.ExactOutputSingleParams({
                    tokenIn: tokenIn,
                    tokenOut: tokenOut,
                    tickSpacing: direct,
                    recipient: recipient,
                    deadline: block.timestamp,
                    amountOut: amountOut,
                    amountInMaximum: maxAmountIn,
                    sqrtPriceLimitX96: 0
                })
            );
        } else {
            amountIn = router.exactOutput(
                ICLSwapRouter.ExactOutputParams({
                    // Exact-output paths run backwards, from the token bought to the token sold.
                    path: abi.encodePacked(tokenOut, legOut, hub, legIn, tokenIn),
                    recipient: recipient,
                    deadline: block.timestamp,
                    amountOut: amountOut,
                    amountInMaximum: maxAmountIn
                })
            );
        }
        IERC20(tokenIn).forceApprove(address(router), 0);
        // Hand back what the router did not need.
        if (amountIn < maxAmountIn) IERC20(tokenIn).safeTransfer(msg.sender, maxAmountIn - amountIn);
    }

    /// @dev Returns either `direct` (one hop) or `legIn` and `legOut` (two hops through the hub).
    function _route(address tokenIn, address tokenOut, bytes calldata data)
        private
        view
        returns (int24 direct, int24 legIn, int24 legOut)
    {
        direct = data.length == 32 ? abi.decode(data, (int24)) : _tickSpacing[_pairKey(tokenIn, tokenOut)];
        if (direct != 0) return (direct, 0, 0);
        if (tokenIn != hub && tokenOut != hub) {
            legIn = _tickSpacing[_pairKey(tokenIn, hub)];
            legOut = _tickSpacing[_pairKey(hub, tokenOut)];
            if (legIn != 0 && legOut != 0) return (0, legIn, legOut);
        }
        revert NoRoute(tokenIn, tokenOut);
    }

    function _pairKey(address a, address b) private pure returns (bytes32) {
        return a < b ? keccak256(abi.encode(a, b)) : keccak256(abi.encode(b, a));
    }
}
