# Tokenized stocks on Base: what Basecase builds on

This is a record of what was learned about Coinbase tokenized stocks on Base while building
Basecase, how each fact affects the design, and which facts were checked directly against the
chain. Sources: Base's documentation
([integration guide](https://docs.base.org/build-on-base/integrate-defi/list-tokenized-stocks),
[Tokenized Stocks API](https://docs.base.org/sdks/tokenized-stocks/overview),
[base.org/stocks](https://www.base.org/stocks)) and direct calls to Base mainnet.

Everything marked **verified** was confirmed by calling Base mainnet on 14 November 2026 at about
16:15 UTC / 21:45 IST. The section on where the stocks trade was redone on 15 November 2026 at
about 10:00 UTC / 15:30 IST. This area is moving quickly, so re-check before relying on any of it.

## The tokens

- Issued by Coinbase under a token standard called **B20**, an extension of ERC-20. Standard
  ERC-20 calls (`balanceOf`, `transfer`, `approve`, `decimals`...) work as usual.
- Tickers end in `c`: `NVDAc`, `TSLAc`, `AAPLc`. All have **8 decimals**. *Verified for ten tokens.*
- 358 tokens were listed by the API on the day checked.
- Addresses all begin `0xb2000000...`. **They are not ordinary contracts.** They are built into
  the chain itself (a "precompile"); asking for a token's code returns the single byte `0xef`.
  *Verified.*

  **Consequence:** a local copy of the chain can only run these tokens if it knows Base's
  built-in contracts. With Foundry 1.9.0 that works when the whole run is forked from Base
  (`forge test --fork-url <Base RPC>`), and does **not** work when a test switches to a Base
  fork part-way through with `vm.createSelectFork` (calls to a stock token then revert).
  *Verified both ways.* Basecase therefore has three layers of tests: mock tokens for the
  logic, a fork suite started with `--fork-url` for the real stocks, and a dry run executed by
  a real Base node. See [DEPLOYMENT.md](DEPLOYMENT.md).

- **Identify tokens by address, never by ticker.** Names and symbols can be changed by the
  issuer. Basecase stores addresses everywhere.

## The multiplier

One token does not always equal one share. Each token has a multiplier (ERC-8056): the number of
underlying shares it represents. Dividends are reinvested and raise the multiplier a little; a
stock split changes it a lot. Balances never change. On the day checked, `GOOGLc` was at
1.000377, `NVDAc` at 1.000538 and `TSLAc` at exactly 1.

**Consequence:** none for the contracts. The vault holds raw token balances, and the price feeds
(below) price the token rather than the underlying share. Dividends simply show up as a higher
token price. The UI could show "equivalent shares" using `balanceOfUI`, but does not need to.

## Prices

Chainlink feeds exist for a subset of the tokens. They use the standard `latestRoundData()`
interface and 8 decimals. *Verified.* They are **total-return**:

```
feed price = underlying share price x multiplier = price of one token
```

Feeds update on a 0.5% move during US market hours, or every 24 hours. **Outside market hours
they hold their last value and `updatedAt` stops advancing.** On the Saturday this was checked,
the TSLA feed's last update was from Friday's close.

**Consequences:**

- Money never moves at an oracle price in Basecase. Deposits and cash redemptions settle at real
  DEX prices, so a stale feed cannot be exploited, and investors can trade at weekends.
- Rebalances require fresh prices (`quoteFresh`), so creators can rebalance only while feeds are
  live. `maxStaleness` is configured to 26 hours on mainnet: just over one heartbeat, so a normal
  weekday is always fresh and a weekend never is.
- The share prices and returns the UI shows at weekends reflect Friday's close.

### Feeds and tokens (all ten pairs verified)

For each row, the token's `symbol()` and the feed's `description()` were read from the chain and
matched, and the feed's answer matched the `nav_price` reported by Coinbase's API.

| Stock | Token address | Chainlink feed |
|---|---|---|
| AAPL | `0xb200000000000000000000C2e324d24d7eEcd1fb` | `0x787f13dEa48Db0897CbCDD985de77809D837F988` |
| AMZN | `0xb200000000000000000000d9192b6B456483C2E8` | `0x06A8E4b3aBB3B7543d8396FB2B763d22820cB295` |
| GOOGL | `0xb2000000000000000000002D0BA3164cc74f58B7` | `0x5bF49E0ffA937CE2FfF033c739aD7C634c4D34F2` |
| META | `0xb2000000000000000000008bC8786B856E61707C` | `0x6526aE6797A76123638b863AeE4dD27Ba4E4b27D` |
| MSFT | `0xB200000000000000000000Ab99cFa739E253872B` | `0xeB10A6c9aa7E537aEd766C08c35Dae35B321b18c` |
| MSTR | `0xb2000000000000000000004884b426556b92883d` | `0xB3cE282CD188b35DA0E38D8Bc7d58e33173D202a` |
| NVDA | `0xb20000000000000000000078ee7ce2fE4908108C` | `0x04689a41629776563E6822F76f2e57D148d28513` |
| SNDK | `0xb200000000000000000000397293Cb8cda9a10c5` | `0x388b0dC46C0Fb05A74BeE0994fa5b02c6Fcca2eA` |
| SPCX | `0xb2000000000000000000007b9fcbd005511aCBd5` | `0x6A634B235903C4ad6376892180d6fF8612e3Fa68` |
| TSLA | `0xb2000000000000000000001e800a7f5189430cD0` | `0xFaf869185383a24F8cb00e27BdA6b63B9905DCb4` |

These are in [contracts/config/base-mainnet.json](../contracts/config/base-mainnet.json), which
the mainnet deploy script reads. A stock can be added to Basecase only if it has a feed.

Other addresses used: USDC `0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913` (*verified*: symbol USDC,
6 decimals).

## The public API

`https://api.coinbase.com/v1/tokenized-stocks` needs no key and is read-only.

| Endpoint | Returns |
|---|---|
| `GET /` | All tokens: address, symbol, name, decimals, ISIN, multiplier, and for some a `nav_price` |
| `GET /chains` | Protocol contract addresses |
| `GET /metadata/{ticker}` | One token's metadata |
| `GET /images/{symbol}` | Redirect to the token's icon |
| `GET /total-supply/{address}` | Supply |

Results are paged (`page_size` up to 500, then `next_page_token`). Basecase uses the API for one
thing only: the web app loads stock logos from `/images/{symbol}`. All financial data comes from
the chain.

## Where the stocks trade

**In Aerodrome Slipstream pools against USDC.** Every one of the ten stocks Basecase supports
has a deep USDC pool there, and Basecase is wired to them.

| What | Address |
|---|---|
| Pool factory | `0x9CB220581b91b0C83223012FE69688b92aD07a76` |
| Swap router | `0x9Ee35Bf1bd69a03c6F0393582030fCe8Bb93D418` |
| Position manager ("Slipstream V3 Deposit") | `0x4857DB576eE0e45F10525eC59527BfD10beeC60b` |

The pools, as read from the chain on 15 November 2026 (a Sunday, so US markets were closed):

| Stock | USDC pool | Tick spacing | Swap fee (bps) | USDC in pool |
|---|---|---|---|---|
| AAPLc | `0xF5FCB9CDAFcE67d50AfEf298F88E709d2B946BA6` | 10 | 2.16 | 367k |
| AMZNc | `0x532e0F46d1e528507FC9454d5847C231f23bDDf6` | 10 | 2.14 | 1,153k |
| GOOGLc | `0x16c70F04C3080a127486Cdf5a4C33c066bBF47C3` | 10 | 2.47 | 516k |
| METAc | `0xd072410fa13D242e1d53721Bcf7AF02e3455DC96` | 10 | 2.13 | 321k |
| MSFTc | `0x2740C0faAb738F6e346e545fDE02aEF9B1A01ee7` | 10 | 1.58 | 195k |
| MSTRc | `0x66DCd42E6314B287110922AE36cB2a8bdEECc153` | 10 | 2.27 | 228k |
| NVDAc | `0xF668e21993f0ACd7ab00BB1cFbAeD0df28A3C8EC` | 10 | 5.19 | 459k |
| SNDKc | `0x2836e062a3fe75943a7F4A552E2365b98E414E75` | 10 | 2.00 | 581k |
| SPCXc | `0x880dB7Dda4407D99508574E680d067D1164B3cFE` | 10 | 4.80 | 458k |
| TSLAc | `0x7A33000372f3F028f074182CCb9d16cBEEfBF920` | 10 | 1.88 | 257k |

The fee is set dynamically by the pool and was between about 1.6 and 5.2 basis points. Pool
balances move constantly; treat the last column as an order of magnitude.

### How they were found

1. The public DexScreener and GeckoTerminal APIs list every pool for a token address. For
   TSLAc they showed one pool with far more volume than the rest.
2. That pool was read on-chain: its `factory()` is the address above, a **different, newer
   Aerodrome factory** from the one checked the day before. That is why the first search found
   nothing.
3. Recent `Swap` events on the pool were tallied by caller. The most frequent caller reports
   the same factory from its own `factory()` and has the standard Slipstream router functions
   (`exactInputSingle`, `exactOutputSingle`, `exactInput`, `exactOutput`).
4. `getPool(USDC, stock, tickSpacing)` on the factory returned a pool for all ten stocks at
   tick spacing 10.

The router and factory were identified from on-chain behaviour: they hold the liquidity, they
answer to each other, and the swaps work. They were **not** cross-checked against an address
list published by Aerodrome. Do that before deploying with real funds.

Other venues exist and are **not** used:

| Venue | Finding |
|---|---|
| Older Aerodrome Slipstream factory `0xf8f2eB4940CFE7d13603DDDD87f123820Fc061Ef` | Has a pool per stock at tick spacing 10, 0.05% fee, but only about 8k to 49k USDC each |
| Original Aerodrome Slipstream factory `0x5e7BB104d84c7CB9B682AaC2F3d509f5F406809A` (router `0xBE6D8f0d05cC4be24d5167a3eF062215bE6D18a5`) | No stock pools |
| Uniswap v4 | Three TSLAc/USDC pools, the largest with about 28k USD of liquidity |
| Uniswap v3 | A TSLAc/USDC pool at the 1% tier, empty |
| Stock/stock pools | None found. A trade from one stock to another goes through USDC |

Third-party reports (Token Terminal figures quoted in the press) put Aerodrome at roughly
three quarters or more of tokenized-stock DEX volume on Base, which matches what the chain shows.

### What was proven against the real pools

Two independent checks, both on 15 November 2026:

1. **A dry run executed by a real Base node** (`npm run simulate:base` in `web/`, which uses
   `eth_simulateV1`; nothing is broadcast). From a made-up account it deployed the registry,
   adapter and factory, created an equal-weight basket of all ten stocks, and then:
   - bought 10 shares for about 990 USDC. The vault ended up holding all ten real tokens;
   - redeemed 4 shares for about 396 USDC;
   - redeemed 3 shares in kind, and the plain wallet received all ten stocks;
   - with the staleness limit relaxed for the test, rebalanced AAPLc into AMZNc through USDC.

   The same run at 500 shares (about 50,000 USDC) paid the same price per share to within a
   cent, and selling straight back cost about 0.05%.
2. **A Foundry fork suite** ([StockPools.fork.t.sol](../contracts/test/StockPools.fork.t.sol))
   that does the same with assertions. See [DEPLOYMENT.md](DEPLOYMENT.md).

Things this taught us:

- **The pools trade around the clock; the oracle does not.** On that Sunday the basket cost
  about 1% less in the pools than its value at Friday's closing oracle prices (one stock, MSTRc,
  was about 8% lower). Deposits and cash redemptions use pool prices, so they are unaffected.
  The NAV the app shows at a weekend is Friday's.
- **Rebalancing is blocked at weekends** by the staleness limit, as designed. With the limit
  relaxed the rebalance went through, but a rebalance can also be refused when pool prices sit
  more than the allowed 1% from the last oracle answer.
- These are simulations. Nothing has been deployed and no real money has moved.

## Transfer rules

- Tokens can have allowlist or blocklist policies. A blocked transfer reverts.
- `approve()` is not subject to policy, so an allowance does not guarantee a transfer will work.
- Individual functions can be paused by the issuer.
- Identity checks apply to minting and redeeming with Coinbase. Trading between wallets and
  contracts is described as permissionless.
- The tokens are offered only in eligible jurisdictions outside the United States.

**Consequences for Basecase:**

- In the dry run and the fork suite, a freshly deployed vault with no special permission
  received, held and sent all ten tokens, and so did a plain wallet. So no allowlist stood in
  the way of these ten tokens on 15 November 2026. The issuer can change a token's policy at
  any time; `isAuthorized` on the policy registry at
  `0x8453000000000000000000000000000000000002` is the direct check, and re-running the dry run
  is the practical one.
- If a token is paused or a transfer is blocked, any vault operation touching that token reverts.
  A basket holding one frozen token cannot process deposits, cash redemptions or in-kind
  redemptions until the freeze lifts. This is an inherent risk of the underlying assets and is
  listed in [SECURITY.md](SECURITY.md).
- The web app must not be offered to US users.
