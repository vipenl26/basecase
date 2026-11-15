#!/usr/bin/env bash
# One command to run the whole Basecase demo locally:
#   1. start a local chain (Anvil) on port 8546, unless one is already running there
#   2. deploy the protocol with mock stocks and sample baskets, unless already deployed
#   3. serve the web app at http://localhost:5180
#
# Usage:   ./scripts/dev.sh
# Options: ANVIL_PORT=9000 ./scripts/dev.sh    use another port for the chain
#          NO_WEB=1 ./scripts/dev.sh           chain + deploy only, then keep the chain running
#
# Port 8546 (not Anvil's default 8545) is used so this does not collide with another local chain.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT="${ANVIL_PORT:-8546}"
RPC="http://127.0.0.1:${PORT}"
DEPLOYMENT="$ROOT/contracts/deployments/31337.json"

# Find the tools even in shells where Foundry and nvm are not on PATH.
export PATH="$HOME/.foundry/bin:$PATH"
if ! command -v node >/dev/null 2>&1 && [ -s "$HOME/.nvm/nvm.sh" ]; then
  # shellcheck disable=SC1091
  . "$HOME/.nvm/nvm.sh" >/dev/null
fi
for tool in forge anvil cast node npm; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Missing '$tool'. See docs/DEPLOYMENT.md for prerequisites." >&2; exit 1; }
done

chain_up() { cast block-number --rpc-url "$RPC" >/dev/null 2>&1; }

ANVIL_PID=""
cleanup() { if [ -n "$ANVIL_PID" ]; then kill "$ANVIL_PID" 2>/dev/null || true; fi; }
trap cleanup EXIT

if chain_up; then
  echo "Using the chain already running at $RPC"
else
  echo "Starting Anvil at $RPC"
  anvil --port "$PORT" --chain-id 31337 --silent &
  ANVIL_PID=$!
  for _ in $(seq 1 50); do chain_up && break; sleep 0.1; done
  chain_up || { echo "Anvil did not start on port $PORT" >&2; exit 1; }
fi

# Deploy unless this chain already has the factory from a previous run.
deployed=false
if [ -f "$DEPLOYMENT" ]; then
  factory="$(sed -n 's/.*"factory": *"\(0x[0-9a-fA-F]*\)".*/\1/p' "$DEPLOYMENT")"
  if [ -n "$factory" ] && [ "$(cast code "$factory" --rpc-url "$RPC" 2>/dev/null)" != "0x" ]; then
    deployed=true
  fi
fi
if $deployed; then
  echo "Contracts already deployed on this chain"
else
  echo "Deploying contracts, mock stocks and sample baskets"
  (cd "$ROOT/contracts" && forge script script/DeployLocal.s.sol --rpc-url "$RPC" --broadcast >/dev/null)
  echo "Deployed. Addresses: contracts/deployments/31337.json"
fi

if [ "${NO_WEB:-}" = "1" ]; then
  echo "Chain is ready at $RPC. Press Ctrl+C to stop."
  if [ -n "$ANVIL_PID" ]; then wait "$ANVIL_PID"; fi
  exit 0
fi

cd "$ROOT/web"
[ -d node_modules ] || npm install
echo "Starting the web app at http://localhost:5180"
VITE_RPC_URL="$RPC" npm run dev
