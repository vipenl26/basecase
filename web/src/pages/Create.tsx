// Launch a basket: pick tokens, set weights and the profit share, and deploy it.
import { useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { parseEventLogs, type Address } from 'viem';
import { basketFactoryAbi } from '../abi';
import { Card, Empty, TokenAvatar } from '../components/ui';
import { deployment, INITIAL_SHARE_PRICE, MAX_MANAGEMENT_FEE_BPS, MAX_PERFORMANCE_FEE_BPS, MAX_TOKENS } from '../config';
import { useTokens } from '../lib/data';
import { toNumber } from '../lib/format';
import { useTx } from '../lib/tx';
import { useWallet } from '../lib/wallet';

type Row = { token: string; weight: string };

export function Create() {
  const tokens = useTokens();
  const wallet = useWallet();
  const { send, busy } = useTx();
  const navigate = useNavigate();

  const [name, setName] = useState('');
  const [symbol, setSymbol] = useState('');
  const [description, setDescription] = useState('');
  const [feePct, setFeePct] = useState(10);
  const [holdingPct, setHoldingPct] = useState(0.5);
  const [rows, setRows] = useState<Row[]>([{ token: '', weight: '50' }, { token: '', weight: '50' }]);

  const all = Object.values(tokens.data ?? {});
  const chosen = new Set(rows.map((r) => r.token).filter(Boolean));
  const weightsBps = rows.map((r) => Math.round((Number(r.weight) || 0) * 100));
  const total = weightsBps.reduce((a, b) => a + b, 0);

  const problems: string[] = [];
  if (!name.trim()) problems.push('Give the basket a name.');
  if (!/^[A-Z0-9]{2,10}$/.test(symbol)) problems.push('Symbol must be 2 to 10 letters or digits.');
  if (rows.some((r) => !r.token)) problems.push('Choose a token in every row.');
  if (chosen.size !== rows.filter((r) => r.token).length) problems.push('Each token can appear only once.');
  if (weightsBps.some((w) => w <= 0)) problems.push('Every weight must be above zero.');
  if (total !== 10_000) problems.push(`Weights must total 100% (now ${(total / 100).toFixed(2)}%).`);

  const update = (i: number, patch: Partial<Row>) => setRows(rows.map((r, j) => (j === i ? { ...r, ...patch } : r)));

  const splitEvenly = () => {
    const each = Math.floor(10_000 / rows.length);
    const extra = 10_000 - each * rows.length;
    setRows(rows.map((r, i) => ({ ...r, weight: ((each + (i === 0 ? extra : 0)) / 100).toString() })));
  };

  const create = async () => {
    const receipt = await send(`Create ${symbol}`, {
      address: deployment.factory,
      abi: basketFactoryAbi,
      functionName: 'createBasket',
      args: [name.trim(), symbol, description.trim(), rows.map((r) => r.token as Address), weightsBps.map(BigInt), Math.round(feePct * 100), Math.round(holdingPct * 100)],
    });
    if (!receipt) return;
    const [created] = parseEventLogs({ abi: basketFactoryAbi, eventName: 'BasketCreated', logs: receipt.logs });
    navigate(created ? `/basket/${created.args.vault}` : '/');
  };

  if (tokens.isLoading) return <Empty>Loading tokens…</Empty>;

  return (
    <div className="narrow">
      <h1>Launch a coin</h1>
      <p className="muted">
        Name it after a theme, or after yourself as a creator coin. Either way it is a token,
        ${symbol || 'SYMBOL'}, that anyone can buy and that is always backed by the stocks and cash you
        choose below. It launches at ${INITIAL_SHARE_PRICE} per token: the weights are converted into a
        fixed quantity of each holding per token at today's oracle prices. The name, thesis and
        profit share are permanent once created.
      </p>

      <Card title="Identity">
        <div className="form">
          <label><span>Name</span>
            <input value={name} maxLength={40} placeholder="Your name, or a theme like AI Infrastructure" onChange={(e) => setName(e.target.value)} />
          </label>
          <label><span>Symbol</span>
            <input value={symbol} maxLength={10} placeholder="AIINFRA" onChange={(e) => setSymbol(e.target.value.toUpperCase())} />
          </label>
          <p className="muted small">
            Use your own name or a new one. Do not name a coin after someone else or suggest they
            endorse it.
          </p>
          <label><span>Thesis <em className="muted">stored on-chain, cannot be edited later</em></span>
            <textarea value={description} maxLength={280} rows={3} placeholder="Why these stocks, in a sentence or two." onChange={(e) => setDescription(e.target.value)} />
          </label>
        </div>
      </Card>

      <Card
        title="Holdings"
        action={<button className="btn small ghost" onClick={splitEvenly}>Split evenly</button>}
      >
        <table className="table compact">
          <thead>
            <tr><th>Token</th><th className="num">Weight %</th><th className="num">Per share</th><th /></tr>
          </thead>
          <tbody>
            {rows.map((r, i) => {
              const info = tokens.data?.[r.token];
              const perShare = info && info.priceE18 > 0n
                ? (INITIAL_SHARE_PRICE * (Number(r.weight) || 0)) / 100 / toNumber(info.priceE18, 18)
                : 0;
              return (
                <tr key={i}>
                  <td>
                    <span className="row gap">
                      <TokenAvatar token={info} size={20} />
                      <select value={r.token} onChange={(e) => update(i, { token: e.target.value })}>
                        <option value="">Choose…</option>
                        {all.map((t) => (
                          <option key={t.address} value={t.address.toLowerCase()} disabled={chosen.has(t.address.toLowerCase()) && r.token !== t.address.toLowerCase()}>
                            {t.symbol} — {t.name}
                          </option>
                        ))}
                      </select>
                    </span>
                  </td>
                  <td className="num">
                    <input className="weight-input" inputMode="decimal" value={r.weight} onChange={(e) => update(i, { weight: e.target.value })} />
                  </td>
                  <td className="num muted">{perShare ? perShare.toFixed(6) : '—'}</td>
                  <td className="num">
                    {rows.length > 1 && <button className="chip" onClick={() => setRows(rows.filter((_, j) => j !== i))}>Remove</button>}
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
        <div className="row gap between">
          <button className="btn small ghost" disabled={rows.length >= MAX_TOKENS} onClick={() => setRows([...rows, { token: '', weight: '0' }])}>
            Add token
          </button>
          <span className={total === 10_000 ? 'muted' : 'warn'}>Total {(total / 100).toFixed(2)}%</span>
        </div>
      </Card>

      <Card title="Your holding fee">
        <div className="form">
          <label>
            <span>{holdingPct.toFixed(2)}% a year of what the basket holds</span>
            <input type="range" min={0} max={MAX_MANAGEMENT_FEE_BPS / 100} step={0.05} value={holdingPct} onChange={(e) => setHoldingPct(Number(e.target.value))} />
          </label>
          <p className="muted small">
            Like an ETF's expense ratio: on $10,000 invested for a year you earn about $
            {(10_000 * holdingPct / 100).toFixed(2)}, before the protocol's cut. You can change it later.
            Cuts apply at once; rises take effect 7 days after you announce them, so investors can
            leave first. The maximum is {MAX_MANAGEMENT_FEE_BPS / 100}% a year.
          </p>
        </div>
      </Card>

      <Card title="Your profit share">
        <div className="form">
          <label>
            <span>{feePct}% of each investor's realised profit</span>
            <input type="range" min={0} max={MAX_PERFORMANCE_FEE_BPS / 100} step={0.5} value={feePct} onChange={(e) => setFeePct(Number(e.target.value))} />
          </label>
          <p className="muted small">
            Example: an investor puts in $1,000 and redeems for $1,300. Profit is $300, so the fee
            is ${(300 * feePct / 100).toFixed(2)}. If they redeem for less than $1,000, you earn
            nothing. The maximum is {MAX_PERFORMANCE_FEE_BPS / 100}%. Fixed for good once the basket
            is created; set it to 0% to charge only the holding fee.
          </p>
        </div>
      </Card>

      {problems.length > 0 && (
        <ul className="problems">{problems.map((p) => <li key={p}>{p}</li>)}</ul>
      )}
      <p className="muted small">
        By launching you confirm you are not in the United States and not a US person.
      </p>
      <button className="btn wide" disabled={busy || problems.length > 0 || !wallet.account} onClick={create}>
        {wallet.account ? 'Launch coin' : 'Connect a wallet to launch'}
      </button>
    </div>
  );
}
