# Contract reference

Every external function, event and error, by contract. Source is in
[contracts/src/](../contracts/src/) and carries the same information as NatSpec comments.

Conventions used throughout:

- **Shares** have 18 decimals. `1e18` is one whole share.
- **Base asset** is USDC, 6 decimals. All values, cost bases and fees are in raw USDC units.
- **bps** means basis points: 10,000 bps = 100%.
- Tokenized stocks on Base have 8 decimals.

---

## BasketFactory

[contracts/src/BasketFactory.sol](../contracts/src/BasketFactory.sol). Creates baskets and holds
protocol-wide settings. Owned by the protocol (`Ownable2Step`).

### Constants

| Name | Value | Meaning |
|---|---|---|
| `MAX_PERFORMANCE_FEE_BPS` | 2,000 | A creator's profit share cannot exceed 20% |
| `MAX_PROTOCOL_FEE_SHARE_BPS` | 2,500 | The protocol's slice of that fee cannot exceed 25% |
| `MAX_REBALANCE_SLIPPAGE_BPS` | 500 | Rebalance oracle tolerance cannot exceed 5% |
| `INITIAL_SHARE_PRICE` | 100 | Every basket starts at 100 USDC per share |

### State

| Name | Meaning |
|---|---|
| `baseAsset` (immutable) | USDC |
| `oracle` (immutable) | The `OracleRegistry` |
| `swapAdapter` | Adapter all vaults trade through. Vaults read it on every call |
| `treasury` | Receives the protocol's fee share |
| `protocolFeeShareBps`, `rebalanceSlippageBps`, `rebalanceCooldown` | Defaults copied into each **new** basket |

### Functions

**`createBasket(name, symbol, description, tokens, weightsBps, performanceFeeBps) → vault`**
Anyone can call it; the caller becomes the creator. Deploys a `BasketVault`.

- `tokens` must all be supported by the oracle registry, with no duplicates, at most 12.
- `weightsBps` must sum to exactly 10,000 and each must be large enough to buy a non-zero amount.
- `performanceFeeBps` must be at most 2,000.
- Reverts: `EmptyName`, `FeeTooHigh`, `LengthMismatch`, `UnsupportedToken`, `DuplicateToken`,
  `WeightTooSmall`, `InvalidWeights`.
- Emits `BasketCreated`.

**`allBaskets() → address[]`**, **`basketCount() → uint256`**, **`basketsByCreator(creator) → address[]`**, **`isBasket(vault) → bool`**
The directory. `basketsByCreator` records who launched a basket and is not updated if the creator
role is later transferred.

**`setSwapAdapter(adapter)`**, **`setTreasury(treasury)`**, **`setDefaults(protocolFeeShareBps, rebalanceSlippageBps, rebalanceCooldown)`**
Owner only. `setDefaults` affects baskets created afterwards; existing baskets keep their terms.

### Events

`BasketCreated(vault, creator, name, symbol, tokens, weightsBps, unitsPerShare, performanceFeeBps, managementFeeBps)`,
`SwapAdapterSet`, `TreasurySet`, `DefaultsSet`.

---

## BasketVault

[contracts/src/BasketVault.sol](../contracts/src/BasketVault.sol). One basket. It is an ERC-20
(the share token) and holds the basket's assets. Deployed only by the factory. Not upgradeable.

### Immutable terms

| Name | Meaning |
|---|---|
| `factory`, `baseAsset`, `oracle` | Wiring |
| `performanceFeeBps` | Creator's share of realised profit |
| `protocolFeeShareBps` | Protocol's slice of that fee |
| `rebalanceSlippageBps` | How far from oracle value a rebalance trade may execute |
| `rebalanceCooldown` | Minimum seconds between rebalances |
| `createdAt` | Creation timestamp |

### State

| Name | Meaning |
|---|---|
| `description` | The thesis text, set once at creation |
| `creator`, `pendingCreator` | Who manages the basket and receives fees |
| `unitsPerShare(token)` | Raw token amount backing one whole share |
| `isConstituent(token)` | Whether the token is currently in the basket |
| `costBasis(account)`, `totalCostBasis` | USDC paid for shares currently held |
| `accruedCreatorFees(token)`, `accruedProtocolFees(token)` | Fees earned and not yet claimed |
| `lifetimeCreatorFees`, `lifetimeProtocolFees`, `lifetimeDeposits`, `lifetimeRedemptions` | Running totals in USDC |
| `lastRebalanceAt`, `rebalanceCount` | Rebalance history |
| `managementFeeBps` | Annual holding fee in force (0 to `MAX_MANAGEMENT_FEE_BPS` = 200) |
| `pendingManagementFeeBps`, `pendingManagementFeeAt` | An announced rise and when it takes effect (0 when none) |
| `lastFeeAccrual` | When the holding fee was last charged |

Holding-fee constants: `MAX_MANAGEMENT_FEE_BPS` (200, i.e. 2% a year), `FEE_INCREASE_DELAY`
(7 days), `MIN_FEE_ACCRUAL_INTERVAL` (1 hour), `YEAR` (365 days).

### Investor functions

**`deposit(shares, maxBaseIn, receiver, swapData) → baseSpent`**
Buy `shares`. The caller must first approve the vault for `maxBaseIn` USDC. The vault buys the
exact backing, refunds unused USDC, mints shares to `receiver` and adds `baseSpent` to the
receiver's cost basis.

- `swapData`: empty array, or one routing hint per constituent in `getTokens()` order.
- Reverts: `ZeroShares`, `ZeroAddress`, `SwapDataLengthMismatch`, `ShortDelivery` (the adapter
  did not deliver), `MaxBaseInExceeded`, or any revert from the adapter (for example when the
  price exceeds `maxBaseIn`).
- Emits `Deposited(payer, receiver, shares, baseSpent)`.

**`redeem(shares, minBaseOut, receiver, swapData) → (baseOut, fee)`**
Sell `shares` of the caller's balance for USDC. Charges the profit-share fee. Reverts with
`InsufficientOutput` if the net amount is below `minBaseOut`.

- Emits `Redeemed(holder, receiver, shares, grossProceeds, costBasisRedeemed, creatorFee, protocolFee, netProceeds)`.

**`redeemInKind(shares, receiver) → (tokens, amounts)`**
Withdraw the underlying tokens with no swaps. The fee is withheld as a fraction of each token,
valued at the oracle's last price.

- Emits `RedeemedInKind(holder, receiver, shares, oracleValue, costBasisRedeemed, feeValue)`.

**`transfer` / `transferFrom`** (standard ERC-20)
Moving shares also moves the pro-rata cost basis. Emits `CostBasisMoved(from, to, shares, costBasis)`
in addition to `Transfer`.

### Creator functions

**`rebalance(trades)`**
Creator only. Each `Trade` is `{tokenIn, tokenOut, amountIn, minAmountOut, data}`.

- `tokenIn` must be a current constituent; `tokenOut` must be supported by the oracle.
- `amountIn` of `type(uint256).max` means the vault's whole balance of `tokenIn`.
- Each trade must return at least `minAmountOut` and at least
  `oracleValue(amountIn) x (1 - rebalanceSlippageBps)`, using prices no older than the registry's
  `maxStaleness`.
- Afterwards the recipe is recomputed from balances; sold-out tokens are removed.
- Reverts: `NotCreator`, `NoSupply`, `CooldownActive`, `NotConstituent`, `SameToken`,
  `UnsupportedToken`, `AmountExceedsBalance`, `TradeBelowMinimum`, `OracleSlippageExceeded`,
  `TooManyTokens`, `InvalidComposition`, and `StalePrice` from the registry.
- Emits one `TradeExecuted` per trade, then `Rebalanced(rebalanceId, tokens, unitsPerShare)`.

To move from stock A to stock B, send two trades in one call: A to USDC, then USDC to B.

**`setManagementFee(newBps)`**
Creator only. A cut (or no change) applies immediately and cancels any announced rise. A rise is
stored as pending and takes effect `FEE_INCREASE_DELAY` later. Charges the fee owed so far first.

- Reverts: `NotCreator`, `FeeTooHigh` (above 200).
- Emits `ManagementFeeChanged(previousBps, newBps)` for a cut, or
  `ManagementFeeChangeScheduled(currentBps, newBps, effectiveAt)` for a rise. When a rise comes
  into force, `ManagementFeeChanged` is emitted at the next charge.

**`accrueManagementFee()`**
Anyone. Charges the holding fee owed since the last charge (at most once per
`MIN_FEE_ACCRUAL_INTERVAL`). Also runs automatically before `deposit`, `redeem`,
`redeemInKind`, `rebalance` and both fee claims. Moves `fraction` of every holding into the
accrued fees, split with the protocol, and recomputes `unitsPerShare` from what is left.

- Emits `ManagementFeeCharged(fraction, value, creatorValue, protocolValue)`, with `fraction`
  scaled to 1e18 and values in USDC at oracle prices.

**`managementFeeInfo() → (currentBps, pendingBps, pendingAt, accruedFraction)`**
View. The rate in force now (an announced rise counts once its time has come), any rise still
waiting, and the fraction of holdings the next charge would take.

**`transferCreator(newCreator)`** then **`acceptCreator()`**
Two-step hand-over of the creator role. The new address must accept, so the role cannot be sent
to a wrong address by mistake.

### Fee claims (callable by anyone)

**`claimCreatorFees(tokens)`** pays accrued fees for the listed tokens to `creator`.
**`claimProtocolFees(tokens)`** pays them to the factory's `treasury`.
Anyone can trigger the payout; the destination is fixed. Emits `CreatorFeesClaimed` /
`ProtocolFeesClaimed`.

### Views

| Function | Returns |
|---|---|
| `getTokens()` | Constituent addresses, in the order `swapData` expects |
| `getComposition()` | `(tokens, unitsPerShare, backingBalances, oracleValues)` |
| `navPerShare()` | Oracle value of one share, in USDC units |
| `totalValue()` | Oracle value of all shares |
| `quoteDeposit(shares)` | `(tokens, amountsToBuy, oracleCostEstimate)` |
| `positionOf(account)` | `(shares, costBasis, oracleValue, feeIfExitedNow)` |

Oracle-based views are informational. They do not determine what an investor pays or receives.

---

## OracleRegistry

[contracts/src/OracleRegistry.sol](../contracts/src/OracleRegistry.sol). The supported-token list
and price source. Owned by the protocol.

| Function | Meaning |
|---|---|
| `setFeed(token, aggregator)` | Owner. Support a token, or replace its Chainlink feed |
| `removeFeed(token)` | Owner. Stop supporting a token |
| `setMaxStaleness(seconds)` | Owner. Maximum feed age accepted by `quoteFresh` |
| `isSupported(token)` | True for USDC and any token with a feed |
| `supportedTokens()` | All tokens with a feed (USDC is supported but not listed) |
| `price(token)` | `(USD price of one whole token x 1e18, updatedAt)` |
| `quote(token, amount)` | Value of a raw amount, in USDC units, at the last price |
| `quoteFresh(token, amount)` | Same, but reverts with `StalePrice` if the feed is too old |
| `toTokenAmount(token, baseValue)` | Raw token amount worth `baseValue` USDC units |

USDC is hard-coded as worth exactly 1.00. Errors: `UnsupportedToken`, `InvalidPrice` (feed
answer is zero or negative), `StalePrice`, `ZeroAddress`, `BaseAssetHasNoFeed`.

---

## ISwapAdapter and adapters

[contracts/src/interfaces/ISwapAdapter.sol](../contracts/src/interfaces/ISwapAdapter.sol)

```solidity
function swapExactIn(tokenIn, tokenOut, amountIn, minAmountOut, recipient, data) returns (amountOut);
function swapExactOut(tokenIn, tokenOut, amountOut, maxAmountIn, recipient, data) returns (amountIn);
```

Both pull `tokenIn` from the caller using an allowance the vault sets just before the call and
clears just after. `data` is an optional venue-specific routing hint.

**`SlipstreamAdapter`** ([source](../contracts/src/adapters/SlipstreamAdapter.sol)) trades
through an Aerodrome Slipstream router. Constructor: `(owner, router, hub)`, where `hub` is the
token every stock is paired with (USDC). A pool is identified by its two tokens and a tick
spacing. The route for a swap is chosen in this order:

1. `data`, if it is `abi.encode(int24 tickSpacing)`: one hop through that pool.
2. The pool the owner set for the pair with `setTickSpacing(tokenA, tokenB, tickSpacing)`: one hop.
3. If both tokens have a pool set against the hub: two hops, `tokenIn -> hub -> tokenOut`.
   This is the route a stock-to-stock rebalance takes, because no stock/stock pools exist.
4. Otherwise it reverts with `NoRoute(tokenIn, tokenOut)`.

| Function | Who | What |
|---|---|---|
| `setTickSpacing(tokenA, tokenB, tickSpacing)` | Owner | Set or clear (0) the default pool for a pair. Token order does not matter |
| `tickSpacingOf(tokenA, tokenB)` | Anyone | The configured tick spacing, 0 if none |
| `router()`, `hub()` | Anyone | The immutable router and hub token |

Holds no funds between calls. Ownership is two-step (`Ownable2Step`). The pools it is
configured for on Base are listed in [BASE-INTEGRATION.md](BASE-INTEGRATION.md).

---

## Mocks (local development only)

[contracts/src/mocks/](../contracts/src/mocks/). Never deploy these to a real network.

| Contract | Purpose |
|---|---|
| `MockERC20` | A token anyone can mint. Stands in for USDC and the stocks |
| `MockAggregator` | A Chainlink-shaped feed whose price anyone can set (`setPrice`, `touch`, `setUpdatedAt`) |
| `MockDex` | A swap adapter with unlimited liquidity that trades at the oracle price minus a settable fee |
