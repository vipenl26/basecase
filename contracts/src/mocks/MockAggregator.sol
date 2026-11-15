// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IAggregatorV3} from "../interfaces/IAggregatorV3.sol";

/// @title MockAggregator
/// @notice LOCAL DEVELOPMENT ONLY. A Chainlink-shaped price feed whose price anyone can set, so
///         the demo can move markets and show profit, loss and fees.
contract MockAggregator is IAggregatorV3 {
    uint8 public constant decimals = 8;
    string public description;

    int256 private _answer;
    uint256 private _updatedAt;
    uint80 private _roundId;

    event PriceSet(int256 answer, uint256 updatedAt);

    constructor(string memory description_, int256 answer_) {
        description = description_;
        _set(answer_);
    }

    /// @notice Set the price (8 decimals) and stamp it as updated now.
    function setPrice(int256 answer_) external {
        _set(answer_);
    }

    /// @notice Re-stamp the current price as updated now (a heartbeat).
    function touch() external {
        _set(_answer);
    }

    /// @notice Backdate the feed, to simulate a stale price in tests.
    function setUpdatedAt(uint256 updatedAt_) external {
        _updatedAt = updatedAt_;
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (_roundId, _answer, _updatedAt, _updatedAt, _roundId);
    }

    function _set(int256 answer_) private {
        _answer = answer_;
        _updatedAt = block.timestamp;
        ++_roundId;
        emit PriceSet(answer_, block.timestamp);
    }
}
