// Page shell and routes.
import { Route, Routes } from 'react-router-dom';
import { DevPanel } from './components/DevPanel';
import { Header } from './components/Header';
import { BasketPage } from './pages/BasketPage';
import { Create } from './pages/Create';
import { Explore } from './pages/Explore';
import { Portfolio } from './pages/Portfolio';

export function App() {
  return (
    <>
      <Header />
      <main>
        <Routes>
          <Route path="/" element={<Explore />} />
          <Route path="/basket/:address" element={<BasketPage />} />
          <Route path="/create" element={<Create />} />
          <Route path="/portfolio" element={<Portfolio />} />
        </Routes>
      </main>
      <footer className="footer">
        Basecase is experimental, unaudited software. Tokenized stocks are available only in
        eligible jurisdictions outside the US. Nothing here is investment advice.
      </footer>
      <DevPanel />
    </>
  );
}
