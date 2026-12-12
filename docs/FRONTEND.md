# The web app

A single-page app in [web/](../web/): React 18, TypeScript, [viem](https://viem.sh) for all chain
access, TanStack Query for caching, React Router for pages, and one plain CSS file. There is no
backend. Everything shown is read from the contracts or their event logs.

## Layout

```
web/
  index.html
  scripts/sync-contracts.mjs   copies ABIs and addresses from ../contracts
  scripts/simulate-base.mjs    dry-runs the mainnet flow on a Base node (see DEPLOYMENT.md)
  src/
    main.tsx                   providers: query cache, wallet, transactions, router
    App.tsx                    page shell and routes
    config.ts                  chain, RPC URL, deployed addresses
    styles.css                 all styling, light and dark
    abi/index.ts               GENERATED contract ABIs
    deployments/*.json         GENERATED addresses per chain
    lib/
      client.ts                read-only chain connection
      data.ts                  every on-chain read, as functions and hooks
      wallet.tsx               wallet connection (demo accounts or browser wallet)
      tx.tsx                   sending transactions, toasts, error messages
      rebalance.ts             turns target weights into a list of trades
      format.ts                number, date and address formatting
    components/
      Header.tsx               navigation and wallet menu
      InvestPanel.tsx          invest and redeem
      ManagePanel.tsx          creator: claim fees, set the holding fee, rebalance
      ActivityFeed.tsx         a basket's event history
      DevPanel.tsx             demo-only price controls
      ui.tsx                   small shared pieces (cards, stats, weight bar, token icon)
    pages/
      Explore.tsx              /            all baskets
      BasketPage.tsx           /basket/:address
      Create.tsx               /create
      Portfolio.tsx            /portfolio
```

## Pages

| Page | Shows | Actions |
|---|---|---|
| Explore | Every basket: return since launch, composition, share price, amount invested, fees, the creator's own money in it | Open a basket |
| Basket | The per-share recipe, live prices, fixed terms, fees paid to date, full activity log, your position | Invest, redeem (cash or in kind); if you are the creator: claim fees, rebalance |
| Create | Form for name, symbol, thesis, tokens, weights, holding fee and profit share, with a live per-share preview | Launch a basket |
| Portfolio | Your holdings with cost, value, profit and the creator's share if you exit; baskets you created and what they have earned | Jump to a basket |

## How data flows

**Reads.** [lib/data.ts](../web/src/lib/data.ts) contains every read as a plain async function
(`fetchBasket`, `fetchPosition`, `fetchActivity`...) plus a hook wrapping it in TanStack Query
(`useBasket`, `usePosition`...). Queries refresh every 8 seconds. The connection uses JSON-RPC
batching, so the dozens of small reads a page makes travel in a few HTTP requests and no
Multicall contract is needed.

**Writes.** Every transaction goes through `send` in [lib/tx.tsx](../web/src/lib/tx.tsx):

1. simulate the call, so a failure is caught before signing and reported with its real reason;
2. submit with the connected wallet;
3. wait for the receipt;
4. invalidate all queries so every number on screen updates.

Contract errors are translated to plain language in the `FRIENDLY` table in the same file. Add an
entry there when adding a new revert a user can hit.

**Numbers.** On-chain amounts stay as `bigint` in raw units all the way to the edge of the UI.
Only [lib/format.ts](../web/src/lib/format.ts) converts them to strings. Previews that mirror
contract arithmetic (the redeem breakdown in `InvestPanel`) use the same integer maths as the
contract so the preview and the result agree.

## Wallets

[lib/wallet.tsx](../web/src/lib/wallet.tsx) supports two modes and uses no wallet library:

- **Browser wallet.** Any injected wallet (`window.ethereum`), such as MetaMask or Coinbase
  Wallet. The app requests accounts, switches to the configured chain, and offers to add it if
  the wallet does not know it.
- **Demo accounts.** Only when the deployment file has `"local": true`. The app signs with
  Anvil's published test keys inside the page, so the demo works with no wallet installed and
  you can switch between Creator, Alice, Bob and the protocol owner instantly.

The last choice is remembered in `localStorage`; the app works without storage.

## The invest and redeem previews

**Invest.** The user enters a USDC budget. The app chooses the number of shares so the purchase
still fits if prices move by the slippage tolerance:

```
shares = budget / (sharePrice x (1 + slippage))
```

It passes the budget as `maxBaseIn`. The vault refunds what it does not spend. If the vault's
USDC allowance is too low, the app sends an approval for exactly the budget first, so investing
can be two transactions.

**Redeem.** The app shows value, the cost basis of the shares being redeemed, profit, the
creator's share, and the estimated net, then passes `net x (1 - slippage)` as `minBaseOut`. The
estimate uses oracle prices; the real result depends on DEX execution and is usually slightly
lower.

## The rebalance planner

[lib/rebalance.ts](../web/src/lib/rebalance.ts) is a pure function: basket + prices + target
weights in, list of trades out.

1. Value every holding at oracle prices and compute each token's target value.
2. Sell everything overweight into USDC. A token with a 0% target is sold in full.
3. Buy everything underweight with USDC, scaled down if the sells will not raise enough after
   slippage. If the target has no USDC sleeve, the last buy sweeps all remaining USDC.
4. Differences under 0.05% of the basket are ignored.

The creator sees the trade list before signing. The contract independently bounds every trade
against the oracle, so a planner bug can cause a revert but cannot hurt investors.

## Configuration

Optional, in `web/.env.local` (see [web/.env.example](../web/.env.example)):

| Variable | Default | Meaning |
|---|---|---|
| `VITE_CHAIN_ID` | `31337` | Which `src/deployments/<id>.json` to use |
| `VITE_RPC_URL` | `http://127.0.0.1:8546` locally, the chain's public RPC otherwise | JSON-RPC endpoint |
| `VITE_LOG_RANGE` | `0` (no limit) locally, `200` otherwise | Most blocks one `eth_getLogs` call may span; the activity feed reads in windows of this size |
| `VITE_BUILDER_CODE` | none | [Base Builder Code](https://docs.base.org/apps/builder-codes/app-developers); when set, every transaction the app sends ends with it as an ERC-8021 attribution suffix |
| `BASE_PATH` | `/` | Public path the app is served from (the GitHub Pages workflow sets `/<repo>/`) |

`npm run dev` and `npm run build` first run `npm run sync`, which regenerates `src/abi/index.ts`
from `contracts/out` and copies `contracts/deployments/*.json`. Run `forge build` (or any deploy
script) before the first sync.

## Commands

```bash
cd web && npm run dev
```

```bash
cd web && npm run build
```

```bash
cd web && npm run typecheck
```

`npm run build` type-checks and writes a static site to `web/dist`, hostable anywhere.

## Things to know before extending it

- **Token icons** come from Coinbase's public endpoint by symbol
  (`api.coinbase.com/v1/tokenized-stocks/images/{symbol}`), with a coloured-initial fallback.
  The mock stocks reuse the real tickers, which is why they show real logos.
- **The activity feed** reads all of a vault's logs from the deployment block. That is fine
  locally and for a new deployment; a busy mainnet deployment will need an indexer or paging.
- **Times** are shown in both UTC and IST by `dateTime` in `format.ts`.
- **The bundle** is about 500 kB because of viem. Code-splitting has not been done.
- **No US geo-blocking** is implemented. It is needed before a public launch.
