// Turns "these are the weights I want" into the list of trades BasketVault.rebalance() expects.
//
// The contract only knows how to execute trades; deciding which trades reach a target allocation
// is done here, in the creator's browser, and shown to them before they sign. The vault then
// independently checks every trade against the oracle, so a bug here cannot hurt investors: the
// worst case is a rebalance that reverts.
import { maxUint256, type Address } from 'viem';
import { deployment } from '../config';
import type { Basket, TokenInfo, TokenMap } from './data';
import { tokenOf } from './data';

export type Target = { token: Address; weightBps: number };

export type PlannedTrade = {
  tokenIn: Address;
  tokenOut: Address;
  /** maxUint256 means "everything the vault holds" */
  amountIn: bigint;
  minAmountOut: bigint;
  data: `0x${string}`;
  /** oracle value being traded, USDC raw units, for display */
  value: bigint;
};

const E18 = 10n ** 18n;
const USDC_UNIT = 10n ** 6n;
const BPS = 10_000n;

/** Oracle value of `amount` raw units of a token, in USDC raw units. */
export function valueOf(token: TokenInfo, amount: bigint): bigint {
  return (amount * token.priceE18 * USDC_UNIT) / (10n ** BigInt(token.decimals) * E18);
}

/** How many raw units of a token `value` USDC raw units buys at the oracle price. */
export function amountFor(token: TokenInfo, value: bigint): bigint {
  if (token.priceE18 === 0n) return 0n;
  return (value * 10n ** BigInt(token.decimals) * E18) / (token.priceE18 * USDC_UNIT);
}

/**
 * Plan the trades that move a basket from its current holdings to `targets`.
 * Everything is routed through USDC: first sell what is overweight, then buy what is underweight.
 *
 * @param slippageBps tolerance used both to set each trade's minimum output and to size the
 *        buys conservatively (sells are assumed to raise slightly less than oracle value).
 */
export function planRebalance(basket: Basket, tokens: TokenMap, targets: Target[], slippageBps: number): PlannedTrade[] {
  const usdc = deployment.usdc;
  const isUsdc = (a: string) => a.toLowerCase() === usdc.toLowerCase();
  const slip = BigInt(slippageBps);

  const current = new Map<string, bigint>();
  let total = 0n;
  for (const h of basket.holdings) {
    const info = tokenOf(tokens, h.token);
    if (!info) continue;
    const v = valueOf(info, h.balance);
    current.set(h.token.toLowerCase(), v);
    total += v;
  }
  if (total === 0n) return [];

  const target = new Map<string, bigint>();
  for (const t of targets) target.set(t.token.toLowerCase(), (total * BigInt(t.weightBps)) / BPS);

  // Ignore differences smaller than 0.05% of the basket: not worth the trading cost.
  const dust = total / 2000n;
  const everyToken = new Set([...current.keys(), ...target.keys()]);

  const trades: PlannedTrade[] = [];
  let usdcBudget = current.get(usdc.toLowerCase()) ?? 0n;

  // 1. Sells: overweight tokens -> USDC.
  for (const k of everyToken) {
    if (isUsdc(k)) continue;
    const info = tokens[k];
    const cur = current.get(k) ?? 0n;
    const tgt = target.get(k) ?? 0n;
    if (!info || cur <= tgt + dust) continue;
    const sellValue = cur - tgt;
    const minOut = (sellValue * (BPS - slip)) / BPS;
    trades.push({
      tokenIn: info.address,
      tokenOut: usdc,
      amountIn: tgt === 0n ? maxUint256 : amountFor(info, sellValue),
      minAmountOut: minOut,
      data: '0x',
      value: sellValue,
    });
    usdcBudget += minOut;
  }

  // 2. Buys: USDC -> underweight tokens, scaled down if the sells will not raise enough.
  const usdcTarget = target.get(usdc.toLowerCase()) ?? 0n;
  const spendable = usdcBudget > usdcTarget ? usdcBudget - usdcTarget : 0n;
  const buys: { info: TokenInfo; need: bigint }[] = [];
  let totalNeed = 0n;
  for (const k of everyToken) {
    if (isUsdc(k)) continue;
    const info = tokens[k];
    const cur = current.get(k) ?? 0n;
    const tgt = target.get(k) ?? 0n;
    if (!info || tgt <= cur + dust) continue;
    buys.push({ info, need: tgt - cur });
    totalNeed += tgt - cur;
  }
  buys.forEach(({ info, need }, i) => {
    const spend = totalNeed > spendable ? (need * spendable) / totalNeed : need;
    if (spend === 0n) return;
    // When no cash sleeve is wanted, the last buy sweeps whatever USDC is left.
    const sweep = usdcTarget === 0n && i === buys.length - 1;
    trades.push({
      tokenIn: usdc,
      tokenOut: info.address,
      amountIn: sweep ? maxUint256 : spend,
      minAmountOut: (amountFor(info, spend) * (BPS - slip)) / BPS,
      data: '0x',
      value: spend,
    });
  });

  return trades;
}
