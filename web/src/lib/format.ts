// Number formatting. All on-chain amounts are bigints in raw units; these helpers are the only
// place they are turned into display strings.
import { formatUnits, parseUnits } from 'viem';

export const USDC_DECIMALS = 6;
export const SHARE_DECIMALS = 18;
export const SHARE_UNIT = 10n ** 18n;

/** Raw units -> JS number. Fine for display, never for maths that goes back on-chain. */
export function toNumber(value: bigint, decimals: number): number {
  return Number(formatUnits(value, decimals));
}

/** USDC raw units -> "$1,234.56" */
export function usd(value: bigint, opts: { sign?: boolean } = {}): string {
  const n = toNumber(value, USDC_DECIMALS);
  const s = Math.abs(n).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const sign = n < 0 ? '-' : opts.sign && n > 0 ? '+' : '';
  return `${sign}$${s}`;
}

/** Token raw units -> "12.3456" with up to `maxFrac` decimals */
export function amount(value: bigint, decimals: number, maxFrac = 4): string {
  return toNumber(value, decimals).toLocaleString('en-US', { maximumFractionDigits: maxFrac });
}

/** 0.1234 -> "+12.34%" */
export function pct(fraction: number, opts: { sign?: boolean } = {}): string {
  // Round first, so rounding dust (a share worth $99.999999) reads "0.00%" and not "-0.00%".
  const rounded = Math.round(fraction * 10_000) / 100;
  const sign = rounded < 0 ? '-' : opts.sign && rounded > 0 ? '+' : '';
  return `${sign}${Math.abs(rounded).toFixed(2)}%`;
}

/** 1000 bps -> "10%" */
export function bps(value: number | bigint): string {
  const n = Number(value) / 100;
  return `${Number.isInteger(n) ? n : n.toFixed(2)}%`;
}

export function shortAddress(address: string): string {
  return `${address.slice(0, 6)}…${address.slice(-4)}`;
}

/** Parse user input like "1,250.5" into raw units; returns null when it is not a positive number. */
export function parseAmount(input: string, decimals: number): bigint | null {
  const cleaned = input.replace(/,/g, '').trim();
  if (!/^\d*\.?\d*$/.test(cleaned) || cleaned === '' || cleaned === '.') return null;
  try {
    const [whole, frac = ''] = cleaned.split('.');
    const v = parseUnits(`${whole || '0'}.${frac.slice(0, decimals)}`, decimals);
    return v > 0n ? v : null;
  } catch {
    return null;
  }
}

/** Unix seconds -> time in both UTC and IST, e.g. "14 Nov 16:30 UTC / 22:00 IST". */
export function dateTime(seconds: number | bigint): string {
  const d = new Date(Number(seconds) * 1000);
  const day = d.toLocaleDateString('en-GB', { day: '2-digit', month: 'short', timeZone: 'UTC' });
  const time = (timeZone: string) =>
    d.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone });
  return `${day} ${time('UTC')} UTC / ${time('Asia/Kolkata')} IST`;
}

/** Unix seconds -> "3h ago" */
export function ago(seconds: number | bigint): string {
  const diff = Math.max(0, Math.floor(Date.now() / 1000) - Number(seconds));
  if (diff < 60) return 'just now';
  if (diff < 3600) return `${Math.floor(diff / 60)}m ago`;
  if (diff < 86400) return `${Math.floor(diff / 3600)}h ago`;
  return `${Math.floor(diff / 86400)}d ago`;
}

/** Colour for the n-th slice of a weight bar: neighbours in one basket never share a colour. */
export function colorAt(index: number): string {
  return PALETTE[index % PALETTE.length];
}

/** Stable colour per token symbol, for letter avatars. */
const PALETTE = ['#2563eb', '#16a34a', '#d97706', '#9333ea', '#dc2626', '#0891b2', '#ca8a04', '#db2777', '#4f46e5', '#059669', '#ea580c', '#64748b'];
export function colorFor(symbol: string): string {
  let h = 0;
  for (const c of symbol) h = (h * 31 + c.charCodeAt(0)) >>> 0;
  return PALETTE[h % PALETTE.length];
}

/** "0.5% a year + 10% of profit", "No fees", ... */
export function feeSummary(managementFeeBps: number, performanceFeeBps: number): string {
  const parts: string[] = [];
  if (managementFeeBps > 0) parts.push(`${bps(managementFeeBps)} a year`);
  if (performanceFeeBps > 0) parts.push(`${bps(performanceFeeBps)} of profit`);
  return parts.length ? parts.join(' + ') : 'No fees';
}
