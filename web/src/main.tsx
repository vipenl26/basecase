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
// The app may be served from a sub-path (GitHub Pages serves it at /<repo>/); see vite.config.ts.
const basename = import.meta.env.BASE_URL.replace(/\/+$/, '') || '/';

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    <QueryClientProvider client={queryClient}>
      <WalletProvider>
        <TxProvider>
          <BrowserRouter basename={basename}>
            <App />
          </BrowserRouter>
        </TxProvider>
      </WalletProvider>
    </QueryClientProvider>
  </React.StrictMode>,
);
