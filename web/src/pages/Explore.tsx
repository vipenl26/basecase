// Home page: every basket on the protocol, read from the factory.
import { Link } from 'react-router-dom';
import { Empty, toneOf, WeightBar } from '../components/ui';
import { INITIAL_SHARE_PRICE } from '../config';
import { tokenOf, useBaskets, useTokens, type Basket, type TokenMap } from '../lib/data';
import { colorAt, feeSummary, pct, shortAddress, toNumber, usd, USDC_DECIMALS } from '../lib/format';

/** Return since launch: every basket starts at 100 USDC per share. */
export function sinceInception(basket: Basket): number {
  return toNumber(basket.navPerShare, USDC_DECIMALS) / INITIAL_SHARE_PRICE - 1;
}

function BasketCard({ basket, tokens }: { basket: Basket; tokens?: TokenMap }) {
  const ret = sinceInception(basket);
  return (
    <Link to={`/basket/${basket.address}`} className="card basket-card">
      <div className="basket-card-head">
        <div>
          <h3>{basket.name}</h3>
          <span className="muted small">{basket.symbol} · by {shortAddress(basket.creator)}</span>
        </div>
        <span className={`return ${toneOf(ret) ?? ''}`}>{pct(ret, { sign: true })}</span>
      </div>
      <p className="muted clamp">{basket.description || 'No description.'}</p>
      <WeightBar holdings={basket.holdings} tokens={tokens} />
      <div className="tags">
        {basket.holdings.map((h, i) => {
          const info = tokenOf(tokens, h.token);
          return (
            <span key={h.token} className="tag">
              <i style={{ background: info?.isBase ? '#94a3b8' : colorAt(i) }} />
              {info?.symbol ?? '…'} {(h.weight * 100).toFixed(0)}%
            </span>
          );
        })}
      </div>
      <div className="basket-card-foot">
        <span><em>Share price</em>{usd(basket.navPerShare)}</span>
        <span><em>Invested</em>{usd(basket.totalValue)}</span>
        <span>
          <em>Fees</em>
          {feeSummary(basket.managementFeeBps, basket.performanceFeeBps)}
          {basket.pendingManagementFeeAt > 0 && <span className="warn"> · rise announced</span>}
        </span>
      </div>
      <div className="muted small">
        Creator's own money in it: {basket.creatorStake.basis > 0n ? usd(basket.creatorStake.value) : 'none'}
      </div>
    </Link>
  );
}

export function Explore() {
  const baskets = useBaskets();
  const tokens = useTokens();

  return (
    <>
      <div className="hero">
        <h1>Stock baskets, built in the open.</h1>
        <p>
          Creators assemble baskets of tokenized stocks on Base. You buy the whole basket in one
          transaction, and see every holding, every trade, every fee and how much of their own money
          the creator has put in, all on-chain. Fees are set by the creator, shown up front and
          capped by the contract.
        </p>
        <Link to="/create" className="btn">Create a basket</Link>
      </div>
      {baskets.isLoading ? (
        <Empty>Loading baskets…</Empty>
      ) : baskets.error ? (
        <Empty>Could not reach the chain: {(baskets.error as Error).message}</Empty>
      ) : !baskets.data?.length ? (
        <Empty>No baskets yet. Be the first to create one.</Empty>
      ) : (
        <div className="grid">
          {[...baskets.data].reverse().map((b) => (
            <BasketCard key={b.address} basket={b} tokens={tokens.data} />
          ))}
        </div>
      )}
    </>
  );
}
