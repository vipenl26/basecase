// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title ISwapAdapter
/// @notice The one interface a basket vault uses to trade. Each DEX gets its own adapter, so the
///         vault never has to know which venue holds the liquidity.
/// @dev Trust model: the vault never trusts an adapter's return value. It measures its own token
///      balances before and after every call and enforces its own limits, so the worst an adapter
///      can do is fail to fill inside the caller's bounds (which reverts the whole transaction).
///
///      Both functions pull `tokenIn` from `msg.sender` using an allowance that the vault sets
///      immediately before the call and clears immediately after.
interface ISwapAdapter {
    /// @notice Sell exactly `amountIn` of `tokenIn` for as much `tokenOut` as possible.
    /// @param tokenIn Token being sold. Pulled from `msg.sender`.
    /// @param tokenOut Token being bought. Sent to `recipient`.
    /// @param amountIn Exact amount of `tokenIn` to sell.
    /// @param minAmountOut Revert if fewer than this many `tokenOut` would be received.
    /// @param recipient Receives the `tokenOut`.
    /// @param data Optional venue-specific routing hint (for example a pool tick spacing).
    /// @return amountOut Amount of `tokenOut` delivered to `recipient`.
    function swapExactIn(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 minAmountOut,
        address recipient,
        bytes calldata data
    ) external returns (uint256 amountOut);

    /// @notice Buy exactly `amountOut` of `tokenOut`, spending as little `tokenIn` as possible.
    /// @param tokenIn Token being sold. Pulled from `msg.sender` (only what is actually needed).
    /// @param tokenOut Token being bought. Sent to `recipient`.
    /// @param amountOut Exact amount of `tokenOut` to buy.
    /// @param maxAmountIn Revert if more than this many `tokenIn` would be needed.
    /// @param recipient Receives the `tokenOut`.
    /// @param data Optional venue-specific routing hint.
    /// @return amountIn Amount of `tokenIn` actually spent.
    function swapExactOut(
        address tokenIn,
        address tokenOut,
        uint256 amountOut,
        uint256 maxAmountIn,
        address recipient,
        bytes calldata data
    ) external returns (uint256 amountIn);
}
