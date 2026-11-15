// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ISwapAdapter} from "../interfaces/ISwapAdapter.sol";
import {OracleRegistry} from "../OracleRegistry.sol";
import {MockERC20} from "./MockERC20.sol";

/// @title MockDex
/// @notice LOCAL DEVELOPMENT ONLY. A swap adapter with infinite liquidity that trades every pair
///         at the oracle price minus a configurable fee. It keeps the tokens it is paid and mints
///         the tokens it pays out, so it only works with `MockERC20`.
contract MockDex is ISwapAdapter {
    using SafeERC20 for IERC20;

    uint256 private constant BPS = 10_000;

    OracleRegistry public immutable oracle;
    /// @notice Fee charged on every swap, in basis points. Stands in for pool fee + price impact.
    uint16 public feeBps;

    event FeeSet(uint16 feeBps);

    constructor(address oracle_, uint16 feeBps_) {
        oracle = OracleRegistry(oracle_);
        feeBps = feeBps_;
    }

    /// @notice Anyone can change the fee, to demonstrate slippage protection.
    function setFee(uint16 feeBps_) external {
        require(feeBps_ < BPS, "fee");
        feeBps = feeBps_;
        emit FeeSet(feeBps_);
    }

    /// @inheritdoc ISwapAdapter
    function swapExactIn(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 minAmountOut,
        address recipient,
        bytes calldata
    ) external returns (uint256 amountOut) {
        uint256 value = oracle.quote(tokenIn, amountIn) * (BPS - feeBps) / BPS;
        amountOut = oracle.toTokenAmount(tokenOut, value);
        require(amountOut >= minAmountOut, "MockDex: insufficient output");
        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);
        MockERC20(tokenOut).mint(recipient, amountOut);
    }

    /// @inheritdoc ISwapAdapter
    function swapExactOut(
        address tokenIn,
        address tokenOut,
        uint256 amountOut,
        uint256 maxAmountIn,
        address recipient,
        bytes calldata
    ) external returns (uint256 amountIn) {
        // Round every step against the trader, as a real pool would.
        uint256 value = Math.mulDiv(oracle.quote(tokenOut, amountOut) + 1, BPS, BPS - feeBps, Math.Rounding.Ceil);
        amountIn = oracle.toTokenAmount(tokenIn, value) + 1;
        require(amountIn <= maxAmountIn, "MockDex: excessive input");
        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);
        MockERC20(tokenOut).mint(recipient, amountOut);
    }
}
