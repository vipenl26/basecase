// Demo controls, shown only on deployments that use mock stocks (the local demo and testnet).
//
// Real stock prices cannot be moved on demand, so the demo uses mock price feeds that anyone can
// set. This panel is how you make a basket gain or lose value to watch the profit share and fee
// logic work. None of this exists on mainnet.
import { useState } from 'react';
import { mockAggregatorAbi, mockErc20Abi } from '../abi';
import { deployment } from '../config';
import { tokenOf, useTokens } from '../lib/data';
import { useTx } from '../lib/tx';
import { useWallet } from '../lib/wallet';

export function DevPanel() {
  const [open, setOpen] = useState(false);
  const tokens = useTokens();
  const { send, busy } = useTx();
  const wallet = useWallet();
  if (!(deployment.mock ?? deployment.local)) return null;

  const move = (symbol: string, feed: `0x${string}`, priceE18: bigint, percent: number) => {
    // Feeds use 8 decimals; priceE18 has 18.
    const next = ((priceE18 / 10n ** 10n) * BigInt(100 + percent)) / 100n;
    return send(`${symbol} ${percent > 0 ? '+' : ''}${percent}%`, {
      address: feed,
      abi: mockAggregatorAbi,
      functionName: 'setPrice',
      args: [next],
    });
  };

  const moveAll = async (percent: number) => {
    for (const s of deployment.stocks) {
      const info = tokenOf(tokens.data, s.token);
      if (info) await move(s.symbol, s.feed, info.priceE18, percent);
    }
  };

  return (
    <aside className={`devpanel ${open ? 'open' : ''}`}>
      <button className="devpanel-toggle" onClick={() => setOpen((o) => !o)}>
        {open ? 'Close demo controls' : 'Demo controls'}
      </button>
      {open && (
        <div className="devpanel-body">
          <p className="muted small">
            {deployment.local ? 'Local chain only.' : 'Testnet with mock stocks: prices are shared by everyone using this demo.'}{' '}
            Move mock stock prices to see profit, loss and creator fees.
          </p>
          <div className="row gap">
            <button className="btn small" disabled={busy} onClick={() => moveAll(10)}>All +10%</button>
            <button className="btn small" disabled={busy} onClick={() => moveAll(-10)}>All −10%</button>
            <button
              className="btn small ghost"
              disabled={busy || !wallet.account}
              onClick={() =>
                send('Mint 10,000 test USDC', {
                  address: deployment.usdc,
                  abi: mockErc20Abi,
                  functionName: 'mint',
                  args: [wallet.account, 10_000n * 10n ** 6n],
                })
              }
            >
              Get 10,000 USDC
            </button>
          </div>
          <table className="table compact">
            <tbody>
              {deployment.stocks.map((s) => {
                const info = tokenOf(tokens.data, s.token);
                if (!info) return null;
                return (
                  <tr key={s.token}>
                    <td>{s.symbol}</td>
                    <td className="num">${(Number(info.priceE18 / 10n ** 14n) / 1e4).toFixed(2)}</td>
                    <td className="num">
                      <button className="chip" disabled={busy} onClick={() => move(s.symbol, s.feed, info.priceE18, -10)}>−10%</button>
                      <button className="chip" disabled={busy} onClick={() => move(s.symbol, s.feed, info.priceE18, 10)}>+10%</button>
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
    </aside>
  );
}
