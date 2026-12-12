// Wallet connection, deliberately small: no wallet library, just viem.
//
// Two ways to connect:
//   - "injected": a browser wallet (MetaMask, Coinbase Wallet, ...) via window.ethereum.
//   - "dev": on the local Anvil demo only, one of Anvil's built-in test accounts, signed in the
//     page itself. This lets anyone try every role (creator, two investors, protocol owner)
//     without installing or configuring a wallet.
import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';
import { createWalletClient, custom, http, type Address, type WalletClient } from 'viem';
import { privateKeyToAccount } from 'viem/accounts';
import { chain, dataSuffix, deployment, rpcUrl } from '../config';

// Anvil's default accounts. These private keys are published in Foundry's documentation and are
// worthless on any real network. They are only offered when the deployment is marked `local`.
const DEV_PERSONAS = [
  { label: 'Creator', key: '0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d' },
  { label: 'Alice (investor)', key: '0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a' },
  { label: 'Bob (investor)', key: '0x7c852118294e51e653712a81e05800f419141751be58f605c371e15141b007a6' },
  { label: 'Protocol owner', key: '0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80' },
  // Fictional influencers who launched the two sample creator coins.
  { label: 'Lily King (creator)', key: '0x47e179ec197488593b187f80a00eb0da91f1b9d0b13f8733639f19c30a34926a' },
  { label: 'RealBull (creator)', key: '0x8b3a350cf5c34c9194ca85829a2df0ec3153be0318b5e2d3348e872092edffba' },
] as const;

export type Persona = { label: string; address: Address };

type WalletContext = {
  account?: Address;
  /** persona name for dev wallets, undefined for a browser wallet */
  label?: string;
  client?: WalletClient;
  /** test accounts available on the local demo (empty elsewhere) */
  personas: Persona[];
  hasInjected: boolean;
  connectDev: (index: number) => void;
  connectInjected: () => Promise<void>;
  disconnect: () => void;
};

const Ctx = createContext<WalletContext | null>(null);
const STORAGE_KEY = 'basecase.wallet';

// eslint-disable-next-line @typescript-eslint/no-explicit-any
const ethereum = (): any => (typeof window === 'undefined' ? undefined : (window as any).ethereum);

function remember(value: string | null) {
  try {
    if (value === null) localStorage.removeItem(STORAGE_KEY);
    else localStorage.setItem(STORAGE_KEY, value);
  } catch {
    // storage can be unavailable (private windows); the app works without it
  }
}

function recall(): string | null {
  try {
    return localStorage.getItem(STORAGE_KEY);
  } catch {
    return null;
  }
}

export function WalletProvider({ children }: { children: ReactNode }) {
  const [state, setState] = useState<{ account?: Address; label?: string; client?: WalletClient }>({});

  const personas = useMemo<Persona[]>(
    () => (deployment.local ? DEV_PERSONAS.map((p) => ({ label: p.label, address: privateKeyToAccount(p.key).address })) : []),
    [],
  );

  const connectDev = useCallback((index: number) => {
    if (!deployment.local) return;
    const persona = DEV_PERSONAS[index];
    const account = privateKeyToAccount(persona.key);
    const client = createWalletClient({ account, chain, transport: http(rpcUrl), dataSuffix });
    setState({ account: account.address, label: persona.label, client });
    remember(`dev:${index}`);
  }, []);

  const connectInjected = useCallback(async () => {
    const provider = ethereum();
    if (!provider) throw new Error('No browser wallet found');
    const probe = createWalletClient({ chain, transport: custom(provider) });
    const [account] = await probe.requestAddresses();
    try {
      await probe.switchChain({ id: chain.id });
    } catch {
      // The wallet does not know this chain yet: offer to add it.
      await probe.addChain({ chain });
    }
    setState({ account, client: createWalletClient({ account, chain, transport: custom(provider), dataSuffix }) });
    remember('injected');
  }, []);

  const disconnect = useCallback(() => {
    setState({});
    remember(null);
  }, []);

  // Restore the previous session; on the local demo, default to the first investor.
  useEffect(() => {
    const saved = recall();
    if (saved?.startsWith('dev:') && deployment.local) connectDev(Number(saved.slice(4)));
    else if (saved === 'injected' && ethereum()) connectInjected().catch(() => remember(null));
    else if (saved === null && deployment.local) connectDev(1);
  }, [connectDev, connectInjected]);

  // Follow account switches made inside the browser wallet.
  useEffect(() => {
    const provider = ethereum();
    if (!provider?.on || state.label !== undefined || !state.account) return;
    const onAccounts = (accounts: Address[]) => {
      if (accounts.length === 0) disconnect();
      else setState({ account: accounts[0], client: createWalletClient({ account: accounts[0], chain, transport: custom(provider), dataSuffix }) });
    };
    provider.on('accountsChanged', onAccounts);
    return () => provider.removeListener?.('accountsChanged', onAccounts);
  }, [state.account, state.label, disconnect]);

  const value = useMemo<WalletContext>(
    () => ({ ...state, personas, hasInjected: !!ethereum(), connectDev, connectInjected, disconnect }),
    [state, personas, connectDev, connectInjected, disconnect],
  );
  return <Ctx.Provider value={value}>{children}</Ctx.Provider>;
}

/** On the local demo, the persona behind an address ("Lily King"), for "created by" lines. */
export function personaName(personas: Persona[], address: string): string | undefined {
  const p = personas.find((x) => x.address.toLowerCase() === address.toLowerCase());
  return p?.label.split(' (')[0];
}

export function useWallet(): WalletContext {
  const ctx = useContext(Ctx);
  if (!ctx) throw new Error('useWallet must be used inside <WalletProvider>');
  return ctx;
}
