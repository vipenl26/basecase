// The read-only connection to the chain.
//
// A page makes many small reads (about 20 per basket, so 100+ on Explore). Two layers of batching
// keep that to a handful of requests:
//   - `batch.multicall` folds contract reads made in the same moment into Multicall3 calls, which
//     matters on the public Base RPCs: they allow 25 requests per second and count every call
//     inside a JSON-RPC batch. Base and Base Sepolia have Multicall3; on the local Anvil chain,
//     which has none, viem falls back to plain calls.
//   - the transport's `batch` sends whatever is left (multicalls, logs, blocks) as one JSON-RPC
//     request.
import { createPublicClient, http } from 'viem';
import { chain, rpcUrl } from '../config';

export const publicClient = createPublicClient({
  chain,
  batch: { multicall: { wait: 16 } },
  transport: http(rpcUrl, { batch: { wait: 10 } }),
});
