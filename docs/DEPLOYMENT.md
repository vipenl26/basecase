# Running, testing and deploying

## Prerequisites

| Tool | Version used | Install |
|---|---|---|
| Foundry (`forge`, `anvil`, `cast`) | 1.9.0 | <https://getfoundry.sh> |
| Node.js | 22 (20 or newer works) | <https://nodejs.org> or `nvm` |

Solidity 0.8.28 is downloaded by Foundry automatically. OpenZeppelin Contracts v5.4.0 and
forge-std are already in [contracts/lib/](../contracts/lib/).

## Run the local demo

```bash
./scripts/dev.sh
```

What it does:

1. Starts a local chain (Anvil) on **port 8546** if one is not already running there.
2. Deploys the protocol with mocks if it is not already deployed
   ([DeployLocal.s.sol](../contracts/script/DeployLocal.s.sol)): mock USDC, ten mock stocks at
   realistic prices, settable price feeds, a mock DEX charging 0.30% per swap, the registry, the
   factory, three sample baskets, two sample creator coins (Lily King's $LILY and RealBull's
   $BULL, fictional influencers who each hold a stake), and one sample investment by Alice. The
   same setup is shared
   with the testnet deployment through
   [MockDeployment.sol](../contracts/script/MockDeployment.sol).
3. Installs web dependencies on first run, copies ABIs and addresses into the web app, and
   serves it at <http://localhost:5180>.

Stop it with Ctrl+C. Chain state is lost when Anvil stops; the next run redeploys from scratch.

Port 8546 is used instead of Anvil's default 8545 so the demo does not collide with another local
chain. Override with `ANVIL_PORT=9000 ./scripts/dev.sh`.

### The same thing by hand

```bash
anvil --port 8546 --chain-id 31337
```

```bash
cd contracts && forge script script/DeployLocal.s.sol --rpc-url local --broadcast
```

```bash
cd web && npm install && npm run dev
```

### Demo accounts

The local deployment uses Anvil's standard development accounts. Their private keys are public
knowledge; they exist only for local testing.

| Role in the demo | Address | Starts with |
|---|---|---|
| Protocol owner, treasury | `0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266` | 100,000 mock USDC |
| Creator of the sample baskets | `0x70997970C51812dc3A010C7d01b50e0d17dc79C8` | 100,000 mock USDC |
| Lily King, creator of $LILY | `0x15d34AAf54267DB7D7c367839AAf71A00a2C6A65` | 100,000 mock USDC |
| RealBull, creator of $BULL | `0x9965507D1a55bcC2695C58ba16FB37d819B0A4dc` | 100,000 mock USDC |
| Alice (already holds 25 AICOMP shares) | `0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC` | about 97,500 mock USDC |
| Bob | `0x90F79bf6EB2c4f870365E785982E1f101E93b906` | 100,000 mock USDC |

Switch between them from the wallet menu at the top right. To use MetaMask against the local
chain instead, add a network with RPC `http://127.0.0.1:8546` and chain ID 31337.

### Local settings that differ from mainnet

| Setting | Local | Mainnet config |
|---|---|---|
| Rebalance cooldown | 60 seconds | 24 hours |
| Oracle max staleness | 30 days (mock feeds only move when poked) | 26 hours |
| DEX | `MockDex`, unlimited liquidity, 0.30% fee | Real pools |

## Tests

```bash
cd contracts && forge test
```

Expected: 27 passed, 2 skipped (the two fork suites, which skip themselves unless pointed at
Base). The 27 are in [BasketVault.t.sol](../contracts/test/BasketVault.t.sol):

| Area | What is checked |
|---|---|
| Creation | Weights convert to the right quantities; bad inputs are rejected |
| Deposit | Exact backing bought, unused USDC refunded, limits enforced, a thieving adapter is caught |
| Redemption and fee | Fee on profit only; nothing on a loss; pro-rata and averaged cost basis; zero-fee baskets; DEX costs reduce profit first |
| Holding fee | Annual rate taken pro rata; new investors do not pay for the past; nothing while empty; hourly accrual; cuts at once, rises after 7 days; creator-only and capped; profit measured after the holding fee; solvency under random fees and holding periods (fuzz) |
| Transfers | Cost basis moves with shares |
| In-kind redemption | Works with a broken swap venue; fee withheld in kind; fees claimable |
| Fee claims | Right amounts to creator and treasury; backing untouched |
| Rebalancing | Creator only; cooldown; stale prices rejected; oracle bound enforced; unsupported tokens rejected; accrued fees cannot be traded |
| Cash sleeve | A basket holding USDC as a constituent |
| Fuzz | Every share stays fully backed and the fee never exceeds its bound, across random deposits, prices and redemptions |

### Fork tests against Base mainnet

Two more suites run against a copy of live Base:

```bash
cd contracts && forge test --fork-url https://mainnet.base.org --match-contract ForkTest
```

They need an RPC URL. The public `https://mainnet.base.org` works but is slow (several
minutes) and rate-limited; a dedicated RPC is much faster.

**The whole protocol against the real stocks**
([StockPools.fork.t.sol](../contracts/test/StockPools.fork.t.sol), 5 tests). It deploys the
registry, adapter and factory, creates a basket of all ten configured stocks, and checks:

- the config's pools and tick spacings match the chain;
- a deposit buys exactly the backing and refunds the rest;
- a cash redemption round trip costs under 1%;
- an in-kind redemption delivers the stocks to a plain wallet;
- a stock-to-stock rebalance routes through USDC. If live pool prices sit more than 1% from
  the last oracle answer, the vault refuses the trade and the test accepts that one outcome;
  run with `-vv` to see which happened.

This suite **must** be started with `--fork-url`. Tokenized stocks are built into the chain,
and Foundry only knows Base's built-in contracts when the run itself is forked from Base.
Without the flag it skips itself.

**The adapter on ordinary tokens**
([SlipstreamAdapter.fork.t.sol](../contracts/test/SlipstreamAdapter.fork.t.sol), 6 tests). It
trades WETH, cbBTC and USDC through the same router the stock pools use: exact-in, exact-out
with refund, a route hint, the two-hop route through USDC in both directions, and the
`NoRoute` revert. It also runs without `--fork-url` if `BASE_RPC_URL` is set.

Both suites passed on 15 November 2026. Prices and liquidity are live, so the stock suite
checks mechanics, not specific prices.

### Dry run on a real Base node

```bash
cd web && npm run simulate:base
```

[simulate-base.mjs](../web/scripts/simulate-base.mjs) asks a Base node to execute the whole
mainnet path on top of the latest block and report the result (`eth_simulateV1`). Nothing is
broadcast, no key is needed and nothing is spent: the account is made up and its ETH and USDC
exist only inside the simulation. It deploys the three contracts, creates an equal-weight
basket of every stock in the config, deposits, redeems for USDC, redeems in kind and attempts a
rebalance, then prints what each step cost and returned. It exits non-zero if a required step
fails.

| Option | Meaning |
|---|---|
| `BASE_RPC_URL` | RPC to use. It must support `eth_simulateV1`. Default `https://mainnet.base.org` |
| `SHARES` | Basket shares to buy, each worth about 100 USDC. Default 10. Raise it to see price impact |
| `MAX_STALENESS` | Oracle staleness limit in seconds for this run, instead of the config's |

Outside US market hours the rebalance step reports `StalePrice`. That is the vault working as
designed, and the script treats it as a note, not a failure. To exercise the rebalance route
anyway, run with `MAX_STALENESS=604800`.

Run this before any deployment and whenever the config changes. It is the quickest way to
learn that a pool has moved, a token has been paused or a transfer policy has changed.

### How the web app was verified

A scripted headless-browser run against the local demo performed: invest 1,000 USDC, raise all
prices 10%, redeem half (fee shown and charged), switch to the creator, claim fees, rebalance to
new weights, create a new basket, and open the portfolio. Every transaction confirmed and the
browser console showed no errors. That script is not part of the repository.

## Deploying to Base mainnet

The mainnet path has been rehearsed in simulation but **never broadcast**. No contract is
deployed and no real money has moved.

### What is ready

- [contracts/config/base-mainnet.json](../contracts/config/base-mainnet.json): USDC, the
  Aerodrome Slipstream router and factory, and ten stock tokens, each with its Chainlink feed
  and its USDC pool (address and tick spacing). Every address was read back from Base mainnet
  and matched (see [BASE-INTEGRATION.md](BASE-INTEGRATION.md)).
- [DeployBase.s.sol](../contracts/script/DeployBase.s.sol): deploys `OracleRegistry` and
  registers the ten feeds, deploys `SlipstreamAdapter` and sets the ten routes, deploys
  `BasketFactory`, and hands ownership of all three to `OWNER`. When run with `--broadcast` it
  writes `contracts/deployments/8453.json`; a rehearsal without `--broadcast` writes nothing.
- The fork suite and the dry run above, which exercise exactly this configuration.

### What is still open

1. **No audit.** See [SECURITY.md](SECURITY.md).
2. **No run with real funds.** Simulations agree with each other, but the first real
   transactions should be small.
3. **Liquidity moves.** The pools in the config were the deep ones on 15 November 2026. Check
   again on the day: run the dry run, and compare with a pool explorer such as DexScreener.
4. **The router address is unconfirmed by its publisher.** It was identified from on-chain
   behaviour. Check it against Aerodrome's own published addresses.
5. **Legal position** of offering this to the public. See [SECURITY.md](SECURITY.md).

### Steps

1. Re-run the fork suite and the dry run. Both must pass.
2. Choose `OWNER` (a multisig) and `TREASURY`.
3. Rehearse the deployment (no `--broadcast`), then deploy:

   ```bash
   cd contracts && PRIVATE_KEY=0x... OWNER=0x... TREASURY=0x... BASE_RPC_URL=https://mainnet.base.org forge script script/DeployBase.s.sol --rpc-url base --broadcast
   ```

4. From `OWNER`: call `acceptOwnership()` on the `OracleRegistry` and on the
   `SlipstreamAdapter`. Until then the deployer still owns both.
5. Create a test basket and, with small amounts, run: deposit, redeem, redeem in kind, rebalance
   during US market hours, claim fees. Confirm a rebalance correctly reverts at the weekend.
6. Point the web app at it: in `web/.env.local` set `VITE_CHAIN_ID=8453` and optionally
   `VITE_RPC_URL`, then `npm run build` and host `web/dist` as a static site.

The deployer key only pays gas; once `OWNER` has accepted, it owns nothing. Never commit a
private key. Pass it through the environment or use `--account` with a Foundry keystore.

### Testnet (Base Sepolia, mock stocks)

The hackathon rules allow testnet submissions. Coinbase tokenized stocks do not exist on Base
Sepolia, so [DeployTestnet.s.sol](../contracts/script/DeployTestnet.s.sol) deploys the same mocks
as the local demo: mock USDC, ten mock stocks, price feeds anyone can set, the mock DEX, the
registry, the factory, the three sample baskets and the two creator coins. One key plays every
role (deployer, protocol owner, treasury, creator of the sample baskets and coins, first
investor). The script refuses to run on
Base mainnet.

Cost: about 36 million gas, roughly 0.0002 ETH at Base Sepolia's usual gas price. Use a fresh key
that holds nothing else, funded from a Base Sepolia faucet
(listed at <https://docs.base.org/base-chain/tools/network-faucets>).

```bash
cd contracts
export PRIVATE_KEY=0x...    # the fresh, faucet-funded key; never commit it
export BASE_SEPOLIA_RPC_URL=https://sepolia.base.org
forge script script/DeployTestnet.s.sol --rpc-url base_sepolia              # rehearsal
forge script script/DeployTestnet.s.sol --rpc-url base_sepolia --broadcast  # deploy
```

The broadcast writes `contracts/deployments/84532.json`. Commit that file: the hosted app is built
from it.

**Hosting on GitHub Pages.** [.github/workflows/pages.yml](../.github/workflows/pages.yml) builds
the app for Base Sepolia on every push to `main` and publishes it at
`https://<owner>.github.io/<repo>/`. Turn it on once under Settings → Pages → Source: GitHub
Actions. Set the Builder Code as a repository variable so every transaction is attributed:

```bash
gh variable set VITE_BUILDER_CODE --body bc_xxxxxxxx
```

**Hosting anywhere else.** Build it yourself:

```bash
cd web && VITE_CHAIN_ID=84532 VITE_BUILDER_CODE=bc_xxxxxxxx npm run build
```

and host `web/dist` as a static site that serves `index.html` for unknown paths (the app uses
client-side routes). Set `BASE_PATH=/sub/path/` when building if it is not served from the domain
root. Visitors connect a browser wallet, which the app switches to
Base Sepolia. They need a little Base Sepolia ETH for gas; mock USDC comes from **Get 10,000
USDC** in the demo controls, which are shown on testnet as on the local demo.

Things that behave differently from the local demo:

- **Shared prices.** Anyone can move the mock prices, and everyone sees the result.
- **Activity history.** The public RPC lets one `eth_getLogs` call cover only 200 blocks (about
  6.7 minutes), so the app reads the last 100 windows (about 11 hours) when a basket page opens
  and then follows new blocks. Older history shows on the block explorer. With a provider RPC that
  allows wider ranges, set `VITE_RPC_URL` and `VITE_LOG_RANGE` (blocks per call, `0` for no
  limit) to load more.
- **Staleness.** The registry accepts mock prices up to a year old, so the demo keeps working
  without anyone updating the feeds.

State clearly in any submission that the stocks and prices are simulated.

## Adding a stock

A stock can be added once it has a Chainlink feed and a USDC pool in the Slipstream factory
named in the config:

1. Find the pool: `getPool(usdc, token, tickSpacing)` on the factory for each tick spacing the
   factory allows (`tickSpacings()`), and pick the one holding the most USDC.
2. `OracleRegistry.setFeed(token, feed)` from the owner.
3. `SlipstreamAdapter.setTickSpacing(token, usdc, tickSpacing)` from the owner.
4. Add it to `contracts/config/base-mainnet.json` (token, feed, pool, tick spacing) so future
   deployments, the fork suite and the dry run include it.

It then appears in the app's token pickers automatically, because the app reads the supported
list from the registry.
