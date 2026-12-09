// Top bar: navigation plus the wallet control.
import { useState } from 'react';
import { NavLink } from 'react-router-dom';
import { chain, deployment } from '../config';
import { useUsdcBalance } from '../lib/data';
import { shortAddress, usd } from '../lib/format';
import { useWallet } from '../lib/wallet';

export function Header() {
  const wallet = useWallet();
  const balance = useUsdcBalance(wallet.account);
  const [open, setOpen] = useState(false);

  return (
    <header className="topbar">
      <NavLink to="/" className="brand">
        <span className="brand-mark">◧</span> Basecase
      </NavLink>
      <nav>
        <NavLink to="/" end>Explore</NavLink>
        <NavLink to="/create">Launch</NavLink>
        <NavLink to="/portfolio">Portfolio</NavLink>
      </nav>
      <div className="wallet">
        <span className="chain-pill" title={`Chain ID ${chain.id}`}>
          {deployment.local ? 'Local demo' : deployment.mock ? `${chain.name} · mock stocks` : chain.name}
        </span>
        {wallet.account ? (
          <button className="btn ghost" onClick={() => setOpen((o) => !o)}>
            {wallet.label ?? shortAddress(wallet.account)}
            {balance.data !== undefined && <span className="muted"> · {usd(balance.data)}</span>}
          </button>
        ) : (
          <button className="btn" onClick={() => setOpen((o) => !o)}>Connect</button>
        )}
        {open && (
          <div className="menu" onMouseLeave={() => setOpen(false)}>
            {wallet.account && <div className="menu-note">{wallet.account}</div>}
            {wallet.personas.length > 0 && <div className="menu-title">Demo accounts</div>}
            {wallet.personas.map((p, i) => (
              <button
                key={p.address}
                className={p.address === wallet.account ? 'active' : ''}
                onClick={() => { wallet.connectDev(i); setOpen(false); }}
              >
                {p.label} <span className="muted">{shortAddress(p.address)}</span>
              </button>
            ))}
            {wallet.hasInjected && (
              <button onClick={() => { wallet.connectInjected().catch((e) => alert(e.message)); setOpen(false); }}>
                Browser wallet
              </button>
            )}
            {!wallet.hasInjected && wallet.personas.length === 0 && (
              <div className="menu-note">No browser wallet detected. Install one to connect.</div>
            )}
            {wallet.account && (
              <button onClick={() => { wallet.disconnect(); setOpen(false); }}>Disconnect</button>
            )}
          </div>
        )}
      </div>
    </header>
  );
}
