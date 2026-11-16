# Basecase contracts

Solidity contracts for Basecase, built with [Foundry](https://getfoundry.sh).

| Path | Contents |
|---|---|
| `src/BasketVault.sol` | One basket: share token, deposits, redemptions, profit-share fee, rebalancing |
| `src/BasketFactory.sol` | Creates baskets and lists them; protocol settings |
| `src/OracleRegistry.sol` | Chainlink feeds and the supported-token list |
| `src/interfaces/` | `ISwapAdapter` (what a vault needs from a DEX), `IAggregatorV3` |
| `src/adapters/SlipstreamAdapter.sol` | Swap adapter for Aerodrome Slipstream on Base |
| `src/mocks/` | Mock token, price feed and DEX. Local development only |
| `test/BasketVault.t.sol` | Unit and fuzz tests |
| `test/SlipstreamAdapter.fork.t.sol` | Adapter fork tests on ordinary tokens (need `--fork-url` or `BASE_RPC_URL`) |
| `test/StockPools.fork.t.sol` | The whole protocol against the real stock pools (need `--fork-url`) |
| `script/DeployLocal.s.sol` | Full local demo deployment on Anvil |
| `script/DeployTestnet.s.sol` | The same mock demo on Base Sepolia, from one funded key |
| `script/MockDeployment.sol` | Setup shared by the two mock deployments |
| `script/DeployBase.s.sol` | Base mainnet deployment. Read `../docs/DEPLOYMENT.md` first |
| `config/base-mainnet.json` | Verified mainnet addresses: USDC, router, stock tokens, feeds and pools |
| `deployments/` | Addresses written by the deploy scripts, one file per chain ID |
| `lib/` | OpenZeppelin Contracts v5.4.0 and forge-std, vendored |

```bash
forge build
```

```bash
forge test
```

Against the real tokenized stocks and pools on a fork of Base:

```bash
forge test --fork-url https://mainnet.base.org --match-contract ForkTest
```

Documentation lives in [`../docs`](../docs): start with
[ARCHITECTURE.md](../docs/ARCHITECTURE.md), then [CONTRACTS.md](../docs/CONTRACTS.md) and
[SECURITY.md](../docs/SECURITY.md).
