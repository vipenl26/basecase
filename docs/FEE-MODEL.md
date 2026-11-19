# The fee model

A creator runs a basket like a fund manager, in the open, and can charge two fees. Both are set
by the creator, both are shown on the basket page before anyone invests, and both are capped by
the contract:

| Fee | What it is | Range | Can the creator change it? |
|---|---|---|---|
| **Holding fee** | A yearly percentage of what the basket holds, like an ETF's expense ratio | 0% to 2% a year | Yes, at any time. Cuts apply at once; rises take effect 7 days after they are announced |
| **Profit share** | A percentage of the profit each investor actually takes home | 0% to 20% of profit | No, fixed when the basket is created |

A creator can use either, both or neither. The protocol keeps a fixed slice of every fee
(default 10%). There is no entry fee and no exit fee.

The basket page also shows how much of their own money the creator has put into the basket
(what they paid and what it is worth now), so investors can see whether the creator has skin in
the game.

This document shows the arithmetic for both fees and explains why they work this way.

## The holding fee

### The rule

The vault charges the fee by taking a time-pro-rata slice of every holding, then shrinking the
per-share recipe to match. Nobody has to send a payment, and every holder pays in proportion to
what they hold, for as long as they hold it:

```
fraction        = managementFeeBps x secondsElapsed / (10,000 x 365 days)
taken (each token) = holding x fraction
protocol part   = taken x protocolFeeShareBps / 10,000
creator part    = taken - protocol part
unitsPerShare   = what is left / totalSupply
```

- It is charged at most once an hour, automatically before every deposit, redemption, rebalance
  and fee claim, and by anyone who calls `accrueManagementFee()`. Because it runs before a
  deposit, a new investor never pays for time before they joined.
- The fee is taken in kind: the creator and the protocol receive the basket's own tokens (stocks
  and USDC, in the basket's proportions), which they claim like any other accrued fee.
- While a basket has no investors, nothing is charged.

The code is `_accrueManagementFee` in [BasketVault.sol](../contracts/src/BasketVault.sol).

### Changing it

`setManagementFee(newBps)` is creator-only and capped at 200 (2% a year).

- **A cut, or no change,** applies immediately and cancels any announced rise.
- **A rise** is announced, not applied. It takes effect 7 days later (`FEE_INCREASE_DELAY`). The
  basket page shows a notice with the new rate and the date, so holders can redeem first at the
  old rate. Time before the rise takes effect is charged at the old rate, time after at the new
  one.

### Example

A basket charges 1% a year and holds $100,000. After a year the vault has moved $1,000 of its
holdings into fees: $900 for the creator and $100 for the protocol. The share price is 1% lower
than it would otherwise be. An investor who held $1,000 for six months paid about $5.

If the creator announces a rise to 1.5%, nothing changes for 7 days; then the higher rate applies
from that moment on.

## The profit share

### The rule

When an investor redeems shares, the vault compares what those shares sold for with what the
investor originally paid for them:

```
profit       = max(0, proceeds - costBasisOfSharesRedeemed)
fee          = profit x performanceFeeBps / 10,000
protocolFee  = fee x protocolFeeShareBps / 10,000
creatorFee   = fee - protocolFee
investorGets = proceeds - fee
```

- `performanceFeeBps` is chosen by the creator when the basket is created, between 0 and 2,000
  (0% to 20%). It can never be changed afterwards.
- `protocolFeeShareBps` is the protocol's slice of the fee (default 1,000, i.e. 10% of the fee,
  hard-capped at 25%). It is copied into the basket at creation and also never changes.
- Profit is measured on real cash in and out, so it already reflects the holding fee: an investor
  never pays a profit share on value the holding fee took.

Both numbers are public `immutable` values on the vault, so anyone can check the deal on-chain.
The code is `_splitFee` in [BasketVault.sol](../contracts/src/BasketVault.sol).

### Worked examples

All examples use a 10% profit share, no holding fee, and the default 10% protocol slice.

### 1. Redeem at a profit

Alice invests 1,000 USDC and receives 10 shares. The stocks rise 20%. She redeems all 10 shares
and the vault sells the backing for 1,200 USDC.

| | USDC |
|---|---|
| Proceeds | 1,200.00 |
| Alice paid | 1,000.00 |
| Profit | 200.00 |
| Fee (10% of profit) | 20.00 |
| of which creator | 18.00 |
| of which protocol | 2.00 |
| **Alice receives** | **1,180.00** |

The fee is 10% of the 200 profit, not 10% of the 1,200 proceeds.

### 2. Redeem at a loss

Same start, but the stocks fall 20% and the backing sells for 800 USDC.

| | USDC |
|---|---|
| Proceeds | 800.00 |
| Alice paid | 1,000.00 |
| Profit | 0 |
| Fee | 0 |
| **Alice receives** | **800.00** |

### 3. Partial redemption

Alice holds 10 shares that cost 1,000 USDC. After a 20% rise she redeems 4 shares for 480 USDC.
Four tenths of her shares carry four tenths of her cost basis:

| | USDC |
|---|---|
| Proceeds | 480.00 |
| Cost basis of the 4 shares | 400.00 |
| Profit | 80.00 |
| Fee | 8.00 |
| **Alice receives** | **472.00** |

Her remaining 6 shares keep a cost basis of 600 USDC.

### 4. Buying more at a different price

Alice buys 10 shares for 1,000 USDC, the price doubles, and she buys 10 more for 2,000 USDC. Her
cost basis is now 3,000 USDC across 20 shares (an average of 150 per share). If she sells all 20
at the doubled price she receives 4,000, the profit is 1,000 and the fee is 100. Cost basis is
averaged across everything an address holds; there is no first-in-first-out lot tracking.

### 5. Trading costs come out before the creator is paid

Profit is measured on real cash in and real cash out. DEX fees and price impact on the way in
raise the cost basis; on the way out they lower the proceeds. If the market is flat and Alice
buys and sells, she ends up slightly down because of trading costs, so there is no profit and no
fee. The creator is never paid on paper gains that trading costs wiped out.

Every one of these cases is a test in
[contracts/test/BasketVault.t.sol](../contracts/test/BasketVault.t.sol).

## How cost basis is tracked

- `costBasis[account]` is the total USDC the account paid for the shares it currently holds.
- A deposit adds exactly the USDC the vault spent (after the refund of unused USDC).
- A redemption of `s` shares out of a balance `b` removes `costBasis x s / b`.
- A **transfer** of shares moves the same pro-rata slice of cost basis to the receiver.

That last point closes the obvious loophole. If cost basis stayed behind when shares moved, an
investor sitting on a gain could shuffle shares between wallets to end up redeeming from one whose
recorded cost is high, and pay no fee. Because basis travels with the shares, moving them around
changes nothing: whoever redeems pays the fee on the gain since the shares were first bought with
USDC.

A side effect to be aware of: if basket shares are sold on a secondary market, the buyer inherits
the seller's cost basis rather than the price they paid the seller. Shares with a low cost basis
carry a larger latent fee, so they are worth slightly less than shares with a high one. Basket
shares are best treated as a position you enter and exit through the vault.

## When the creator actually receives money

Fees are not sent to the creator during a redemption. They are set aside inside the vault
(`accruedCreatorFees`) and the creator, or anyone on their behalf, calls `claimCreatorFees` to
collect. This "pull" pattern means a problem with the creator's address (for example a USDC
blacklisting) can never block investors from redeeming. Set-aside fees are excluded from the
vault's backing, so they cannot be traded during a rebalance or counted as investor assets.

## In-kind redemptions

An investor can also withdraw the underlying tokens instead of USDC (`redeemInKind`), which works
even if every DEX is down. No sale happens, so there are no cash proceeds to measure. The vault
values the withdrawn tokens at the oracle's last price, computes the fee the same way, and
withholds the same fraction of every token. The creator then claims those tokens instead of USDC.

Example: the withdrawn tokens are worth 1,200 at oracle prices against a cost basis of 1,000. The
fee is 20, which is 1/60 of the value, so 1/60 of each token is withheld.

## Why this design

**Why charge on realised profit per investor, rather than a fund-wide high-water mark?**
The usual hedge-fund approach mints new shares to the manager whenever the fund's share price
passes its previous peak. It keeps shares perfectly interchangeable, but it needs a trusted
on-chain price to mint against, and it is unfair at the edges: someone who buys below the peak
rides back up for free, and someone who buys at the peak pays for gains they did not get. The
per-investor rule is the literal reading of "proportional to the profit": each person pays on
their own gain, measured in real USDC, with no oracle involved in a cash redemption.

**Why offer a holding fee as well?** A profit share alone pays the creator only when investors
redeem at a profit, which can mean no income for months. A holding fee pays steadily, the way
fund managers are usually paid. Offering both lets each creator choose, and investors see the
choice before they invest.

**Why can the creator change the holding fee, but not the profit share?** Running a basket costs
more or less over time, so the holding fee can follow. The 7-day notice on rises keeps it fair:
nobody is charged a higher fee they had no chance to avoid. The profit share is fixed because a
change would apply to gains already earned under the old terms.

**Why take the holding fee in kind rather than by minting shares?** Each share is backed by a
fixed recipe of tokens. Taking a slice of the tokens keeps that true and needs no price oracle
for the charge itself. Minting new shares to the creator would dilute the recipe and mix fee
income into the creator's own stake, which the basket page shows separately.

**Why the caps (2% a year, 20% of profit)?** So "small fee" is enforced by code rather than by
promise. The caps are constants in [BasketVault.sol](../contracts/src/BasketVault.sol) and
[BasketFactory.sol](../contracts/src/BasketFactory.sol).

## Known limits of the model

- **The profit share is paid only when investors redeem.** A basket that is up 50% with no
  redemptions has paid its creator no profit share yet. The basket page shows the creator what is
  accrued and what would be owed if holders exited now. The holding fee accrues regardless.
- **The holding fee is charged at most hourly.** Someone who enters and leaves within the same
  hour may pay up to an hour more or less than exact. At 2% a year, an hour is 0.0002%.
- **No loss carry-forward across separate positions.** If an investor loses money in one basket
  and makes money in another, the profitable basket still charges its fee. Within one basket,
  averaging handles this naturally.
- **In-kind fees depend on the oracle's last price.** Outside market hours that price can be
  hours old, so the in-kind fee can be slightly high or low. Cash redemptions are unaffected.
- **Rounding.** Fees round down, in the investor's favour, by at most one unit (0.000001 USDC).
