// Small presentational building blocks shared by every page.
import { useState, type ReactNode } from 'react';
import type { Holding, TokenInfo, TokenMap } from '../lib/data';
import { tokenOf } from '../lib/data';
import { colorAt, colorFor, pct } from '../lib/format';

/** Token logo. Uses Coinbase's public icon endpoint and falls back to a coloured initial. */
export function TokenAvatar({ token, size = 24 }: { token?: TokenInfo; size?: number }) {
  const [failed, setFailed] = useState(false);
  const symbol = token?.symbol ?? '?';
  const style = { width: size, height: size, fontSize: size * 0.42 };
  if (!token || token.isBase || failed) {
    return (
      <span className="avatar" style={{ ...style, background: token?.isBase ? '#2775ca' : colorFor(symbol) }}>
        {token?.isBase ? '$' : symbol[0]}
      </span>
    );
  }
  return (
    <img
      className="avatar"
      style={style}
      alt=""
      loading="lazy"
      src={`https://api.coinbase.com/v1/tokenized-stocks/images/${encodeURIComponent(symbol)}`}
      onError={() => setFailed(true)}
    />
  );
}

/** One horizontal bar split by weight, the at-a-glance picture of a basket. */
export function WeightBar({ holdings, tokens }: { holdings: Holding[]; tokens?: TokenMap }) {
  return (
    <div className="weightbar" aria-hidden>
      {holdings.map((h, i) => {
        const info = tokenOf(tokens, h.token);
        return (
          <span
            key={h.token}
            title={`${info?.symbol ?? h.token} ${pct(h.weight)}`}
            style={{ width: `${h.weight * 100}%`, background: info?.isBase ? '#94a3b8' : colorAt(i) }}
          />
        );
      })}
    </div>
  );
}

export function Stat({ label, value, hint, tone }: { label: string; value: ReactNode; hint?: ReactNode; tone?: 'up' | 'down' }) {
  return (
    <div className="stat">
      <span className="stat-label">{label}</span>
      <span className={`stat-value ${tone ?? ''}`}>{value}</span>
      {hint && <span className="stat-hint">{hint}</span>}
    </div>
  );
}

export function Card({ title, action, children, className = '' }: { title?: ReactNode; action?: ReactNode; children: ReactNode; className?: string }) {
  return (
    <section className={`card ${className}`}>
      {(title || action) && (
        <header className="card-head">
          <h2>{title}</h2>
          {action}
        </header>
      )}
      {children}
    </section>
  );
}

export function Empty({ children }: { children: ReactNode }) {
  return <p className="empty">{children}</p>;
}

/** Green for gains, red for losses, neutral for zero. */
export function toneOf(n: number | bigint): 'up' | 'down' | undefined {
  // Fractions (returns) smaller than half a basis point display as 0.00%, so keep them neutral.
  if (typeof n === 'number' && Math.abs(n) < 0.00005) return undefined;
  return n > 0 ? 'up' : n < 0 ? 'down' : undefined;
}
