# Architecture

This document explains how Basecase is put together and why. For the function-by-function
reference see [CONTRACTS.md](CONTRACTS.md); for the fee arithmetic see [FEE-MODEL.md](FEE-MODEL.md).

## The pieces

```
                         creators                       investors
                            |                               |
                     createBasket()                 deposit() / redeem()
                            v                               v
  +-----------------+   deploys   +--------------------------------------------+
  |  BasketFactory  | ----------> |  BasketVault  (one per basket, an ERC-20)  |
  |  directory +    |             |  - holds the stocks                        |
  |  protocol       | <---------- |  - mints / burns shares                    |
  |  settings       |  reads the  |  - tracks each holder's cost basis         |
  +-----------------+  adapter &  |  - charges the profit-share fee            |
                       treasury   |  - lets the creator rebalance, with limits |
                                  +----------+-----------------+---------------+
                                             |                 |
                                    prices   |                 |  swaps
                                             v                 v
                                  +------------------+   +----------------+
                                  |  OracleRegistry  |   |  ISwapAdapter  |
                                  |  Chainlink feeds |   |  (one per DEX) |
                                  |  + token list    |   +--------+-------+
                                  +------------------+            |
                                                          Aerodrome Slipstream
                                                          (or MockDex locally)
```

| Contract | Job | Who controls it |
|---|---|---|
| `BasketFactory` | Creates baskets from a list of tokens and weights; keeps the list of all baskets; holds protocol-wide settings | Protocol owner |
| `BasketVault` | One basket. Holds the tokens, issues shares, runs deposits, redemptions, fees and rebalances | The basket's creator, within fixed limits |
| `OracleRegistry` | Maps each supported token to a Chainlink price feed; converts token amounts to USDC value | Protocol owner |
| `ISwapAdapter` | The single interface vaults trade through; one implementation per DEX | Protocol owner chooses which one is active |

There is no backend, database or indexer. The web app reads everything from these contracts and
their event logs.

## The central idea: a fixed recipe per share

Most pooled-investment contracts work like a pot: you own a percentage of whatever the pot is
worth, so every deposit and withdrawal needs a trustworthy price for the whole pot. Get that
price wrong, even briefly, and someone can mint shares cheaply or withdraw too much.

Basecase works like an ETF creation unit instead. Each basket stores, for every token it holds,
`unitsPerShare`: the exact raw amount of that token backing one whole share. For example:

```
1 share of AICOMP = 0.24881 NVDAc + 0.057427 MSFTc + 0.101732 GOOGLc
```

- **To mint shares**, the vault buys exactly that recipe, multiplied by the number of shares.
- **To burn shares**, the vault sells exactly that recipe, multiplied by the number of shares.

Because issuing and redeeming are "deliver the recipe" operations rather than "your slice of the
pot at today's price", **no price oracle is involved in moving investors' money in or out**. The
investor is protected by their own limits (most USDC they will pay, least USDC they will accept),
which the vault enforces against what really happened on the DEX. This removes the most common
class of vault exploit (oracle manipulation, first-depositor share inflation, donation attacks)
by construction.

The recipe changes only when the creator rebalances, and the result is published in a
`Rebalanced` event.

### The solvency invariant

For every token in every basket, at all times:

```
tokens held as backing  >=  unitsPerShare x totalSupply / 1e18
```

Deposits round the amount to buy **up**; redemptions round the amount to release **down**. Any
rounding dust therefore stays in the vault, and is folded into the recipe at the next rebalance
(it belongs to all holders). A fuzz test checks the invariant across random deposits, price moves
and redemptions.

## Flows

### Creating a basket

1. The creator calls `BasketFactory.createBasket(name, symbol, description, tokens, weightsBps, performanceFeeBps)`.
2. The factory checks every token is supported, there are no duplicates, weights sum to 100%, and
   the fee is at most 20%.
3. It converts each weight into units at the current oracle price so that one share is worth 100
   USDC. A 40% weight in a $160 stock becomes `100 x 0.40 / 160 = 0.25` tokens per share.
4. It deploys a new `BasketVault` and records it in the directory.

The oracle is used here only to translate "40%" into a quantity. No money moves at creation.

### Investing (`deposit`)

1. The investor approves the vault to spend up to `maxBaseIn` USDC and calls
   `deposit(shares, maxBaseIn, receiver, swapData)`.
2. The vault pulls `maxBaseIn`, then for each token buys exactly the recipe amount through the
   swap adapter (an exact-output swap), checking its own balance afterwards to confirm delivery.
3. Whatever USDC is left is refunded. The amount actually spent becomes the receiver's cost basis.
4. Shares are minted.

`maxBaseIn` is a ceiling, not the price. The web app sets it to the investor's budget and sizes
`shares` so the purchase fits even if prices move by the chosen slippage tolerance.

### Redeeming (`redeem`)

1. The investor calls `redeem(shares, minBaseOut, receiver, swapData)`.
2. The vault burns the shares and removes the matching slice of cost basis.
3. For each token it sells the recipe amount through the adapter and counts the USDC that arrives.
4. It computes the fee on the profit, sets the fee aside, checks the remainder is at least
   `minBaseOut`, and pays the investor.

### Redeeming in kind (`redeemInKind`)

No swaps. The vault hands over the underlying tokens directly, withholding the fee as a fraction
of each token (valued at oracle prices). This is the escape hatch: it works if the DEX has no
liquidity, the adapter is misconfigured, or the protocol owner disappears.

### Rebalancing (`rebalance`)

The creator submits a list of trades, each "sell this much of token A for token B". For each one
the vault:

1. requires that A is currently in the basket and B is a supported token;
2. reads a **fresh** oracle price for both sides (reverts if a feed is stale);
3. executes the swap through the adapter, into the vault itself;
4. requires the value received to be within `rebalanceSlippageBps` (default 1%) of the value sold.

After all trades the recipe is recomputed from what the vault actually holds, divided by shares
outstanding. Tokens that were sold out are dropped. Rebalances are limited to one per cooldown
period (default 24 hours).

The web app turns target weights into this trade list in the creator's browser
([web/src/lib/rebalance.ts](../web/src/lib/rebalance.ts)) and shows it before signing. Every
trade routes through USDC: sell what is overweight, then buy what is underweight.

## Where the oracle is, and is not, used

| Operation | Uses oracle? | Why |
|---|---|---|
| Deposit | No | Settles at real DEX prices against the investor's limit |
| Cash redemption | No | Same |
| Fee on cash redemption | No | Computed from real USDC in and out |
| Basket creation | Yes, last price | Only to turn weights into quantities |
| Rebalance | Yes, must be fresh | To stop a creator trading at bad prices |
| In-kind redemption fee | Yes, last price | No sale happens, so value must be estimated |
| Everything the UI shows (share price, returns, P&L) | Yes, last price | Display only |

This split matters on Base specifically. Stock price feeds stop updating outside US market hours
and hold their last value, while DEX trading continues around the clock. Because deposits and
redemptions do not read the oracle, **investors can enter and exit 24/7**. Rebalancing requires
fresh prices, so it is effectively limited to market hours, which is when a creator should be
trading stocks anyway.

## Why vaults trade through an adapter

Tokenized-stock liquidity on Base is young and may move between venues. `ISwapAdapter` has two
functions (exact-in and exact-out). The vault never trusts what an adapter returns: it measures
its own balances before and after each call. So:

- a new DEX needs only a new small adapter, not new vaults;
- the protocol owner can switch every vault to a new adapter with one call;
- a broken or even malicious adapter cannot take more than the limits each caller set. The worst
  outcome is that swaps revert, and investors still have `redeemInKind`.

A test (`test_deposit_revertsIfAdapterDeliversNothing`) uses an adapter that steals the input to
prove the vault catches it.

## Share multipliers (dividends and splits)

Coinbase tokenized stocks do not pay cash dividends or change balances on a split. Instead each
token has a multiplier: the number of underlying shares one token represents. A dividend raises
it slightly; a 2-for-1 split doubles it.

Basecase needs no special handling for this, for two reasons. The vault holds raw token balances,
which do not change. And the Chainlink feeds are total-return: they report the price of one
token (underlying share price times multiplier), not of one underlying share. So dividends show
up automatically as a higher token price, and basket holders receive them through a higher share
value.

## Design decisions and the alternatives rejected

| Decision | Alternative | Why this way |
|---|---|---|
| Fixed recipe per share | Pooled NAV vault (ERC-4626 style) | No oracle on the money path; immune to share-price manipulation |
| Vault holds the assets | Investor holds tokens, app just batches orders (how smallcase works) | A profit-share fee cannot be enforced if the investor can sell tokens outside the system |
| Fee on each investor's realised profit | Fund-level high-water mark | Matches "proportional to profit" exactly and needs no oracle. See [FEE-MODEL.md](FEE-MODEL.md) |
| Fees set aside, then claimed | Fees sent during redemption | A blocked creator address cannot freeze redemptions |
| Terms fixed per basket, except the holding fee | Fully adjustable by creator or protocol | Investors can rely on the deal they saw; the holding fee can follow the creator's costs, but is capped at 2% and rises need 7 days' notice |
| Holding fee taken in kind from every holding | Mint fee shares to the creator | Keeps the fixed per-share recipe and needs no oracle; keeps fee income separate from the creator's own stake |
| One vault contract per basket | One contract holding all baskets | Each basket is its own ERC-20 and its assets are isolated from every other basket |
| USDC as the only currency in and out | Any token in | Cost basis and profit need one unit of account |
| At most 12 tokens per basket | Unlimited | Keeps gas for a deposit or redemption bounded |
| No upgradeable proxies | Upgradeable contracts | Nobody can change the rules of an existing basket |
