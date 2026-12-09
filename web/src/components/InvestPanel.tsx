// Buy and sell a basket. Shows the investor exactly what will happen before they sign:
// how many shares, the most they can be charged, and how the creator's profit share is computed.
import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { erc20Abi } from 'viem';
import { basketVaultAbi } from '../abi';
import { deployment } from '../config';
import { publicClient } from '../lib/client';
import { usePosition, useUsdcBalance, type Basket } from '../lib/data';
import { amount, bps, parseAmount, SHARE_DECIMALS, SHARE_UNIT, usd, USDC_DECIMALS } from '../lib/format';
import { useTx } from '../lib/tx';
import { useWallet } from '../lib/wallet';

const SLIPPAGE_CHOICES = [50, 100, 200];
const BPS = 10_000n;

export function InvestPanel({ basket }: { basket: Basket }) {
  const [tab, setTab] = useState<'invest' | 'redeem'>('invest');
  const [slippage, setSlippage] = useState(100);
  const wallet = useWallet();

  return (
    <section className="card panel">
      <div className="tabs">
        <button className={tab === 'invest' ? 'active' : ''} onClick={() => setTab('invest')}>Invest</button>
        <button className={tab === 'redeem' ? 'active' : ''} onClick={() => setTab('redeem')}>Redeem</button>
      </div>
      {!wallet.account ? (
        <p className="empty">Connect a wallet to invest.</p>
      ) : tab === 'invest' ? (
        <Invest basket={basket} slippage={slippage} />
      ) : (
        <Redeem basket={basket} slippage={slippage} />
      )}
      <div className="slippage">
        <span className="muted small">Slippage tolerance</span>
        {SLIPPAGE_CHOICES.map((s) => (
          <button key={s} className={`chip ${s === slippage ? 'active' : ''}`} onClick={() => setSlippage(s)}>
            {bps(s)}
          </button>
        ))}
      </div>
    </section>
  );
}

function Line({ label, value, strong }: { label: string; value: string; strong?: boolean }) {
  return (
    <div className={`line ${strong ? 'strong' : ''}`}>
      <span>{label}</span>
      <span>{value}</span>
    </div>
  );
}

function Invest({ basket, slippage }: { basket: Basket; slippage: number }) {
  const wallet = useWallet();
  const account = wallet.account!;
  const { send, busy } = useTx();
  const balance = useUsdcBalance(account);
  const [input, setInput] = useState('');

  const allowance = useQuery({
    queryKey: ['allowance', basket.address, account],
    queryFn: () =>
      publicClient.readContract({
        address: deployment.usdc,
        abi: erc20Abi,
        functionName: 'allowance',
        args: [account, basket.address],
      }),
  });

  const budget = parseAmount(input, USDC_DECIMALS);
  // Size the purchase so that even at the worst accepted price it fits inside the budget.
  // The vault refunds whatever it does not spend, so the budget is a ceiling, not the price.
  const shares = budget && basket.navPerShare > 0n
    ? (budget * SHARE_UNIT * BPS) / (basket.navPerShare * (BPS + BigInt(slippage)))
    : 0n;
  const estimate = (basket.navPerShare * shares) / SHARE_UNIT;
  const tooMuch = budget !== null && balance.data !== undefined && budget > balance.data;

  const invest = async () => {
    if (!budget || shares === 0n) return;
    if ((allowance.data ?? 0n) < budget) {
      const ok = await send('Approve USDC', {
        address: deployment.usdc,
        abi: erc20Abi,
        functionName: 'approve',
        args: [basket.address, budget],
      });
      if (!ok) return;
    }
    const receipt = await send(`Invest in ${basket.symbol}`, {
      address: basket.address,
      abi: basketVaultAbi,
      functionName: 'deposit',
      args: [shares, budget, account, []],
    });
    if (receipt) setInput('');
  };

  return (
    <div className="form">
      <label>
        <span>Amount to invest <em className="muted">balance {balance.data !== undefined ? usd(balance.data) : '…'}</em></span>
        <div className="input">
          <input inputMode="decimal" placeholder="0.00" value={input} onChange={(e) => setInput(e.target.value)} />
          <span>USDC</span>
        </div>
      </label>
      <Line label="Shares you receive" value={shares > 0n ? amount(shares, SHARE_DECIMALS) : '—'} />
      <Line label="Estimated cost at oracle prices" value={shares > 0n ? usd(estimate) : '—'} />
      <Line label="Most you can be charged" value={budget ? usd(budget) : '—'} />
      <p className="muted small">
        The vault buys the exact basket for your shares and refunds any unspent USDC in the same
        transaction. No entry fee.
        {basket.managementFeeBps > 0 && ` While you hold, a ${bps(basket.managementFeeBps)} a year holding fee is taken from the basket's holdings.`}
      </p>
      <p className="muted small">
        By investing you confirm you are not in the United States and not a US person.
      </p>
      <button className="btn wide" disabled={busy || !budget || shares === 0n || tooMuch} onClick={invest}>
        {tooMuch ? 'Insufficient USDC' : 'Invest'}
      </button>
    </div>
  );
}

function Redeem({ basket, slippage }: { basket: Basket; slippage: number }) {
  const wallet = useWallet();
  const account = wallet.account!;
  const { send, busy } = useTx();
  const position = usePosition(basket.address, account);
  const [input, setInput] = useState('');
  const [inKind, setInKind] = useState(false);

  const held = position.data?.shares ?? 0n;
  const shares = parseAmount(input, SHARE_DECIMALS);
  const valid = shares !== null && shares <= held;

  // The same arithmetic the vault does, so the preview matches the contract.
  const gross = valid ? (basket.navPerShare * shares) / SHARE_UNIT : 0n;
  const basis = valid && held > 0n ? ((position.data?.basis ?? 0n) * shares) / held : 0n;
  const profit = gross > basis ? gross - basis : 0n;
  const fee = (profit * BigInt(basket.performanceFeeBps)) / BPS;
  const net = gross - fee;
  const minOut = (net * (BPS - BigInt(slippage))) / BPS;

  const setPercent = (p: number) => {
    const v = (held * BigInt(p)) / 100n;
    // Show full precision so "100%" redeems exactly everything.
    const s = v.toString().padStart(SHARE_DECIMALS + 1, '0');
    setInput(`${s.slice(0, -SHARE_DECIMALS)}.${s.slice(-SHARE_DECIMALS)}`.replace(/\.?0+$/, ''));
  };

  const redeem = async () => {
    if (!valid) return;
    const receipt = await send(`Redeem ${basket.symbol}`, inKind
      ? { address: basket.address, abi: basketVaultAbi, functionName: 'redeemInKind', args: [shares, account] }
      : { address: basket.address, abi: basketVaultAbi, functionName: 'redeem', args: [shares, minOut, account, []] });
    if (receipt) setInput('');
  };

  if (held === 0n) return <p className="empty">You do not hold this basket yet.</p>;

  return (
    <div className="form">
      <label>
        <span>Shares to redeem <em className="muted">you hold {amount(held, SHARE_DECIMALS)}</em></span>
        <div className="input">
          <input inputMode="decimal" placeholder="0.00" value={input} onChange={(e) => setInput(e.target.value)} />
          <span>{basket.symbol}</span>
        </div>
      </label>
      <div className="row gap">
        {[25, 50, 100].map((p) => (
          <button key={p} className="chip" onClick={() => setPercent(p)}>{p}%</button>
        ))}
      </div>
      <Line label="Value at oracle prices" value={valid ? usd(gross) : '—'} />
      <Line label="What you paid for these shares" value={valid ? usd(basis) : '—'} />
      <Line label="Profit" value={valid ? usd(profit) : '—'} />
      <Line label={`Creator profit share (${bps(basket.performanceFeeBps)} of profit)`} value={valid ? usd(fee) : '—'} />
      <Line label={inKind ? 'You receive (in tokens, worth about)' : 'You receive (estimate)'} value={valid ? usd(net) : '—'} strong />
      {!inKind && <Line label="Minimum you accept" value={valid ? usd(minOut) : '—'} />}
      <label className="check">
        <input type="checkbox" checked={inKind} onChange={(e) => setInKind(e.target.checked)} />
        <span>Withdraw the underlying tokens instead of USDC (no swaps)</span>
      </label>
      <p className="muted small">
        {basket.performanceFeeBps > 0
          ? 'The profit share is charged only on realised profit. If you redeem at a loss, the creator earns nothing from it.'
          : 'This basket charges no profit share.'}
        {basket.managementFeeBps > 0 && ' The holding fee is already reflected in the value above.'}
      </p>
      <button className="btn wide" disabled={busy || !valid} onClick={redeem}>
        {shares !== null && shares > held ? 'More than you hold' : 'Redeem'}
      </button>
    </div>
  );
}
