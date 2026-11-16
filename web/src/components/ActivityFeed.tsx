// The basket's public ledger: every deposit, redemption, trade and fee, straight from event logs.
import { tokenOf, useActivity, type Activity, type TokenMap } from '../lib/data';
import { ago, amount, dateTime, SHARE_DECIMALS, shortAddress, usd } from '../lib/format';
import { Card, Empty } from './ui';

function describe(a: Activity, tokens: TokenMap | undefined): { title: string; detail: string } {
  const sym = (address: string) => tokenOf(tokens, address)?.symbol ?? shortAddress(address);
  const dec = (address: string) => tokenOf(tokens, address)?.decimals ?? 18;
  const x = a.args;
  switch (a.kind) {
    case 'Deposited':
      return {
        title: `${shortAddress(x.receiver)} invested ${usd(x.baseSpent)}`,
        detail: `Minted ${amount(x.shares, SHARE_DECIMALS)} shares`,
      };
    case 'Redeemed': {
      const fee = (x.creatorFee as bigint) + (x.protocolFee as bigint);
      const gross = x.grossProceeds as bigint;
      const paid = x.costBasisRedeemed as bigint;
      const profit = gross > paid ? gross - paid : 0n;
      return {
        title: `${shortAddress(x.holder)} redeemed ${amount(x.shares, SHARE_DECIMALS)} shares for ${usd(x.netProceeds)}`,
        detail: fee > 0n
          ? `Profit ${usd(profit)} · creator earned ${usd(x.creatorFee)} · protocol ${usd(x.protocolFee)}`
          : 'No profit, so no fee was charged',
      };
    }
    case 'RedeemedInKind':
      return {
        title: `${shortAddress(x.holder)} withdrew ${amount(x.shares, SHARE_DECIMALS)} shares in kind`,
        detail: `Worth ${usd(x.oracleValue)} · fee withheld in tokens worth ${usd(x.feeValue)}`,
      };
    case 'TradeExecuted':
      return {
        title: `Rebalance trade: ${sym(x.tokenIn)} → ${sym(x.tokenOut)}`,
        detail: `Sold ${amount(x.amountIn, dec(x.tokenIn), 6)} ${sym(x.tokenIn)} (${usd(x.oracleValueIn)}) for ${amount(x.amountOut, dec(x.tokenOut), 6)} ${sym(x.tokenOut)} (${usd(x.oracleValueOut)})`,
      };
    case 'Rebalanced':
      return {
        title: x.rebalanceId === 0n ? 'Basket created' : `Rebalance #${x.rebalanceId} completed`,
        detail: `Now holds ${(x.tokens as string[]).map(sym).join(', ')}`,
      };
    case 'CreatorFeesClaimed':
      return {
        title: 'Creator claimed fees',
        detail: `${amount(x.amount, dec(x.token), 6)} ${sym(x.token)} to ${shortAddress(x.creator)}`,
      };
  }
}

export function ActivityFeed({ vault, tokens }: { vault: `0x${string}`; tokens: TokenMap | undefined }) {
  const activity = useActivity(vault);
  return (
    <Card title="Activity">
      {activity.isLoading ? (
        <Empty>Loading…</Empty>
      ) : activity.isError ? (
        <Empty>Could not read activity from the RPC.</Empty>
      ) : !activity.data?.items.length ? (
        <Empty>{activity.data?.partialFrom ? 'No recent activity.' : 'No activity yet.'}</Empty>
      ) : (
        <ul className="activity">
          {activity.data.items.map((a) => {
            const d = describe(a, tokens);
            return (
              <li key={`${a.txHash}-${a.logIndex}`}>
                <div>
                  <strong>{d.title}</strong>
                  <span className="muted small">{d.detail}</span>
                </div>
                <span className="muted small nowrap" title={`${dateTime(a.timestamp)} · tx ${a.txHash}`}>
                  {ago(a.timestamp)}
                </span>
              </li>
            );
          })}
        </ul>
      )}
      {activity.data?.partialFrom !== undefined && (
        <p className="muted small">
          Showing activity since block {activity.data.partialFrom.toString()}. This RPC limits log queries, so
          older history is not loaded here; it is all on the block explorer.
        </p>
      )}
    </Card>
  );
}
