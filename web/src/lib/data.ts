// Everything the app reads from the chain, as plain async functions plus react-query hooks.
// Nothing here is cached off-chain or served by a backend: every number on screen comes
// straight from the contracts, which is the point of the product.
import { useQuery } from '@tanstack/react-query';
import { erc20Abi, type Address } from 'viem';
import { basketFactoryAbi, basketVaultAbi, oracleRegistryAbi } from '../abi';
import { deployment } from '../config';
import { publicClient } from './client';

const REFRESH_MS = 8_000;

// ----------------------------------------------------------------------------------------------
// Tokens and prices
// ----------------------------------------------------------------------------------------------

export type TokenInfo = {
  address: Address;
  symbol: string;
  name: string;
  decimals: number;
  /** USD per whole token, 1e18 scaled, from the oracle registry */
  priceE18: bigint;
  /** unix seconds of the last feed update */
  updatedAt: number;
  /** true for USDC, the settlement currency */
  isBase: boolean;
};

export type TokenMap = Record<string, TokenInfo>;

const key = (a: string) => a.toLowerCase();
export const tokenOf = (tokens: TokenMap | undefined, address: string) => tokens?.[key(address)];

/** Every asset a basket may hold: USDC plus every token with a price feed. */
export async function fetchTokens(): Promise<TokenMap> {
  const supported = await publicClient.readContract({
    address: deployment.oracle,
    abi: oracleRegistryAbi,
    functionName: 'supportedTokens',
  });
  const all = [deployment.usdc, ...supported];
  const infos = await Promise.all(
    all.map(async (address): Promise<TokenInfo> => {
      const [symbol, name, decimals, [priceE18, updatedAt]] = await Promise.all([
        publicClient.readContract({ address, abi: erc20Abi, functionName: 'symbol' }),
        publicClient.readContract({ address, abi: erc20Abi, functionName: 'name' }),
        publicClient.readContract({ address, abi: erc20Abi, functionName: 'decimals' }),
        publicClient.readContract({
          address: deployment.oracle,
          abi: oracleRegistryAbi,
          functionName: 'price',
          args: [address],
        }),
      ]);
      return { address, symbol, name, decimals, priceE18, updatedAt: Number(updatedAt), isBase: key(address) === key(deployment.usdc) };
    }),
  );
  return Object.fromEntries(infos.map((t) => [key(t.address), t]));
}

export function useTokens() {
  return useQuery({ queryKey: ['tokens'], queryFn: fetchTokens, refetchInterval: REFRESH_MS });
}

// ----------------------------------------------------------------------------------------------
// Baskets
// ----------------------------------------------------------------------------------------------

export type Holding = {
  token: Address;
  /** raw token amount backing one whole share */
  units: bigint;
  /** raw token amount the vault holds as backing */
  balance: bigint;
  /** oracle value of one share's worth of this token, in USDC raw units */
  valuePerShare: bigint;
  /** share of the basket's value, 0..1 */
  weight: number;
};

export type Basket = {
  address: Address;
  name: string;
  symbol: string;
  description: string;
  creator: Address;
  performanceFeeBps: number;
  /** annual holding fee in force, bps of the basket's holdings */
  managementFeeBps: number;
  /** an announced holding-fee rise (0 when none is waiting) and when it takes effect */
  pendingManagementFeeBps: number;
  pendingManagementFeeAt: number;
  /** the creator's own money in the basket */
  creatorStake: { shares: bigint; basis: bigint; value: bigint };
  protocolFeeShareBps: number;
  rebalanceSlippageBps: number;
  rebalanceCooldown: number;
  createdAt: number;
  lastRebalanceAt: number;
  rebalanceCount: number;
  totalSupply: bigint;
  /** oracle value of one share, USDC raw units */
  navPerShare: bigint;
  /** oracle value of all shares, USDC raw units */
  totalValue: bigint;
  totalCostBasis: bigint;
  lifetimeCreatorFees: bigint;
  lifetimeProtocolFees: bigint;
  lifetimeDeposits: bigint;
  lifetimeRedemptions: bigint;
  holdings: Holding[];
};

export async function fetchBasket(address: Address): Promise<Basket> {
  const read = <F extends string>(functionName: F) =>
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    publicClient.readContract({ address, abi: basketVaultAbi, functionName } as any) as Promise<any>;

  const [
    name, symbol, description, creator, performanceFeeBps, protocolFeeShareBps, rebalanceSlippageBps,
    rebalanceCooldown, createdAt, lastRebalanceAt, rebalanceCount, totalSupply, navPerShare, totalValue,
    totalCostBasis, lifetimeCreatorFees, lifetimeProtocolFees, lifetimeDeposits, lifetimeRedemptions,
    composition,
  ] = await Promise.all([
    read('name'), read('symbol'), read('description'), read('creator'), read('performanceFeeBps'),
    read('protocolFeeShareBps'), read('rebalanceSlippageBps'), read('rebalanceCooldown'), read('createdAt'),
    read('lastRebalanceAt'), read('rebalanceCount'), read('totalSupply'), read('navPerShare'), read('totalValue'),
    read('totalCostBasis'), read('lifetimeCreatorFees'), read('lifetimeProtocolFees'), read('lifetimeDeposits'),
    read('lifetimeRedemptions'),
    publicClient.readContract({ address, abi: basketVaultAbi, functionName: 'getComposition' }),
  ]);
  const [feeInfo, stake] = await Promise.all([
    publicClient.readContract({ address, abi: basketVaultAbi, functionName: 'managementFeeInfo' }),
    publicClient.readContract({ address, abi: basketVaultAbi, functionName: 'positionOf', args: [creator] }),
  ]);

  const [tokens, units] = composition;
  // Value of each token's slice of one share, so weights are right even when nobody has invested yet.
  const valuesPerShare = await Promise.all(
    tokens.map((token, i) =>
      publicClient.readContract({
        address: deployment.oracle,
        abi: oracleRegistryAbi,
        functionName: 'quote',
        args: [token, units[i]],
      }),
    ),
  );
  const total = valuesPerShare.reduce((a, b) => a + b, 0n);
  const holdings: Holding[] = tokens.map((token, i) => ({
    token,
    units: units[i],
    balance: composition[2][i],
    valuePerShare: valuesPerShare[i],
    weight: total === 0n ? 0 : Number(valuesPerShare[i]) / Number(total),
  }));

  return {
    address, name, symbol, description, creator,
    performanceFeeBps: Number(performanceFeeBps),
    managementFeeBps: Number(feeInfo[0]),
    pendingManagementFeeBps: Number(feeInfo[1]),
    pendingManagementFeeAt: Number(feeInfo[2]),
    creatorStake: { shares: stake[0], basis: stake[1], value: stake[2] },
    protocolFeeShareBps: Number(protocolFeeShareBps),
    rebalanceSlippageBps: Number(rebalanceSlippageBps),
    rebalanceCooldown: Number(rebalanceCooldown),
    createdAt: Number(createdAt),
    lastRebalanceAt: Number(lastRebalanceAt),
    rebalanceCount: Number(rebalanceCount),
    totalSupply, navPerShare, totalValue, totalCostBasis,
    lifetimeCreatorFees, lifetimeProtocolFees, lifetimeDeposits, lifetimeRedemptions,
    holdings,
  };
}

export async function fetchBaskets(): Promise<Basket[]> {
  const addresses = await publicClient.readContract({
    address: deployment.factory,
    abi: basketFactoryAbi,
    functionName: 'allBaskets',
  });
  return Promise.all(addresses.map(fetchBasket));
}

export function useBaskets() {
  return useQuery({ queryKey: ['baskets'], queryFn: fetchBaskets, refetchInterval: REFRESH_MS });
}

export function useBasket(address: Address | undefined) {
  return useQuery({
    queryKey: ['basket', address],
    queryFn: () => fetchBasket(address!),
    enabled: !!address,
    refetchInterval: REFRESH_MS,
  });
}

// ----------------------------------------------------------------------------------------------
// Positions, balances, fees
// ----------------------------------------------------------------------------------------------

export type Position = {
  shares: bigint;
  /** what the holder paid for the shares they still hold, USDC raw units */
  basis: bigint;
  /** what those shares are worth at oracle prices, USDC raw units */
  value: bigint;
  /** performance fee due if everything were redeemed at `value` */
  feeIfExited: bigint;
};

export async function fetchPosition(vault: Address, account: Address): Promise<Position> {
  const [shares, basis, value, feeIfExited] = await publicClient.readContract({
    address: vault,
    abi: basketVaultAbi,
    functionName: 'positionOf',
    args: [account],
  });
  return { shares, basis, value, feeIfExited };
}

export function usePosition(vault: Address | undefined, account: Address | undefined) {
  return useQuery({
    queryKey: ['position', vault, account],
    queryFn: () => fetchPosition(vault!, account!),
    enabled: !!vault && !!account,
    refetchInterval: REFRESH_MS,
  });
}

export function useUsdcBalance(account: Address | undefined) {
  return useQuery({
    queryKey: ['usdc', account],
    queryFn: () =>
      publicClient.readContract({ address: deployment.usdc, abi: erc20Abi, functionName: 'balanceOf', args: [account!] }),
    enabled: !!account,
    refetchInterval: REFRESH_MS,
  });
}

/** Fees a basket has accrued for its creator but not yet paid out, per token. */
export type AccruedFee = { token: Address; amount: bigint };

export async function fetchAccruedCreatorFees(basket: Basket): Promise<AccruedFee[]> {
  // Cash redemptions accrue USDC; in-kind redemptions and the holding fee accrue the basket's
  // tokens, including ones a rebalance has since sold out of, so check every listed stock.
  const candidates = Array.from(
    new Set([deployment.usdc, ...deployment.stocks.map((s) => s.token), ...basket.holdings.map((h) => h.token)]),
  );
  const amounts = await Promise.all(
    candidates.map((token) =>
      publicClient.readContract({
        address: basket.address,
        abi: basketVaultAbi,
        functionName: 'accruedCreatorFees',
        args: [token],
      }),
    ),
  );
  return candidates.map((token, i) => ({ token, amount: amounts[i] })).filter((f) => f.amount > 0n);
}

export function useAccruedCreatorFees(basket: Basket | undefined) {
  return useQuery({
    queryKey: ['accrued', basket?.address, basket?.lifetimeCreatorFees.toString()],
    queryFn: () => fetchAccruedCreatorFees(basket!),
    enabled: !!basket,
    refetchInterval: REFRESH_MS,
  });
}

// ----------------------------------------------------------------------------------------------
// Activity feed
// ----------------------------------------------------------------------------------------------

export type Activity = {
  kind: 'Deposited' | 'Redeemed' | 'RedeemedInKind' | 'Rebalanced' | 'TradeExecuted' | 'CreatorFeesClaimed';
  blockNumber: bigint;
  logIndex: number;
  txHash: `0x${string}`;
  timestamp: number;
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  args: any;
};

const ACTIVITY_EVENTS = ['Deposited', 'Redeemed', 'RedeemedInKind', 'Rebalanced', 'TradeExecuted', 'CreatorFeesClaimed'] as const;

// Public RPCs cap how many blocks one eth_getLogs call may span (sepolia.base.org: 200). With a
// cap set, logs are read in windows of that size: once for recent history (at most
// MAX_BACKFILL_WINDOWS windows back), then only the new blocks on each refresh. Set
// VITE_LOG_RANGE to your provider's limit, or 0 for no limit (the default on the local chain).
const LOG_RANGE = BigInt(import.meta.env.VITE_LOG_RANGE ?? (deployment.local ? 0 : 200));
const MAX_BACKFILL_WINDOWS = 100n;
const LOG_CONCURRENCY = 5;

type VaultLog = Awaited<ReturnType<typeof readVaultLogs>>[number];
/** Logs already read per vault, covering blocks [from, to]. */
const scanned = new Map<Address, { from: bigint; to: bigint; logs: VaultLog[] }>();

function readVaultLogs(vault: Address, fromBlock: bigint, toBlock: bigint) {
  return publicClient.getContractEvents({ address: vault, abi: basketVaultAbi, fromBlock, toBlock });
}

async function logsBetween(vault: Address, from: bigint, to: bigint): Promise<VaultLog[]> {
  if (from > to) return [];
  if (LOG_RANGE === 0n) return readVaultLogs(vault, from, to);
  const windows: [bigint, bigint][] = [];
  for (let start = from; start <= to; start += LOG_RANGE) {
    const end = start + LOG_RANGE - 1n;
    windows.push([start, end < to ? end : to]);
  }
  const out: VaultLog[] = [];
  for (let i = 0; i < windows.length; i += LOG_CONCURRENCY) {
    const batch = await Promise.all(windows.slice(i, i + LOG_CONCURRENCY).map(([a, b]) => readVaultLogs(vault, a, b)));
    for (const logs of batch) out.push(...logs);
  }
  return out;
}

export type ActivityPage = {
  items: Activity[];
  /** set when history before this block was not read (the RPC's log range cap) */
  partialFrom?: bigint;
};

/** The basket's public history, newest first, read from its event logs. */
export async function fetchActivity(vault: Address, limit = 40): Promise<ActivityPage> {
  const latest = await publicClient.getBlockNumber();
  const deployBlock = BigInt(deployment.deployBlock);
  let scan = scanned.get(vault);
  if (!scan) {
    const earliest = LOG_RANGE === 0n ? deployBlock : latest - LOG_RANGE * MAX_BACKFILL_WINDOWS + 1n;
    const from = earliest > deployBlock ? earliest : deployBlock;
    scan = { from, to: latest, logs: await logsBetween(vault, from, latest) };
    scanned.set(vault, scan);
  } else if (latest > scan.to) {
    scan.logs.push(...(await logsBetween(vault, scan.to + 1n, latest)));
    scan.to = latest;
  }

  const wanted = scan.logs
    .filter((l) => (ACTIVITY_EVENTS as readonly string[]).includes(l.eventName))
    .sort((a, b) => (a.blockNumber === b.blockNumber ? b.logIndex - a.logIndex : Number(b.blockNumber - a.blockNumber)))
    .slice(0, limit);

  const blocks = Array.from(new Set(wanted.map((l) => l.blockNumber)));
  const stamps = new Map<bigint, number>();
  await Promise.all(
    blocks.map(async (blockNumber) => {
      const block = await publicClient.getBlock({ blockNumber });
      stamps.set(blockNumber, Number(block.timestamp));
    }),
  );
  return {
    items: wanted.map((l) => ({
      kind: l.eventName as Activity['kind'],
      blockNumber: l.blockNumber,
      logIndex: l.logIndex,
      txHash: l.transactionHash,
      timestamp: stamps.get(l.blockNumber) ?? 0,
      args: l.args,
    })),
    partialFrom: scan.from > deployBlock ? scan.from : undefined,
  };
}

export function useActivity(vault: Address | undefined) {
  return useQuery({
    queryKey: ['activity', vault],
    queryFn: () => fetchActivity(vault!),
    enabled: !!vault,
    refetchInterval: REFRESH_MS,
  });
}
