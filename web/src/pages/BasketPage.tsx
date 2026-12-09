// One basket: what it holds, how it has done, its fee terms, its full history,
// and the invest / redeem / manage controls.
import { useParams } from 'react-router-dom';
import { isAddress, type Address } from 'viem';
import { ActivityFeed } from '../components/ActivityFeed';
import { InvestPanel } from '../components/InvestPanel';
import { ManagePanel } from '../components/ManagePanel';
import { Card, Empty, Stat, TokenAvatar, toneOf, WeightBar } from '../components/ui';
import { tokenOf, useBasket, usePosition, useTokens } from '../lib/data';
import { amount, bps, dateTime, feeSummary, pct, SHARE_DECIMALS, shortAddress, toNumber, usd } from '../lib/format';
import { personaName, useWallet } from '../lib/wallet';
import { sinceInception } from './Explore';

export function BasketPage() {
  const { address } = useParams();
  const vault = address && isAddress(address) ? (address as Address) : undefined;
  const basket = useBasket(vault);
  const tokens = useTokens();
  const wallet = useWallet();
  const position = usePosition(vault, wallet.account);

  if (!vault) return <Empty>That is not a basket address.</Empty>;
  if (basket.isLoading) return <Empty>Loading basket…</Empty>;
  if (!basket.data) return <Empty>Basket not found on this chain.</Empty>;

  const b = basket.data;
  const ret = sinceInception(b);
  const isCreator = wallet.account?.toLowerCase() === b.creator.toLowerCase();
  const p = position.data;
  const pnl = p ? p.value - p.basis : 0n;
  const stake = b.creatorStake;
  const stakeShare = b.totalSupply > 0n ? Number((stake.shares * 1_000_000n) / b.totalSupply) / 1_000_000 : 0;
  const yearlyFee = (value: bigint) => (value * BigInt(b.managementFeeBps)) / 10_000n;

  return (
    <div className="basket-layout">
      <div className="basket-main">
        <div className="basket-title">
          <h1>{b.name}</h1>
          <span className="muted">
            ${b.symbol} · created by {personaName(wallet.personas, b.creator) ?? shortAddress(b.creator)}
            {isCreator ? ' (you)' : ''} on {dateTime(b.createdAt)}
            {wallet.client && wallet.label === undefined && (
              <>
                {' · '}
                <button
                  className="linkish"
                  onClick={() =>
                    wallet.client!
                      .watchAsset({ type: 'ERC20', options: { address: b.address, symbol: b.symbol, decimals: 18 } })
                      .catch(() => undefined)
                  }
                >
                  Add ${b.symbol} to wallet
                </button>
              </>
            )}
          </span>
          <p>{b.description}</p>
        </div>

        {b.pendingManagementFeeAt > 0 && (
          <div className="notice">
            The creator has announced a holding-fee rise from {bps(b.managementFeeBps)} to{' '}
            {bps(b.pendingManagementFeeBps)} a year, taking effect on {dateTime(b.pendingManagementFeeAt)}.
            You can redeem before then at the current fee.
          </div>
        )}

        <div className="stats">
          <Stat label="Share price" value={usd(b.navPerShare)} hint="started at $100.00" />
          <Stat label="Since launch" value={pct(ret, { sign: true })} tone={toneOf(ret)} />
          <Stat label="Invested" value={usd(b.totalValue)} hint={`${amount(b.totalSupply, SHARE_DECIMALS, 2)} shares`} />
          <Stat label="Fees" value={feeSummary(b.managementFeeBps, b.performanceFeeBps)} hint="set by the creator, capped by the contract" />
          <Stat
            label="Creator's own money"
            value={stake.basis > 0n ? usd(stake.value) : 'None'}
            hint={stake.basis > 0n ? `put in ${usd(stake.basis)} · owns ${pct(stakeShare)}` : 'the creator holds no shares'}
          />
        </div>

        <Card title={`What one $${b.symbol} holds`}>
          <WeightBar holdings={b.holdings} tokens={tokens.data} />
          <table className="table">
            <thead>
              <tr>
                <th>Token</th>
                <th className="num">Weight</th>
                <th className="num">Per share</th>
                <th className="num">Price</th>
                <th className="num">Vault holds</th>
              </tr>
            </thead>
            <tbody>
              {b.holdings.map((h) => {
                const info = tokenOf(tokens.data, h.token);
                return (
                  <tr key={h.token}>
                    <td>
                      <span className="row gap">
                        <TokenAvatar token={info} />
                        <span>
                          <strong>{info?.symbol ?? shortAddress(h.token)}</strong>
                          <span className="muted small block">{info?.name}</span>
                        </span>
                      </span>
                    </td>
                    <td className="num">{pct(h.weight)}</td>
                    <td className="num">{amount(h.units, info?.decimals ?? 18, 6)}</td>
                    <td className="num">{info ? `$${toNumber(info.priceE18, 18).toFixed(2)}` : '—'}</td>
                    <td className="num">{amount(h.balance, info?.decimals ?? 18, 4)}</td>
                  </tr>
                );
              })}
            </tbody>
          </table>
          <p className="muted small">
            ${b.symbol} is an ERC-20 token. Each one is backed by exactly the quantities above, held by
            the token's own contract at <code>{b.address}</code>. Buying mints new tokens; selling burns
            them and pays out the backing. The recipe changes only when the creator rebalances.
          </p>
        </Card>

        <Card title="Fees and terms">
          <div className="terms">
            <div>
              <strong>
                {b.managementFeeBps > 0 ? `${bps(b.managementFeeBps)} a year holding fee` : 'No holding fee'}
              </strong>
              <span className="muted small">
                Taken from the basket's holdings a little at a time, so about{' '}
                {usd(yearlyFee(100_000_000_000n))} a year on $1,000 invested. The creator can change it at any
                time up to 2% a year: cuts apply at once, rises only after 7 days' notice.
              </span>
            </div>
            <div>
              <strong>
                {b.performanceFeeBps > 0 ? `${bps(b.performanceFeeBps)} of your realised profit` : 'No profit share'}
              </strong>
              <span className="muted small">
                Charged only when you redeem above what you paid, measured after the holding fee. Fixed
                for good when the basket was created. No entry or exit fee.
              </span>
            </div>
            <div>
              <strong>{bps(b.protocolFeeShareBps)} of every fee goes to the protocol</strong>
              <span className="muted small">The rest goes to the creator.</span>
            </div>
            <div>
              <strong>Rebalances within {bps(b.rebalanceSlippageBps)} of oracle price</strong>
              <span className="muted small">
                At most once every {b.rebalanceCooldown >= 3600 ? `${b.rebalanceCooldown / 3600}h` : `${b.rebalanceCooldown}s`}.{' '}
                {b.rebalanceCount} so far{b.lastRebalanceAt ? `, last on ${dateTime(b.lastRebalanceAt)}` : ''}.
              </span>
            </div>
            <div>
              <strong>{usd(b.lifetimeCreatorFees)} paid to the creator so far</strong>
              <span className="muted small">
                From {usd(b.lifetimeDeposits)} invested and {usd(b.lifetimeRedemptions)} redeemed.
              </span>
            </div>
          </div>
        </Card>

        <ActivityFeed vault={b.address} tokens={tokens.data} />
      </div>

      <div className="basket-side">
        {p && p.shares > 0n && (
          <Card title="Your position">
            <div className="line"><span>Shares</span><span>{amount(p.shares, SHARE_DECIMALS)}</span></div>
            <div className="line"><span>You paid</span><span>{usd(p.basis)}</span></div>
            <div className="line"><span>Worth now</span><span>{usd(p.value)}</span></div>
            <div className="line">
              <span>Profit / loss</span>
              <span className={toneOf(pnl) ?? ''}>
                {usd(pnl, { sign: true })}
                {p.basis > 0n && ` (${pct(Number(pnl) / Number(p.basis), { sign: true })})`}
              </span>
            </div>
            <div className="line"><span>Creator share if you exit now</span><span>{usd(p.feeIfExited)}</span></div>
            {b.managementFeeBps > 0 && (
              <div className="line"><span>Holding fee at today's value</span><span>{usd(yearlyFee(p.value))} a year</span></div>
            )}
          </Card>
        )}
        <InvestPanel basket={b} />
        {isCreator && tokens.data && <ManagePanel basket={b} tokens={tokens.data} />}
      </div>
    </div>
  );
}
