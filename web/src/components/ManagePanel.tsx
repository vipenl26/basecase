// Creator tools for one basket: set the holding fee, rebalance to new target weights, and
// collect earned fees.
// Rendered only for the basket's creator.
import { useMemo, useState } from 'react';
import type { Address } from 'viem';
import { basketVaultAbi } from '../abi';
import { FEE_INCREASE_DELAY, MAX_MANAGEMENT_FEE_BPS, MAX_TOKENS } from '../config';
import { tokenOf, useAccruedCreatorFees, type Basket, type TokenMap } from '../lib/data';
import { amount, bps, dateTime, usd } from '../lib/format';
import { planRebalance } from '../lib/rebalance';
import { useTx } from '../lib/tx';
import { Card, TokenAvatar } from './ui';

export function ManagePanel({ basket, tokens }: { basket: Basket; tokens: TokenMap }) {
  return (
    <>
      <FeesCard basket={basket} tokens={tokens} />
      <HoldingFeeCard basket={basket} />
      <RebalanceCard basket={basket} tokens={tokens} />
    </>
  );
}

function HoldingFeeCard({ basket }: { basket: Basket }) {
  const { send, busy } = useTx();
  const [input, setInput] = useState('');
  const value = Number(input);
  const newBps = Math.round(value * 100);
  const valid = input.trim() !== '' && Number.isFinite(value) && value >= 0 && newBps <= MAX_MANAGEMENT_FEE_BPS;
  const isRise = valid && newBps > basket.managementFeeBps;

  return (
    <Card title="Holding fee">
      <div className="line"><span>In force now</span><span>{bps(basket.managementFeeBps)} a year</span></div>
      {basket.pendingManagementFeeAt > 0 && (
        <div className="line">
          <span>Announced rise</span>
          <span>{bps(basket.pendingManagementFeeBps)} on {dateTime(basket.pendingManagementFeeAt)}</span>
        </div>
      )}
      <label>
        <span>New annual fee <em className="muted">0 to {MAX_MANAGEMENT_FEE_BPS / 100}%</em></span>
        <div className="input">
          <input inputMode="decimal" placeholder={(basket.managementFeeBps / 100).toString()} value={input} onChange={(e) => setInput(e.target.value)} />
          <span>%</span>
        </div>
      </label>
      <p className="muted small">
        {isRise
          ? `A rise is announced now and takes effect in ${FEE_INCREASE_DELAY / 86400} days, so holders can leave first.`
          : 'A cut takes effect immediately and cancels any announced rise.'}
      </p>
      <button
        className="btn wide"
        disabled={busy || !valid}
        onClick={() =>
          send(isRise ? `Announce ${value}% holding fee` : `Set ${value}% holding fee`, {
            address: basket.address,
            abi: basketVaultAbi,
            functionName: 'setManagementFee',
            args: [newBps],
          }).then((r) => r && setInput(''))
        }
      >
        {isRise ? 'Announce rise' : 'Set fee'}
      </button>
    </Card>
  );
}

function FeesCard({ basket, tokens }: { basket: Basket; tokens: TokenMap }) {
  const accrued = useAccruedCreatorFees(basket);
  const { send, busy } = useTx();
  const fees = accrued.data ?? [];

  return (
    <Card
      title="Your earnings"
      action={
        <button
          className="btn small"
          disabled={busy || fees.length === 0}
          onClick={() =>
            send('Claim creator fees', {
              address: basket.address,
              abi: basketVaultAbi,
              functionName: 'claimCreatorFees',
              args: [fees.map((f) => f.token)],
            })
          }
        >
          Claim
        </button>
      }
    >
      <div className="line"><span>Earned to date</span><span>{usd(basket.lifetimeCreatorFees)}</span></div>
      {fees.length === 0 ? (
        <p className="muted small">
          Nothing to claim right now. You earn the holding fee over time (charged at most hourly, in the
          basket's own tokens) and your profit share when investors redeem at a profit.
        </p>
      ) : (
        fees.map((f) => {
          const info = tokenOf(tokens, f.token);
          return (
            <div className="line" key={f.token}>
              <span>Ready to claim</span>
              <span>{amount(f.amount, info?.decimals ?? 18, 6)} {info?.symbol}</span>
            </div>
          );
        })
      )}
    </Card>
  );
}

function RebalanceCard({ basket, tokens }: { basket: Basket; tokens: TokenMap }) {
  const { send, busy } = useTx();
  // Target weights in percent, keyed by lowercase token address. Starts at the current weights.
  const [targets, setTargets] = useState<Record<string, string>>(() =>
    Object.fromEntries(basket.holdings.map((h) => [h.token.toLowerCase(), (h.weight * 100).toFixed(1)])),
  );
  const [adding, setAdding] = useState('');

  const rows = Object.keys(targets);
  const total = rows.reduce((sum, k) => sum + (Number(targets[k]) || 0), 0);
  const balanced = Math.abs(total - 100) < 0.05;
  const addable = Object.values(tokens).filter((t) => !(t.address.toLowerCase() in targets));

  const trades = useMemo(() => {
    if (!balanced) return [];
    return planRebalance(
      basket,
      tokens,
      rows.map((k) => ({ token: tokens[k]?.address ?? (k as Address), weightBps: Math.round((Number(targets[k]) || 0) * 100) })),
      basket.rebalanceSlippageBps,
    );
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [basket, tokens, targets, balanced]);

  const nextAllowed = basket.lastRebalanceAt === 0 ? 0 : basket.lastRebalanceAt + basket.rebalanceCooldown;
  const coolingDown = nextAllowed > Date.now() / 1000;

  return (
    <Card title="Rebalance">
      <p className="muted small">
        Set new target weights. Trades route through USDC and each one must execute within{' '}
        {bps(basket.rebalanceSlippageBps)} of the oracle price, or the whole rebalance reverts. You
        cannot withdraw investor assets.
      </p>
      {basket.totalSupply === 0n ? (
        <p className="empty">Nobody has invested yet, so there is nothing to rebalance.</p>
      ) : (
        <>
          <table className="table compact">
            <thead>
              <tr><th>Token</th><th className="num">Now</th><th className="num">Target %</th></tr>
            </thead>
            <tbody>
              {rows.map((k) => {
                const info = tokens[k];
                const now = basket.holdings.find((h) => h.token.toLowerCase() === k)?.weight ?? 0;
                return (
                  <tr key={k}>
                    <td><span className="row gap"><TokenAvatar token={info} size={20} /> {info?.symbol ?? k}</span></td>
                    <td className="num">{(now * 100).toFixed(1)}%</td>
                    <td className="num">
                      <input
                        className="weight-input"
                        inputMode="decimal"
                        value={targets[k]}
                        onChange={(e) => setTargets({ ...targets, [k]: e.target.value })}
                      />
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
          {addable.length > 0 && rows.length < MAX_TOKENS && (
            <div className="row gap">
              <select value={adding} onChange={(e) => setAdding(e.target.value)}>
                <option value="">Add a token…</option>
                {addable.map((t) => (
                  <option key={t.address} value={t.address.toLowerCase()}>{t.symbol} — {t.name}</option>
                ))}
              </select>
              <button
                className="btn small ghost"
                disabled={!adding}
                onClick={() => { setTargets({ ...targets, [adding]: '0' }); setAdding(''); }}
              >
                Add
              </button>
            </div>
          )}
          <div className={`line ${balanced ? '' : 'warn'}`}><span>Total</span><span>{total.toFixed(1)}%</span></div>

          {balanced && trades.length > 0 && (
            <div className="trades">
              <span className="muted small">Trades that will be sent</span>
              {trades.map((t, i) => (
                <div className="line" key={i}>
                  <span>{tokenOf(tokens, t.tokenIn)?.symbol} → {tokenOf(tokens, t.tokenOut)?.symbol}</span>
                  <span>≈ {usd(t.value)}</span>
                </div>
              ))}
            </div>
          )}
          {coolingDown && (
            <p className="muted small">Cooldown active. Next rebalance possible after {dateTime(nextAllowed)}.</p>
          )}
          <button
            className="btn wide"
            disabled={busy || !balanced || trades.length === 0 || coolingDown}
            onClick={() =>
              send(`Rebalance ${basket.symbol}`, {
                address: basket.address,
                abi: basketVaultAbi,
                functionName: 'rebalance',
                args: [trades.map(({ tokenIn, tokenOut, amountIn, minAmountOut, data }) => ({ tokenIn, tokenOut, amountIn, minAmountOut, data }))],
              })
            }
          >
            {!balanced ? 'Weights must total 100%' : trades.length === 0 ? 'Already at target' : 'Rebalance'}
          </button>
        </>
      )}
    </Card>
  );
}
