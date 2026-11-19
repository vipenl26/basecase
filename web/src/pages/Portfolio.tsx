// The connected account's view: baskets they hold, and baskets they created.
import { useQueries } from '@tanstack/react-query';
import { Link } from 'react-router-dom';
import { Card, Empty, Stat, toneOf } from '../components/ui';
import { fetchPosition, useBaskets } from '../lib/data';
import { amount, feeSummary, pct, SHARE_DECIMALS, usd } from '../lib/format';
import { useWallet } from '../lib/wallet';

export function Portfolio() {
  const wallet = useWallet();
  const baskets = useBaskets();
  const list = baskets.data ?? [];

  const positions = useQueries({
    queries: list.map((b) => ({
      queryKey: ['position', b.address, wallet.account],
      queryFn: () => fetchPosition(b.address, wallet.account!),
      enabled: !!wallet.account,
      refetchInterval: 8_000,
    })),
  });

  if (!wallet.account) return <Empty>Connect a wallet to see your portfolio.</Empty>;
  if (baskets.isLoading) return <Empty>Loading…</Empty>;

  const held = list
    .map((basket, i) => ({ basket, position: positions[i]?.data }))
    .filter((x) => x.position && x.position.shares > 0n);
  const created = list.filter((b) => b.creator.toLowerCase() === wallet.account!.toLowerCase());

  const paid = held.reduce((s, x) => s + x.position!.basis, 0n);
  const worth = held.reduce((s, x) => s + x.position!.value, 0n);
  const pnl = worth - paid;
  const earned = created.reduce((s, b) => s + b.lifetimeCreatorFees, 0n);

  return (
    <>
      <h1>Portfolio</h1>
      <div className="stats">
        <Stat label="Invested" value={usd(paid)} />
        <Stat label="Worth now" value={usd(worth)} />
        <Stat
          label="Profit / loss"
          value={usd(pnl, { sign: true })}
          tone={toneOf(pnl)}
          hint={paid > 0n ? pct(Number(pnl) / Number(paid), { sign: true }) : undefined}
        />
        <Stat label="Earned as creator" value={usd(earned)} hint={`${created.length} basket${created.length === 1 ? '' : 's'}`} />
      </div>

      <Card title="Baskets you hold">
        {held.length === 0 ? (
          <Empty>You have not invested in any basket yet. <Link to="/">Explore baskets</Link>.</Empty>
        ) : (
          <table className="table">
            <thead>
              <tr>
                <th>Basket</th>
                <th className="num">Shares</th>
                <th className="num">You paid</th>
                <th className="num">Worth now</th>
                <th className="num">Profit / loss</th>
                <th className="num">Creator share if you exit</th>
              </tr>
            </thead>
            <tbody>
              {held.map(({ basket, position }) => {
                const p = position!;
                const d = p.value - p.basis;
                return (
                  <tr key={basket.address}>
                    <td><Link to={`/basket/${basket.address}`}><strong>{basket.name}</strong></Link></td>
                    <td className="num">{amount(p.shares, SHARE_DECIMALS)}</td>
                    <td className="num">{usd(p.basis)}</td>
                    <td className="num">{usd(p.value)}</td>
                    <td className={`num ${toneOf(d) ?? ''}`}>{usd(d, { sign: true })}</td>
                    <td className="num">{usd(p.feeIfExited)}</td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        )}
      </Card>

      <Card title="Baskets you created">
        {created.length === 0 ? (
          <Empty>You have not created a basket. <Link to="/create">Create one</Link>.</Empty>
        ) : (
          <table className="table">
            <thead>
              <tr>
                <th>Basket</th>
                <th className="num">Share price</th>
                <th className="num">Invested by others and you</th>
                <th className="num">Fees</th>
                <th className="num">Earned to date</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {created.map((b) => (
                <tr key={b.address}>
                  <td><Link to={`/basket/${b.address}`}><strong>{b.name}</strong></Link></td>
                  <td className="num">{usd(b.navPerShare)}</td>
                  <td className="num">{usd(b.totalValue)}</td>
                  <td className="num">{feeSummary(b.managementFeeBps, b.performanceFeeBps)}</td>
                  <td className="num">{usd(b.lifetimeCreatorFees)}</td>
                  <td className="num"><Link to={`/basket/${b.address}`} className="chip">Manage</Link></td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </Card>
    </>
  );
}
