# Security: trust, risks and known limitations

**Basecase has not been audited.** This document lists, as plainly as possible, who and what an
investor has to trust, what protections exist, and what is known to be unfinished. If you find
something missing here, treat it as a bug in the documentation.

## What an investor is trusting

### 1. The basket's creator

| The creator can | The creator cannot |
|---|---|
| Rebalance: trade the basket's tokens for other supported tokens | Withdraw or transfer investor assets anywhere |
| Collect their accrued fees | Change the fee, the cooldown or the slippage limit |
| Hand the creator role to another address | Trade into tokens the protocol does not support |
| | Trade at a price more than 1% away from the oracle (default) |
| | Rebalance more than once per cooldown (default 24 hours) |
| | Stop investors from redeeming |

**The remaining risk is value leakage through rebalancing.** Each rebalance trade may lose up to
`rebalanceSlippageBps` (1% by default) against the oracle price. A dishonest creator who is also
on the other side of the trade (providing the liquidity, or sandwiching the transaction) could
capture up to that amount on each traded position, once per cooldown. Over many days this adds
up. Mitigations today: the per-trade bound, the cooldown, the fact that every trade is a public
event, and that investors can leave at any time. Stronger mitigations worth adding: a cap on how
much of the basket can be traded per rebalance, a notice period before a rebalance executes, and
private transaction submission for rebalances.

A creator can also simply make bad investment decisions. That is the product working as intended.

### 2. The protocol owner

The owner of `BasketFactory`, `OracleRegistry` and the swap adapter can:

- **Change the swap adapter** every vault uses. Vaults verify balances themselves, so a hostile
  adapter cannot take more than each caller's own limits, but it can make every swap fail.
  Investors would then still have `redeemInKind`, which uses no adapter.
- **Change or remove price feeds.** A wrong feed could let a colluding creator rebalance at a bad
  price, and would distort in-kind fees and everything the UI displays. It cannot directly move
  investor money, because deposits and cash redemptions do not read the oracle.
- **Change the treasury address** and the defaults for *future* baskets.

The owner **cannot** touch assets in any vault, change any existing basket's fee terms, pause
redemptions, or upgrade contracts (nothing is upgradeable). For a real deployment the owner
should be a multisig with a timelock; today it is whatever address deploys.

### 3. The assets and infrastructure underneath

- **Coinbase, as issuer.** Tokens can be paused, and transfers can be blocked by policy. If one
  token in a basket is frozen, every operation that moves that token reverts, including in-kind
  redemption. A basket is only as redeemable as its least available token.
- **Chainlink feeds.** Used for rebalance bounds, in-kind fees and display. A feed that reports a
  wrong but positive price is not detected.
- **The DEX.** Thin liquidity means high price impact. Investors are protected by their own
  slippage limits, which means large orders in illiquid baskets will revert rather than fill
  badly.
- **USDC.** Treated as exactly $1. A USDC depeg would misprice cash sleeves in the oracle-based
  views and rebalance checks.

## Protections built in

| Risk | Protection |
|---|---|
| Oracle manipulation to mint cheap shares or over-withdraw | No oracle on the deposit or cash-redemption path. Backing is a fixed recipe |
| First-depositor or donation share-inflation attacks | Share price is not derived from balances, so donations do nothing until a rebalance folds them in for all holders |
| A dishonest swap adapter | Vault measures its own balances before and after every swap; allowances are exact and cleared after each call |
| Reentrancy | `nonReentrant` on every state-changing function |
| Creator draining via rebalance | Trades settle to the vault only; supported tokens only; oracle-bounded; fresh prices required; cooldown |
| Dodging the fee by moving shares | Cost basis moves with shares on transfer |
| Creator's address blocking redemptions | Fees are set aside and claimed separately, never pushed during a redemption |
| Accrued fees being traded away or double-counted | Fees are excluded from the backing balance used for rebalancing and the recipe |
| Rounding used to extract value | Buys round up, releases round down; dust stays with holders |
| Fee or terms changed after investing | All terms are fixed per vault except the holding fee, which the creator can change within a 2% a year cap; a rise takes effect only 7 days after it is announced, so holders can exit at the old rate |
| DEX or adapter failure trapping investors | `redeemInKind` needs no swaps |
| Creator role sent to a wrong address | Two-step transfer |

## Known limitations

These are real and unresolved. None is hidden.

1. **No audit, no formal verification, no bug bounty.**
2. **Deployed only to Base Sepolia with mock stocks, and never used with real funds.** The full
   flow has been run against the
   real stock tokens and pools only in simulation: a fork test suite and a dry run executed by a
   Base node (see [BASE-INTEGRATION.md](BASE-INTEGRATION.md)). In those runs a vault could hold
   and transfer all ten tokens, but the issuer can change a token's transfer policy at any time.
3. **Liquidity is real but finite.** Each stock trades in one Aerodrome pool holding roughly
   0.2 to 1.2 million USDC. A deposit, redemption or rebalance that is large relative to a pool
   moves its price. The routes are fixed per stock by the adapter's owner; if liquidity migrates
   to another pool, the owner must update them.
4. **Rebalance value leakage** as described above.
5. **Every stock must have its own USDC pool.** Deposits and redemptions swap each stock
   directly against USDC; rebalances between two stocks go through USDC in two hops and pay
   both pools' fees. A stock with no USDC pool cannot be held.
6. **All-or-nothing baskets.** If one constituent cannot be bought or sold, deposits and cash
   redemptions for the whole basket revert. In-kind redemption still works unless the token
   itself is frozen.
7. **Composition cannot change while a basket has no investors.** `rebalance` requires
   outstanding shares. A creator who wants a different mix before anyone invests should create a
   new basket (or invest a small amount first).
8. **A removed price feed disables a basket's oracle functions** (rebalance, in-kind redemption,
   NAV views) until a feed is restored. Deposits and cash redemptions keep working.
9. **In-kind fees use the last oracle price,** which may be stale outside market hours.
10. **No protection against sandwiching beyond slippage limits.** Investors set their own limits;
    the default in the app is 1%.
11. **Cost basis follows shares.** A buyer of shares on a secondary market inherits the seller's
    cost basis. See [FEE-MODEL.md](FEE-MODEL.md).
12. **Event history is read with `eth_getLogs` from the deployment block.** On a public RPC with
    range limits, the activity feed will need an indexer once there is real history.
13. **The local demo's built-in accounts use Anvil's published private keys.** They are offered
    only when the deployment file is marked `local`. Never send real funds to them.

## Regulatory note

This is not legal advice. A product that pools money from the public into securities and pays a
manager from the profits is, in most jurisdictions, a regulated collective investment scheme, and
the manager a regulated adviser. Tokenized stocks on Base are restricted to eligible non-US
persons. Anyone launching this beyond a demo needs legal advice on licensing, investor
eligibility, geo-restrictions and disclosures first.

## Before real funds: a checklist

- [ ] Independent audit of the four core contracts
- [x] Locate the real pools and wire the adapter to them (done in simulation, 15 November 2026)
- [x] Confirm in simulation that a vault can hold and transfer the tokens
- [ ] Repeat deposit, redeem, in-kind redeem and rebalance on mainnet with small real amounts
- [ ] Monitor pool liquidity per stock and move routes when it migrates
- [ ] Owner moved to a multisig with a timelock
- [ ] Per-rebalance turnover cap and notice period
- [ ] Invariant tests with a full handler (random sequences of all actions by many actors)
- [ ] Monitoring for feed staleness, token pauses and adapter failures
- [ ] Legal review and geo-restriction in the web app
