import React from 'react';
import ReactDOM from 'react-dom/client';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { BrowserRouter } from 'react-router-dom';
import { App } from './App';
import { TxProvider } from './lib/tx';
import { WalletProvider } from './lib/wallet';
import './styles.css';

// Provider order matters: transactions need the wallet and the query cache.
const queryClient = new QueryClient({ defaultOptions: { queries: { staleTime: 4_000, retry: 1 } } });

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    <QueryClientProvider client={queryClient}>
      <WalletProvider>
        <TxProvider>
          <BrowserRouter>
            <App />
          </BrowserRouter>
        </TxProvider>
      </WalletProvider>
    </QueryClientProvider>
  </React.StrictMode>,
);
