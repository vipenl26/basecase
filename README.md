# Basecase

Stock baskets on Base. A creator assembles a basket of tokenized stocks, anyone can buy the whole
basket in one transaction, and every holding, trade and fee is visible on-chain. It works like an
ETF run by a fund manager, except everything is in the open: what the basket holds, how much
cash it keeps in USDC, what the creator charges, and how much of their own money the creator has
put in.

**Creator coins.** Every basket is its own ERC-20 token, so a creator or influencer can launch a
coin under their own name that is backed by stocks instead of by nothing. Buying the coin mints
new tokens and buys the stocks behind them; selling burns tokens and pays out the backing. The
local demo includes two creator coins from fictional influencers: **Lily King ($LILY)**, a
momentum coin with a cash buffer, and **RealBull ($BULL)**, a megacap conviction coin. Each
creator holds a stake in their own coin, shown on its page.

Think of it as [smallcase](https://www.smallcase.com) rebuilt on top of the Coinbase tokenized
stocks that launched on Base, and aimed at the "Programmable Stock Markets" track of
[Stocks Maxxing Season](https://www.base.org/stocksmaxxing) (custom portfolios and indexes).

> **Status: working prototype, unaudited, live on Base Sepolia with mock stocks.** Try it at
> **<https://vipenl26.github.io/basecase/>** with a browser wallet on Base Sepolia. The stocks,
> prices and USDC there are mocks (get test USDC from the app's demo controls), and the two
> creator coins' personas are fictional. The same contracts have also been run against the real
> tokenized stocks and their Aerodrome pools on Base mainnet, but only in simulation (a fork test
> suite and a dry run on a Base node). Nothing is on mainnet and no real money has moved. Read
> [docs/SECURITY.md](docs/SECURITY.md) and the open items in
> [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md) before putting real money anywhere near it.

### Base Sepolia deployment

| Contract | Address |
|---|---|
| BasketFactory | [0x448a1C48583E5c1c9dC3e8Ff91FB6Cfa7c82bd51](https://sepolia.basescan.org/address/0x448a1C48583E5c1c9dC3e8Ff91FB6Cfa7c82bd51) |
| OracleRegistry | [0xf42eCE72d7c723E7b5FF043fc481adBC2a92A026](https://sepolia.basescan.org/address/0xf42eCE72d7c723E7b5FF043fc481adBC2a92A026) |
| Swap adapter (MockDex) | [0xC18da04Da67De32E739aa3047F98D96bF9919228](https://sepolia.basescan.org/address/0xC18da04Da67De32E739aa3047F98D96bF9919228) |
| Mock USDC | [0x61FCc492722A1bB46fde93477E5718841a6B4625](https://sepolia.basescan.org/address/0x61FCc492722A1bB46fde93477E5718841a6B4625) |
| Lily King ($LILY) | [0x2a62d0414fb881A7F263c89B72e9F49Ae6c1bBfa](https://sepolia.basescan.org/address/0x2a62d0414fb881A7F263c89B72e9F49Ae6c1bBfa) |
| RealBull ($BULL) | [0x8666ee502a04eA6FaE486dE765451fcFd77C7AAe](https://sepolia.basescan.org/address/0x8666ee502a04eA6FaE486dE765451fcFd77C7AAe) |
| AI Compute Leaders ($AICOMP) | [0xaA221337BD688D221c38AF86fe27eae097ed2542](https://sepolia.basescan.org/address/0xaA221337BD688D221c38AF86fe27eae097ed2542) |
| High Beta Frontier ($FRONTIER) | [0x3Af84b74f6Cfd2A0389fE24e1071364458a7D10B](https://sepolia.basescan.org/address/0x3Af84b74f6Cfd2A0389fE24e1071364458a7D10B) |
| Consumer Core + Cash ($CORECASH) | [0xA7599F1D520308E7Cb7a516b7e6E2Ee3bFB290c5](https://sepolia.basescan.org/address/0xA7599F1D520308E7Cb7a516b7e6E2Ee3bFB290c5) |

The mock stock tokens and price feeds are listed in
[contracts/deployments/84532.json](contracts/deployments/84532.json). Every transaction the hosted
app sends carries the Base Builder Code `bc_cy5co385` (ERC-8021).

## How it works, in one minute

1. **A creator launches a basket.** They pick tokens and weights (say 40% NVDA, 30% MSFT, 30%
   GOOGL, or keep part of it as USDC cash) and their fees: a yearly holding fee (0 to 2%) and/or a
   share of investors' profit (0 to 20%). The basket starts at $100 per share, and the weights are
   frozen into a per-share recipe: exactly how much of each token backs one share.
2. **An investor buys shares with USDC.** The basket's vault buys exactly the recipe for those
   shares on a DEX and refunds any USDC it did not need. The investor receives basket shares,
   which are ordinary ERC-20 tokens.
3. **While investors hold, the holding fee accrues.** A small slice of the basket's holdings, pro
   rata over time, goes to the creator. The creator can change the rate whenever they like, up to
   2% a year: cuts apply at once, rises only after 7 days' notice shown on the basket page.
4. **When an investor sells,** the shares are burned, the vault sells the backing, and if the
   basket charges a profit share and they made a profit, the creator's share comes out of the
   profit only:

   ```
   profit = what you got back - what you paid      (zero if you lost money)
   fee    = profit x creator's profit share
   ```

   No entry fee and no exit fee. Redeem at a loss and the creator earns no profit share.
5. **The creator can rebalance,** but only by trading inside the vault, only into supported
   tokens, and only at prices within 1% of the Chainlink oracle. They can never withdraw
   investors' assets.

The full reasoning is in [docs/FEE-MODEL.md](docs/FEE-MODEL.md) and
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Try it (about two minutes)

You need [Foundry](https://getfoundry.sh) and Node.js 20 or newer.

```bash
./scripts/dev.sh
```

This starts a local chain on port 8546, deploys the protocol with ten mock stocks, three sample
baskets and two creator coins, and serves the app at <http://localhost:5180>. No wallet needed:
the app has built-in demo accounts (Creator, Alice, Bob, and the two coin creators Lily King and
RealBull) in the top-right menu.

A good first tour:

1. Open **AI Compute Leaders** and invest 1,000 USDC as Bob.
2. Click **Demo controls** (bottom right) and push all prices up 10%.
3. Redeem half. The panel shows your profit and the creator's cut before you sign.
4. Switch to **Creator**, open the same basket, claim the fee, then rebalance to new weights.
5. Go to **Create** and launch your own basket.

## What it looks like

| | |
|---|---|
| ![Explore page listing baskets](docs/screenshots/explore.png) Explore: every basket, read from the chain | ![Basket page as the creator](docs/screenshots/basket-creator.png) A basket, seen by its creator after a rebalance |
| ![Redeem preview showing the fee](docs/screenshots/redeem.png) Redeeming: profit and the creator's share, before you sign | ![Create basket form](docs/screenshots/create.png) Creating a basket |

## Repository map

| Path | What is there |
|---|---|
| [contracts/](contracts/) | Solidity contracts, tests and deploy scripts (Foundry) |
| [contracts/src/BasketVault.sol](contracts/src/BasketVault.sol) | One basket: shares, deposits, redemptions, the fee, rebalancing |
| [contracts/src/BasketFactory.sol](contracts/src/BasketFactory.sol) | Creates baskets and lists them |
| [contracts/src/OracleRegistry.sol](contracts/src/OracleRegistry.sol) | Chainlink price feeds and the supported-token list |
| [contracts/src/adapters/SlipstreamAdapter.sol](contracts/src/adapters/SlipstreamAdapter.sol) | Trades through Aerodrome Slipstream on Base, where the stocks have their USDC pools |
| [contracts/config/base-mainnet.json](contracts/config/base-mainnet.json) | Verified Base addresses: stock tokens, price feeds and pools |
| [contracts/src/mocks/](contracts/src/mocks/) | Mock tokens, price feeds and DEX for the local demo |
| [web/](web/) | The web app (React, TypeScript, viem) |
| [web/scripts/simulate-base.mjs](web/scripts/simulate-base.mjs) | Dry-runs the whole flow against live Base without spending anything |
| [scripts/dev.sh](scripts/dev.sh) | One command to run everything locally |
| [docs/](docs/) | All documentation |

## Documentation

| Document | Read it for |
|---|---|
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | The design, the main flows, and why each choice was made |
| [docs/FEE-MODEL.md](docs/FEE-MODEL.md) | Exactly how the creator's reward is calculated, with worked examples |
| [docs/CONTRACTS.md](docs/CONTRACTS.md) | Reference for every contract function, event and error |
| [docs/BASE-INTEGRATION.md](docs/BASE-INTEGRATION.md) | How tokenized stocks on Base work and what was verified on-chain |
| [docs/SECURITY.md](docs/SECURITY.md) | Who you have to trust, known limitations, what is not done |
| [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md) | Running locally, running tests, deploying to Base |
| [docs/FRONTEND.md](docs/FRONTEND.md) | How the web app is put together |
| [docs/HACKATHON.md](docs/HACKATHON.md) | Stocks Maxxing Season: track fit, rules, submission checklist |

## Tests

```bash
cd contracts && forge test
```

35 unit and fuzz tests cover creation, deposits, redemptions, the profit share, the holding fee
(including fee changes and the 7-day notice on rises), cost-basis transfers, in-kind redemption,
rebalancing guard rails and solvency invariants.

Against the real thing, on a fork of Base mainnet:

```bash
cd contracts && forge test --fork-url https://mainnet.base.org --match-contract ForkTest
```

Five tests buy, redeem and rebalance a basket of all ten real tokenized stocks through their
Aerodrome pools. Six more test the swap adapter on ordinary tokens, and
`npm run simulate:base` (in `web/`) dry-runs the same flow on a live Base node. Details in
[docs/DEPLOYMENT.md](docs/DEPLOYMENT.md).

## Important

Tokenized stocks on Base are offered only in eligible jurisdictions outside the United States.
A creator coin should carry the creator's own name or a new one; naming a coin after someone else,
or implying their endorsement, is not allowed. Lily King and RealBull are fictional.
Running a product that pools investor money and pays a manager a performance fee is regulated
activity in most countries. This repository is software, not legal or investment advice. Get
proper advice before launching it to the public.
