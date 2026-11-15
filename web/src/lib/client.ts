// The read-only connection to the chain. `batch: true` folds the many small reads a page makes
// into a single JSON-RPC request, so no Multicall contract is needed (Anvil has none).
import { createPublicClient, http } from 'viem';
import { chain, rpcUrl } from '../config';

export const publicClient = createPublicClient({
  chain,
  transport: http(rpcUrl, { batch: { wait: 10 } }),
});
