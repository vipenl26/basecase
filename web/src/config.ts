// Which chain the app talks to and where the contracts live.
//
// Addresses come from src/deployments/<chainId>.json, which scripts/sync-contracts.mjs copies
// from the Foundry project after a deploy. Two optional env vars (put them in web/.env.local):
//   VITE_CHAIN_ID  chain to use (default 31337, the local Anvil demo)
//   VITE_RPC_URL   JSON-RPC endpoint (default: local Anvil on :8546, or the chain's public RPC)
//   VITE_LOG_RANGE most blocks one eth_getLogs call may span (default 200 off the local chain,
//                  the public Base RPCs' limit; 0 means no limit)
//   VITE_BUILDER_CODE  Base Builder Code (from dashboard.base.org); when set, every transaction
//                  the app sends carries it as an ERC-8021 attribution suffix
import { Attribution } from 'ox/erc8021';
import { defineChain, type Address, type Chain, type Hex } from 'viem';
import { base, baseSepolia } from 'viem/chains';

export type Deployment = {
  chainId: number;
  /** true for the Anvil demo: enables the built-in test wallets */
  local: boolean;
  /** mock stocks, USDC and price feeds (local demo and testnet): enables the demo controls */
  mock?: boolean;
  /** block the factory was deployed in; event queries start here */
  deployBlock: number;
  factory: Address;
  oracle: Address;
  swapAdapter: Address;
  usdc: Address;
  stocks: { symbol: string; name: string; token: Address; feed: Address }[];
};

const files = import.meta.glob<Deployment>('./deployments/*.json', { eager: true, import: 'default' });
const deployments: Record<number, Deployment> = {};
for (const d of Object.values(files)) deployments[d.chainId] = d;

export const chainId = Number(import.meta.env.VITE_CHAIN_ID || 31337);

const found = deployments[chainId];
if (!found) {
  throw new Error(
    `No deployment found for chain ${chainId}. Deploy the contracts, then run "npm run sync" in ./web. ` +
      `Known chains: ${Object.keys(deployments).join(', ') || 'none'}.`,
  );
}
export const deployment: Deployment = found;

const anvil = defineChain({
  id: 31337,
  name: 'Local Anvil',
  nativeCurrency: { name: 'Ether', symbol: 'ETH', decimals: 18 },
  rpcUrls: { default: { http: ['http://127.0.0.1:8546'] } },
});

const chains: Record<number, Chain> = { 31337: anvil, [base.id]: base, [baseSepolia.id]: baseSepolia };
export const chain: Chain = chains[chainId] ?? anvil;
export const rpcUrl: string = import.meta.env.VITE_RPC_URL || chain.rpcUrls.default.http[0];

/** Base Builder Code, if configured. */
export const builderCode: string | undefined = import.meta.env.VITE_BUILDER_CODE?.trim() || undefined;
/** ERC-8021 suffix appended to the calldata of every transaction, so Base can attribute it to this app. */
export const dataSuffix: Hex | undefined = builderCode ? Attribution.toDataSuffix({ codes: [builderCode] }) : undefined;

/** Every basket starts at 100 USDC per share (BasketFactory.INITIAL_SHARE_PRICE). */
export const INITIAL_SHARE_PRICE = 100;
/** BasketFactory.MAX_PERFORMANCE_FEE_BPS */
export const MAX_PERFORMANCE_FEE_BPS = 2000;
/** BasketVault.MAX_MANAGEMENT_FEE_BPS (annual holding fee cap) */
export const MAX_MANAGEMENT_FEE_BPS = 200;
/** BasketVault.FEE_INCREASE_DELAY, seconds */
export const FEE_INCREASE_DELAY = 7 * 24 * 3600;
/** BasketVault.MAX_TOKENS */
export const MAX_TOKENS = 12;
