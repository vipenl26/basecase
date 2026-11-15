// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IAggregatorV3} from "./interfaces/IAggregatorV3.sol";

/// @title OracleRegistry
/// @notice Maps each supported token to its Chainlink price feed and converts between token
///         amounts and base-asset (USDC) value. It is also the protocol's asset allowlist: a
///         token can be in a basket only if it has a feed here.
///
/// @dev What prices are used for, and what they are NOT used for:
///      - Used: sizing a new basket from weights, bounding a creator's rebalance trades, valuing
///        an in-kind redemption for the fee, and every read-only NAV number the app shows.
///      - Not used: pricing deposits or cash redemptions. Those settle at real swap prices
///        against the investor's own slippage limit, so a stale or wrong feed cannot be used to
///        mint cheap shares or drain the vault.
///
///      The base asset is treated as exactly 1.00 USD. All values are returned in base-asset
///      units (6 decimals for USDC).
///
///      Tokenized stocks on Base carry a share multiplier (ERC-8056) that changes on dividends
///      and splits. The Coinbase feeds are total-return, i.e. they already price one raw token
///      (underlying share price x multiplier), so nothing here needs to read the multiplier.
contract OracleRegistry is Ownable2Step {
    struct Feed {
        address aggregator; // Chainlink proxy, address(0) when the token is unsupported
        uint8 feedDecimals; // decimals of the feed answer
        uint8 tokenDecimals; // decimals of the token
    }

    /// @notice The settlement currency (USDC). Always supported, always worth exactly 1.
    address public immutable baseAsset;
    uint8 public immutable baseDecimals;

    /// @notice Maximum age of a feed answer accepted by the `*Fresh` functions, in seconds.
    /// @dev The stock feeds stop updating outside US market hours and hold their last value, so
    ///      this is what makes creator rebalances a market-hours operation.
    uint32 public maxStaleness;

    mapping(address token => Feed) public feeds;
    address[] private _tokens;
    mapping(address token => uint256 indexPlusOne) private _tokenIndex;

    event FeedSet(address indexed token, address indexed aggregator);
    event FeedRemoved(address indexed token);
    event MaxStalenessSet(uint32 maxStaleness);

    error UnsupportedToken(address token);
    error InvalidPrice(address token);
    error StalePrice(address token, uint256 updatedAt);
    error ZeroAddress();
    error BaseAssetHasNoFeed();

    constructor(address owner_, address baseAsset_, uint32 maxStaleness_) Ownable(owner_) {
        if (baseAsset_ == address(0)) revert ZeroAddress();
        baseAsset = baseAsset_;
        baseDecimals = IERC20Metadata(baseAsset_).decimals();
        maxStaleness = maxStaleness_;
        emit MaxStalenessSet(maxStaleness_);
    }

    // ------------------------------------------------------------------------------------------
    // Admin
    // ------------------------------------------------------------------------------------------

    /// @notice Add a token to the allowlist, or replace its feed.
    function setFeed(address token, address aggregator) external onlyOwner {
        if (token == address(0) || aggregator == address(0)) revert ZeroAddress();
        if (token == baseAsset) revert BaseAssetHasNoFeed();
        feeds[token] = Feed({
            aggregator: aggregator,
            feedDecimals: IAggregatorV3(aggregator).decimals(),
            tokenDecimals: IERC20Metadata(token).decimals()
        });
        if (_tokenIndex[token] == 0) {
            _tokens.push(token);
            _tokenIndex[token] = _tokens.length;
        }
        emit FeedSet(token, aggregator);
    }

    /// @notice Remove a token from the allowlist.
    /// @dev Baskets that already hold the token keep it, but their oracle-dependent functions
    ///      (rebalance, in-kind redemption, NAV views) revert until a feed is set again. Cash
    ///      deposits and redemptions keep working because they never read the oracle.
    function removeFeed(address token) external onlyOwner {
        uint256 indexPlusOne = _tokenIndex[token];
        if (indexPlusOne == 0) revert UnsupportedToken(token);
        address last = _tokens[_tokens.length - 1];
        _tokens[indexPlusOne - 1] = last;
        _tokenIndex[last] = indexPlusOne;
        _tokens.pop();
        delete _tokenIndex[token];
        delete feeds[token];
        emit FeedRemoved(token);
    }

    function setMaxStaleness(uint32 maxStaleness_) external onlyOwner {
        maxStaleness = maxStaleness_;
        emit MaxStalenessSet(maxStaleness_);
    }

    // ------------------------------------------------------------------------------------------
    // Views
    // ------------------------------------------------------------------------------------------

    /// @notice Whether `token` may be held by a basket.
    function isSupported(address token) public view returns (bool) {
        return token == baseAsset || feeds[token].aggregator != address(0);
    }

    /// @notice Every token with a feed. The base asset is supported too but is not in this list.
    function supportedTokens() external view returns (address[] memory) {
        return _tokens;
    }

    /// @notice Price of one whole token in USD, scaled by 1e18, and when it was last updated.
    /// @dev Never reverts on staleness. For the base asset returns (1e18, block.timestamp).
    function price(address token) external view returns (uint256 priceE18, uint256 updatedAt) {
        if (token == baseAsset) return (1e18, block.timestamp);
        (uint256 answer, uint256 updatedAt_, Feed memory feed) = _read(token);
        return (Math.mulDiv(answer, 1e18, 10 ** feed.feedDecimals), updatedAt_);
    }

    /// @notice Value of `amount` raw units of `token`, in base-asset units. Accepts stale prices.
    function quote(address token, uint256 amount) external view returns (uint256 baseValue) {
        (baseValue,) = _quote(token, amount);
    }

    /// @notice Same as `quote` but reverts if the feed answer is older than `maxStaleness`.
    function quoteFresh(address token, uint256 amount) external view returns (uint256 baseValue) {
        uint256 updatedAt;
        (baseValue, updatedAt) = _quote(token, amount);
        if (block.timestamp - updatedAt > maxStaleness) revert StalePrice(token, updatedAt);
    }

    /// @notice How many raw units of `token` are worth `baseValue` base-asset units (rounded down).
    function toTokenAmount(address token, uint256 baseValue) external view returns (uint256 amount) {
        if (token == baseAsset) return baseValue;
        (uint256 answer,, Feed memory feed) = _read(token);
        // amount = baseValue / 10^baseDec / (answer / 10^feedDec) * 10^tokenDec
        return Math.mulDiv(
            baseValue, 10 ** (uint256(feed.feedDecimals) + feed.tokenDecimals), answer * 10 ** baseDecimals
        );
    }

    // ------------------------------------------------------------------------------------------
    // Internals
    // ------------------------------------------------------------------------------------------

    function _quote(address token, uint256 amount) private view returns (uint256 baseValue, uint256 updatedAt) {
        if (token == baseAsset) return (amount, block.timestamp);
        (uint256 answer, uint256 updatedAt_, Feed memory feed) = _read(token);
        // baseValue = amount / 10^tokenDec * (answer / 10^feedDec) * 10^baseDec
        baseValue =
            Math.mulDiv(amount, answer * 10 ** baseDecimals, 10 ** (uint256(feed.feedDecimals) + feed.tokenDecimals));
        return (baseValue, updatedAt_);
    }

    function _read(address token) private view returns (uint256 answer, uint256 updatedAt, Feed memory feed) {
        feed = feeds[token];
        if (feed.aggregator == address(0)) revert UnsupportedToken(token);
        (, int256 answer_,, uint256 updatedAt_,) = IAggregatorV3(feed.aggregator).latestRoundData();
        if (answer_ <= 0) revert InvalidPrice(token);
        return (uint256(answer_), updatedAt_, feed);
    }
}
