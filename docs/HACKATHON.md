# Stocks Maxxing Season: notes for a submission

Basecase was started in response to Base's
[Stocks Maxxing Season](https://www.base.org/stocksmaxxing). This page collects what the
campaign asks for and where Basecase stands. It is a summary of the campaign page and
[official rules](https://www.base.org/stocksmaxxing/rules) as read on 14 November 2026 (dates
rechecked on 10 December 2026); check both again before submitting, because rewards, dates and
criteria can change.

The announcement post on X (the first link in the original brief) could not be read
automatically, so nothing here is taken from it.

## The campaign

- **5 November to 12 December 2026** (extended from 5 December), "$100,000+ in rewards".
- Timeline: applications opened 5 Nov; partner brainstorm 6 to 13 Nov; build and launch 13 Nov to
  12 Dec. The submission form and Base's announcement post say **11:59 PM EST on 12 December
  2026** (10:29 AM IST on 13 December); the rules page says 11:59 PM UTC (5:29 AM IST on 13
  December). Aim for the earlier one.
- How to submit, per the campaign FAQ: share a video demo (the FAQ suggests Loom) in a public X
  post tagging @buildonbase, then complete the submission form.
- Three tracks, judged separately:
  1. Meme and Community Economies
  2. Agentic Stock Finance
  3. **Programmable Stock Markets**: "custom portfolios, indexes, structured products,
     financing tools, prediction markets, and market infrastructure"
- Partners: o1 Exchange, Bankr, Stonks Exchange, BaseStonk, Feel.cash, Hydropump by Hydrex.

## Where Basecase fits

**Track 3, Programmable Stock Markets.** Creator-run custom portfolios with transparent,
enforceable fees are squarely "custom portfolios, indexes".

**Possibly also Track 1, Meme and Community Economies.** Every basket is a token, so
influencers and communities can launch creator coins backed by real stocks rather than by
nothing. The rules (section 5) let one project enter more than one track only if the campaign
page allows it, and a project can win only one track prize unless that page says otherwise.
Check the submission form; if it allows only one track, enter Track 3.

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
| Built on, or meaningfully integrated with, Base | Wired to ten Base tokenized stocks, their Chainlink feeds and their Aerodrome pools; the full flow passes in simulation against live Base. **Deployed on Base Sepolia with mock stocks** (addresses in the [README](../README.md#base-sepolia-deployment)); app at <https://vipenl26.github.io/basecase/> |
| Fits a track | Track 3; Track 1 as well only if the campaign page allows one project in several tracks |
| Original work; the form must say what was built during the Quest Period | All of it: the first commit is 15 November 2026, inside the 5 November to 12 December window. Uses OpenZeppelin Contracts and forge-std (open source) |
| Public X post with a **video demo explaining how it works** (Loom is the example given), tagging @buildonbase | To do |
| Submission form with the X post link, the track(s) and anything else it asks | To do. It is not complete until Base receives it |
| Team of up to 5, all 18+, none from OFAC-sanctioned regions, one named representative | To confirm |
| Same identity throughout; no automated or multiple accounts | Use one X account and one wallet for everything |
| Not enabling trading for US users (campaign FAQ) | Tokenized stocks on Base are offered only outside the US. The app says it is not available to people in the US or US persons, in the footer of every page and next to the Invest and Launch buttons. There is no geoblocking |
| No implied endorsement by Base, partners, the stock issuers or the companies whose stocks are used; no claim of shareholder rights such as voting | Met: the app and docs make no such claims. Base and partner names may be used only to say Basecase took part |
| No infringement of anyone's publicity rights | The creator coins Lily King and RealBull are fictional. Keep real people's names and handles out of the video and the X post |
| Mainnet deployment | **Not required.** The rules say testnet is allowed and not judged less favourably |
| Open source | Not required |
| Keep it running after submitting | Not required |

Eligibility notes from the campaign page: teams building a new tokenized-stock product qualify
(launching a token is optional). Teams that launched a token before 5 August are not eligible by
default. Projects that enable trading for US users are not eligible.

What entering gives Base: you keep ownership, but Base, its affiliates and the track's partner get
a licence to use the public materials (the X post, video, project name, logo and description) to
promote the campaign, for its length plus two years. Winners also agree to the use of their name,
X handle and likeness in promotion. Winners must answer within 7 days and pass identity, age,
residence and sanctions checks, with a tax form (W-8BEN outside the US) and a Base wallet address;
prizes are paid in USDC on Base, normally within 30 days.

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

Say clearly in the video that the demo uses simulated stocks and prices (on a local chain, or on
Base Sepolia), and that the creator coins' personas are fictional.

## Before submitting

- [x] Decide: testnet deployment with mocks, or mainnet with real stocks. Decided on 16 November
      2026: Base Sepolia with mocks
- [x] Deploy to Base Sepolia (12 December 2026) and host the app on GitHub Pages (see [DEPLOYMENT.md](DEPLOYMENT.md#testnet-base-sepolia-mock-stocks))
- [ ] Apply through the campaign's application form if not already done
- [x] Find which pools hold stock liquidity (Aerodrome Slipstream; see [BASE-INTEGRATION.md](BASE-INTEGRATION.md))
- [ ] Re-run `npm run simulate:base` and the fork suite close to the deadline
- [ ] Join the relevant partner Telegram groups
- [x] Register a [Builder Code](https://docs.base.org/apps/builder-codes/app-developers) (`bc_cy5co385`) and append it to every transaction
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
