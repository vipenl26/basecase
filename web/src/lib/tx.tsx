// Sending transactions, with status toasts.
//
// Every write goes through `send`, which:
//   1. simulates the call first, so a revert is reported with its real reason and costs no gas;
//   2. submits it with the connected wallet;
//   3. waits for the receipt;
//   4. refreshes every on-chain query, so the whole UI reflects the new state.
import { createContext, useCallback, useContext, useMemo, useState, type ReactNode } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { BaseError, ContractFunctionRevertedError, type Abi, type Address, type TransactionReceipt } from 'viem';
import { basketFactoryAbi, basketVaultAbi, mockDexAbi, oracleRegistryAbi } from '../abi';
import { chain } from '../config';
import { publicClient } from './client';
import { useWallet } from './wallet';

export type Call = { address: Address; abi: Abi; functionName: string; args?: readonly unknown[] };

type Toast = { id: number; title: string; status: 'pending' | 'success' | 'error'; detail?: string };

type TxContext = {
  toasts: Toast[];
  /** true while any transaction is in flight; buttons use it to disable themselves */
  busy: boolean;
  /** Returns the receipt, or null if the transaction failed (the failure is already shown as a toast). */
  send: (title: string, call: Call) => Promise<TransactionReceipt | null>;
  dismiss: (id: number) => void;
};

const Ctx = createContext<TxContext | null>(null);

// A revert can originate in any contract the call touches (the vault calls the oracle and the
// DEX), so decode against every custom error we know, not just the target contract's.
const KNOWN_ERRORS = [basketVaultAbi, basketFactoryAbi, oracleRegistryAbi, mockDexAbi].flatMap((abi) =>
  (abi as Abi).filter((item) => item.type === 'error'),
);

// Plain-language versions of the reverts a user can actually hit.
const FRIENDLY: Record<string, string> = {
  InsufficientOutput: 'The price moved past your slippage limit. Try again or raise the tolerance.',
  MaxBaseInExceeded: 'This would cost more than your limit. Raise the amount or the slippage tolerance.',
  CooldownActive: 'This basket was rebalanced recently. Wait for the cooldown to finish.',
  StalePrice: 'A price feed is stale (markets closed). Rebalancing is only possible with fresh prices.',
  OracleSlippageExceeded: 'A trade would execute too far from the oracle price, so the vault refused it.',
  NotCreator: 'Only the basket creator can do this.',
  NoSupply: 'Nobody holds this basket yet, so there is nothing to rebalance.',
  InvalidWeights: 'Weights must add up to exactly 100%.',
  FeeTooHigh: 'The performance fee is above the protocol maximum.',
  WeightTooSmall: 'One of the weights is too small to buy any of that token.',
  ERC20InsufficientBalance: 'Not enough balance.',
  ERC20InsufficientAllowance: 'Not enough allowance.',
};

function explain(err: unknown): string {
  if (err instanceof BaseError) {
    const revert = err.walk((e) => e instanceof ContractFunctionRevertedError) as ContractFunctionRevertedError | null;
    const name = revert?.data?.errorName;
    if (name && FRIENDLY[name]) return FRIENDLY[name];
    if (name === 'Error' && revert?.data?.args?.[0]) {
      const reason = String(revert.data.args[0]);
      if (reason.includes('excessive input')) return FRIENDLY.MaxBaseInExceeded;
      if (reason.includes('insufficient output')) return FRIENDLY.InsufficientOutput;
      return reason;
    }
    if (name) return `Reverted: ${name}`;
    return err.shortMessage;
  }
  return err instanceof Error ? err.message : String(err);
}

export function TxProvider({ children }: { children: ReactNode }) {
  const wallet = useWallet();
  const queryClient = useQueryClient();
  const [toasts, setToasts] = useState<Toast[]>([]);
  const [pending, setPending] = useState(0);

  const dismiss = useCallback((id: number) => setToasts((t) => t.filter((x) => x.id !== id)), []);

  const send = useCallback(
    async (title: string, call: Call): Promise<TransactionReceipt | null> => {
      const id = Date.now() + Math.random();
      const update = (patch: Partial<Toast>) =>
        setToasts((all) => all.map((t) => (t.id === id ? { ...t, ...patch } : t)));
      setToasts((all) => [...all, { id, title, status: 'pending', detail: 'Confirm in your wallet…' }]);
      setPending((n) => n + 1);
      try {
        if (!wallet.client || !wallet.account) throw new Error('Connect a wallet first');
        const { request } = await publicClient.simulateContract({
          account: wallet.account,
          address: call.address,
          abi: [...call.abi, ...KNOWN_ERRORS] as Abi,
          functionName: call.functionName,
          args: call.args as unknown[],
        });
        // eslint-disable-next-line @typescript-eslint/no-explicit-any
        const hash = await wallet.client.writeContract({ ...(request as any), chain, account: wallet.client.account ?? wallet.account });
        update({ detail: 'Waiting for confirmation…' });
        const receipt = await publicClient.waitForTransactionReceipt({ hash });
        if (receipt.status !== 'success') throw new Error('Transaction reverted on-chain');
        update({ status: 'success', detail: `Confirmed in block ${receipt.blockNumber}` });
        setTimeout(() => dismiss(id), 5_000);
        await queryClient.invalidateQueries();
        return receipt;
      } catch (err) {
        update({ status: 'error', detail: explain(err) });
        setTimeout(() => dismiss(id), 12_000);
        return null;
      } finally {
        setPending((n) => n - 1);
      }
    },
    [wallet.client, wallet.account, queryClient, dismiss],
  );

  const value = useMemo(() => ({ toasts, busy: pending > 0, send, dismiss }), [toasts, pending, send, dismiss]);
  return (
    <Ctx.Provider value={value}>
      {children}
      <div className="toasts" role="status" aria-live="polite">
        {toasts.map((t) => (
          <div key={t.id} className={`toast toast-${t.status}`} onClick={() => dismiss(t.id)}>
            <strong>{t.title}</strong>
            {t.detail && <span>{t.detail}</span>}
          </div>
        ))}
      </div>
    </Ctx.Provider>
  );
}

export function useTx(): TxContext {
  const ctx = useContext(Ctx);
  if (!ctx) throw new Error('useTx must be used inside <TxProvider>');
  return ctx;
}
