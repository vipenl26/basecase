# Stocks Maxxing Season: notes for a submission

Basecase was started in response to Base's
[Stocks Maxxing Season](https://www.base.org/stocksmaxxing). This page collects what the
campaign asks for and where Basecase stands. It is a summary of the campaign page and
[official rules](https://www.base.org/stocksmaxxing/rules) as read on 14 November 2026; check
both again before submitting, because rewards, dates and criteria can change.

The announcement post on X (the first link in the original brief) could not be read
automatically, so nothing here is taken from it.

## The campaign

- One month, **5 November to 5 December 2026**, "$100,000+ in rewards".
- Timeline: applications opened 5 Nov; partner brainstorm 6 to 13 Nov; build and launch 13 Nov to
  5 Dec; **submit by 5 Dec**. Times default to UTC (IST is UTC+5:30), so confirm the exact
  cut-off on the campaign page.
- Three tracks, judged separately:
  1. Meme and Community Economies
  2. Agentic Stock Finance
  3. **Programmable Stock Markets**: "custom portfolios, indexes, structured products,
     financing tools, prediction markets, and market infrastructure"
- Partners: o1 Exchange, Bankr, Stonks Exchange, BaseStonk, Feel.cash, Hydropump by Hydrex.

## Where Basecase fits

**Track 3, Programmable Stock Markets.** Creator-run custom portfolios with transparent,
enforceable fees are squarely "custom portfolios, indexes".

**Also Track 1, Meme and Community Economies.** Every basket is a token, so influencers and
communities can launch creator coins backed by real stocks rather than by nothing. The rules
allow one submission per track, so Basecase can be entered in both; check the submission form.

The pitch in three lines:

- Anyone can launch a coin backed by a basket of tokenized stocks and cash; anyone can buy it in
  one transaction.
- Every holding, trade and fee is on-chain, and so is the creator's own stake; the creator can
  rebalance but can never withdraw investors' assets.
- Fees are set by the creator, shown up front and capped by the contract: a holding fee of up to
  2% a year (rises need 7 days' notice) and/or a share of realised profit of up to 20%.

## What the rules require

| Requirement | Status |
|---|---|
| Built on, or meaningfully integrated with, Base | Wired to ten Base tokenized stocks, their Chainlink feeds and their Aerodrome pools; the full flow passes in simulation against live Base. **Not yet deployed** |
| Fits a track | Track 3, and Track 1 for creator coins |
| Original work; pre-existing code disclosed | Written from scratch during the build window. Uses OpenZeppelin Contracts and forge-std (open source) |
| Public X post with a **video demo**, tagging @buildonbase | To do |
| Official submission form with the post link and track | To do |
| Team of up to 5, all 18+, none from OFAC-sanctioned regions, one named representative | To confirm |
| One submission per track | To confirm |
| Mainnet deployment | **Not required.** The rules say testnet is allowed and not judged less favourably |
| Open source | Not required |

Eligibility notes from the campaign page: teams building a new tokenized-stock product qualify
(launching a token is optional). Teams that launched a token before 5 August are not eligible by
default.

## Suggested demo video (about two minutes)

The local demo is built to be filmed. Run `./scripts/dev.sh` and:

1. **Explore.** Two creator coins from fictional influencers (Lily King's $LILY and RealBull's
   $BULL) and three themed baskets, each showing composition, return, fees and the creator's own
   money in it. "Consumer Core + Cash" keeps 20% in USDC and charges 1% a year with no profit
   share; "High Beta Frontier" charges only a profit share.
2. **Open "AI Compute Leaders".** Show the per-share recipe, the fees (0.5% a year plus 10% of
   profit) and the creator's own $1,000 stake.
3. **Invest 1,000 USDC as Bob.** Point out the refund of unspent USDC and the cost basis.
4. **Demo controls: all prices +10%.** The position shows a profit and the creator's share if
   Bob exits.
5. **Redeem half.** Pause on the breakdown: value, cost, profit, creator's 10% of profit.
6. **Switch to Creator.** Claim the fee. Announce a holding-fee rise and show the 7-day notice
   investors now see. Rebalance from 40/30/30 to 20/30/50 and show the trades in the activity
   log.
7. **Prices −20%, redeem as Bob.** No profit, so no fee. This is the key moment.
8. **Create a basket** in under thirty seconds.

Say clearly in the video that the demo uses simulated stocks and prices on a local chain.

## Before submitting

- [x] Decide: testnet deployment with mocks, or mainnet with real stocks. Decided on 16 November
      2026: Base Sepolia with mocks
- [ ] Deploy to Base Sepolia and host the app (see [DEPLOYMENT.md](DEPLOYMENT.md#testnet-base-sepolia-mock-stocks))
- [ ] Apply through the campaign's application form if not already done
- [x] Find which pools hold stock liquidity (Aerodrome Slipstream; see [BASE-INTEGRATION.md](BASE-INTEGRATION.md))
- [ ] Re-run `npm run simulate:base` and the fork suite close to the deadline
- [ ] Join the relevant partner Telegram groups
- [ ] Consider a [Builder Code](https://docs.base.org/build-on-base/assign-user-attributes) for attribution
- [ ] Record the demo, post on X tagging @buildonbase, submit the form
- [ ] State what was built during the campaign window and what is simulated

## Ideas that would strengthen the entry

Roughly in order of value for effort:

1. **Real stocks on mainnet**, even one small basket. The integration already passes in
   simulation; a live basket would prove it.
2. **Creator track record.** Rank creators by realised investor profit, straight from events.
3. **Share links and embeds** so a creator can promote a basket on X or Farcaster.
4. **Rebalance notice period** (announce, then execute) to remove the main trust gap.
5. **Index baskets** that rebalance by rule (equal weight, momentum) with no creator discretion.
6. **Baskets as collateral.** Basket shares are ERC-20s fully backed by listed stocks.
