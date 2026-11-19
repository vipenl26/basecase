// Dry-runs the whole Basecase mainnet path against LIVE Base state, without sending a
// transaction or needing a funded key.
//
// Why this exists: Coinbase tokenized stocks are chain-native precompiles, so a Foundry fork
// cannot execute them. A real Base node can. `eth_simulateV1` asks such a node to execute a
// sequence of transactions on top of the latest block and report what would happen, then
// throws the result away. Nothing is broadcast and nothing is spent.
//
// What it simulates, from a made-up account given simulated ETH and USDC:
//   1. deploy OracleRegistry and register every feed in contracts/config/base-mainnet.json
//   2. deploy SlipstreamAdapter and set a route for every stock
//   3. deploy BasketFactory and create one basket holding all configured stocks equally
//   4. deposit USDC for shares (real swaps in the real Aerodrome pools)
//   5. redeem some shares back to USDC
//   6. redeem some shares in kind (the stocks themselves leave the vault)
//   7. rebalance one holding into another (stock -> USDC -> stock)
//
// Usage (from ./web):   npm run simulate:base
// Options (env):        BASE_RPC_URL   RPC that supports eth_simulateV1 (default mainnet.base.org)
//                       SHARES         basket shares to buy, each worth about 100 USDC (default 10)
//                       MAX_STALENESS  oracle staleness limit in seconds, instead of the config's.
//                                      Set it to 604800 to exercise the rebalance path at a
//                                      weekend, when the real limit would (correctly) block it.
//
// Requires `forge build` to have run in ../contracts.
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  createPublicClient,
  encodeAbiParameters,
  encodeDeployData,
  erc20Abi,
  formatUnits,
  getContractAddress,
  http,
  keccak256,
  maxUint256,
  parseEther,
  parseUnits,
  toHex,
} from 'viem';
import { base } from 'viem/chains';

const web = join(dirname(fileURLToPath(import.meta.url)), '..');
const contracts = join(web, '..', 'contracts');
const artifact = (name) => {
  const { abi, bytecode } = JSON.parse(readFileSync(join(contracts, 'out', `${name}.sol`, `${name}.json`), 'utf8'));
  return { abi, bytecode: bytecode.object };
};
const cfg = JSON.parse(readFileSync(join(contracts, 'config', 'base-mainnet.json'), 'utf8'));

const Oracle = artifact('OracleRegistry');
const Adapter = artifact('SlipstreamAdapter');
const Factory = artifact('BasketFactory');
const Vault = artifact('BasketVault');
// Errors bubble up from nested contracts, so every call is decoded against all of them.
const errors = [Oracle, Adapter, Factory, Vault].flatMap((a) => a.abi.filter((x) => x.type === 'error'));
const withErrors = (abi) => [...abi, ...errors];

const rpcUrl = process.env.BASE_RPC_URL ?? 'https://mainnet.base.org';
const client = createPublicClient({ chain: base, transport: http(rpcUrl, { timeout: 60_000 }) });

// A made-up account. It exists only inside the simulation.
const SIM = '0x00000000000000000000000000000000ba5eca5e';
const shares = BigInt(process.env.SHARES ?? '10');
const maxStaleness = Number(process.env.MAX_STALENESS ?? cfg.maxStalenessSeconds);
const SHARE = 10n ** 18n;
const usd = (v) => Number(formatUnits(v, 6)).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const qty = (v) => Number(formatUnits(v, 8)).toFixed(6);

// USDC on Base keeps balances in a mapping at storage slot 9. The simulation writes the
// account's balance there; step "usdc balance" below proves the slot is right.
const USDC_BALANCE_SLOT = 9n;
const funding = parseUnits('1000000', 6);
const balanceSlot = keccak256(encodeAbiParameters([{ type: 'address' }, { type: 'uint256' }], [SIM, USDC_BALANCE_SLOT]));

// ---- build the transaction list ---------------------------------------------------------------
let nonce = BigInt(await client.getTransactionCount({ address: SIM }));
if (nonce !== 0n) throw new Error(`${SIM} has been used on-chain; pick another simulation address`);
const calls = [];
const labels = [];
const call = (label, to, abi, functionName, args = []) => {
  calls.push({ from: SIM, to, abi: withErrors(abi), functionName, args });
  labels.push(label);
  nonce += 1n;
  return calls.length - 1;
};
const deploy = (label, art, args) => {
  const address = getContractAddress({ from: SIM, nonce });
  calls.push({ from: SIM, data: encodeDeployData({ abi: art.abi, bytecode: art.bytecode, args }) });
  labels.push(label);
  nonce += 1n;
  return address;
};

const stocks = cfg.stocks;
const tokens = stocks.map((s) => s.token);

const iFunded = call('usdc balance', cfg.usdc, erc20Abi, 'balanceOf', [SIM]);

const oracle = deploy('deploy OracleRegistry', Oracle, [SIM, cfg.usdc, maxStaleness]);
for (const s of stocks) call(`setFeed ${s.symbol}`, oracle, Oracle.abi, 'setFeed', [s.token, s.feed]);

const adapter = deploy('deploy SlipstreamAdapter', Adapter, [SIM, cfg.slipstreamRouter, cfg.usdc]);
for (const s of stocks) {
  call(`setTickSpacing ${s.symbol}`, adapter, Adapter.abi, 'setTickSpacing', [s.token, cfg.usdc, s.tickSpacing]);
}

const factory = deploy('deploy BasketFactory', Factory, [
  SIM,
  oracle,
  adapter,
  SIM,
  cfg.protocolFeeShareBps,
  cfg.rebalanceSlippageBps,
  cfg.rebalanceCooldownSeconds,
]);

// Equal weights; any rounding remainder goes to the first token so they sum to exactly 100%.
const weight = BigInt(Math.floor(10_000 / stocks.length));
const weights = stocks.map((_, i) => (i === 0 ? 10_000n - weight * BigInt(stocks.length - 1) : weight));
call('createBasket', factory, Factory.abi, 'createBasket', [
  'Simulated Basket',
  'SIMB',
  'Equal-weight basket used by the mainnet dry run.',
  tokens,
  weights,
  1000, // 10% of realised profit
  50, // 0.5% a year holding fee
]);
// A contract's first CREATE uses nonce 1.
const vault = getContractAddress({ from: factory, nonce: 1n });

const iIsBasket = call('factory.isBasket(vault)', factory, Factory.abi, 'isBasket', [vault]);
const iNav = call('navPerShare', vault, Vault.abi, 'navPerShare');
call('approve USDC', cfg.usdc, erc20Abi, 'approve', [vault, maxUint256]);

const budget = shares * parseUnits('115', 6); // 15% headroom over the 100 USDC issue price
const iDeposit = call(`deposit ${shares} shares`, vault, Vault.abi, 'deposit', [shares * SHARE, budget, SIM, []]);
const iHeld = stocks.map((s) => call(`vault holds ${s.symbol}`, s.token, erc20Abi, 'balanceOf', [vault]));
const iAdapterDust = call('adapter USDC left over', cfg.usdc, erc20Abi, 'balanceOf', [adapter]);

const cashShares = (shares * SHARE * 4n) / 10n;
const kindShares = (shares * SHARE * 3n) / 10n;
const iRedeem = call('redeem 40% for USDC', vault, Vault.abi, 'redeem', [cashShares, 0n, SIM, []]);
const iKind = call('redeem 30% in kind', vault, Vault.abi, 'redeemInKind', [kindShares, SIM]);
const iWallet = stocks.map((s) => call(`wallet holds ${s.symbol}`, s.token, erc20Abi, 'balanceOf', [SIM]));

// Rebalance: sell the whole first holding into the second. There is no direct stock/stock
// pool, so the adapter routes it through USDC. Needs a fresh oracle price, so this step is
// expected to fail with StalePrice when US markets are closed.
const iRebalance = call(`rebalance ${stocks[0].symbol} -> ${stocks[1].symbol}`, vault, Vault.abi, 'rebalance', [
  [{ tokenIn: tokens[0], tokenOut: tokens[1], amountIn: maxUint256, minAmountOut: 0n, data: '0x' }],
]);
const iAfter = call('composition after rebalance', vault, Vault.abi, 'getComposition');
const iSupply = call('shares outstanding', vault, erc20Abi, 'totalSupply');

// ---- run --------------------------------------------------------------------------------------
const [block] = await client.simulateBlocks({
  blocks: [
    {
      calls,
      stateOverrides: [
        { address: SIM, balance: parseEther('100') },
        { address: cfg.usdc, stateDiff: [{ slot: balanceSlot, value: toHex(funding, { size: 32 }) }] },
      ],
    },
  ],
});
const r = block.calls;

// ---- report -----------------------------------------------------------------------------------
const reason = (c) => {
  const decoded = c.error?.cause?.data;
  if (decoded?.errorName) return `${decoded.errorName}(${(decoded.args ?? []).join(', ')})`;
  return (c.error?.shortMessage ?? c.error?.message ?? 'reverted').split('\n')[0];
};
const ok = (i) => r[i].status === 'success';

console.log(`Simulated on Base block ${block.number} via ${new URL(rpcUrl).host}`);
console.log(`Block time ${new Date(Number(block.timestamp) * 1000).toISOString()} (UTC)`);
console.log(`Oracle staleness limit ${maxStaleness} s${maxStaleness === cfg.maxStalenessSeconds ? '' : ' (OVERRIDDEN for this run; config says ' + cfg.maxStalenessSeconds + ')'}\n`);

let failed = 0;
r.forEach((c, i) => {
  const expected = i === iRebalance || i === iAfter;
  if (c.status !== 'success' && !expected) failed += 1;
  const mark = c.status === 'success' ? 'ok  ' : expected ? 'note' : 'FAIL';
  const quiet = /^(setFeed|setTickSpacing|vault holds|wallet holds)/.test(labels[i]) && c.status === 'success';
  if (!quiet) console.log(`${mark} ${labels[i].padEnd(34)} gas ${String(c.gasUsed).padStart(9)}${c.status === 'success' ? '' : `  ${reason(c)}`}`);
});
console.log('');

if (!ok(iFunded) || r[iFunded].result !== funding) {
  console.log('The USDC balance override did not take effect; the storage slot may have changed.');
  process.exit(1);
}
console.log(`contracts      oracle ${oracle}\n               adapter ${adapter}\n               factory ${factory}\n               vault ${vault} (registered: ${ok(iIsBasket) ? r[iIsBasket].result : '?'})`);
if (ok(iNav)) console.log(`oracle NAV     ${usd(r[iNav].result)} USDC per share (at the last Chainlink answer)`);

if (ok(iDeposit)) {
  const spent = r[iDeposit].result;
  console.log(`\ndeposit        ${shares} shares cost ${usd(spent)} USDC = ${usd(spent / shares)} per share`);
  if (ok(iNav)) {
    const nav = r[iNav].result;
    const diffBps = Number(((spent / shares - nav) * 10_000n) / nav);
    console.log(`               ${diffBps >= 0 ? '+' : ''}${(diffBps / 100).toFixed(2)}% against oracle NAV (pool price, pool fees and price impact)`);
  }
  console.log('               the vault now holds:');
  stocks.forEach((s, k) => ok(iHeld[k]) && console.log(`                 ${s.symbol.padEnd(7)} ${qty(r[iHeld[k]].result)}`));
  if (ok(iAdapterDust)) console.log(`               USDC stranded in the adapter: ${usd(r[iAdapterDust].result)}`);
}
if (ok(iRedeem)) {
  const [baseOut, fee] = r[iRedeem].result;
  console.log(`\nredeem         ${formatUnits(cashShares, 18)} shares returned ${usd(baseOut)} USDC after a ${usd(fee)} USDC performance fee`);
}
if (ok(iKind)) {
  console.log(`\nin-kind redeem ${formatUnits(kindShares, 18)} shares; the wallet received:`);
  stocks.forEach((s, k) => ok(iWallet[k]) && console.log(`                 ${s.symbol.padEnd(7)} ${qty(r[iWallet[k]].result)}`));
}
console.log('');
if (ok(iRebalance) && ok(iAfter)) {
  const [toks, units] = r[iAfter].result;
  console.log(`rebalance      ${stocks[0].symbol} sold into ${stocks[1].symbol} through USDC. New recipe per share:`);
  toks.forEach((t, k) => {
    const s = stocks.find((x) => x.token.toLowerCase() === t.toLowerCase());
    console.log(`                 ${(s?.symbol ?? t).padEnd(7)} ${qty(units[k])}`);
  });
} else {
  console.log(`rebalance      did not execute: ${reason(r[iRebalance])}`);
  console.log('               StalePrice is expected when US markets are closed: rebalancing needs a fresh price.');
  console.log('               OracleSlippageExceeded means pool prices have drifted too far from the oracle.');
}
if (ok(iSupply)) console.log(`\nshares left    ${formatUnits(r[iSupply].result, 18)}`);

console.log(failed === 0 ? '\nAll required steps succeeded.' : `\n${failed} required step(s) FAILED.`);
process.exit(failed === 0 ? 0 : 1);
