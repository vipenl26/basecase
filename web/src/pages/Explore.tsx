// Home page: every basket on the protocol, read from the factory.
import { Link } from 'react-router-dom';
import { Empty, toneOf, WeightBar } from '../components/ui';
import { INITIAL_SHARE_PRICE } from '../config';
import { tokenOf, useBaskets, useTokens, type Basket, type TokenMap } from '../lib/data';
import { bps, colorAt, pct, shortAddress, toNumber, usd, USDC_DECIMALS } from '../lib/format';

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
        <span><em>Profit share</em>{bps(basket.performanceFeeBps)}</span>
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
          transaction, see every holding and every trade on-chain, and the creator is paid only a
          share of the profit you actually take home.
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
