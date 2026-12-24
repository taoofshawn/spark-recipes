#!/usr/bin/env bash
# health-probe.sh — read-only soak probe for the live lane (dev-tools, not promoted).
#
# Run ON the head node from this recipe's directory. Never starts, stops, restarts or edits
# anything on a node: it only reads state.
#
#   ./dev-tools/health-probe.sh
#
# Checks:
#   - the lane's container is running on each node in NODES
#   - :8000/health (engine) and :4000/health (model-name-proxy) return 200 on the head
#   - no crash/hang signature in any node's container log:
#       sparknet-mesh, "No available shared memory broadcast", NCCL WARN,
#       EngineDeadError, "TimeoutError: RPC call to execute_model"
#   - no kernel Xid beyond XID_BASELINE (default 1 per node — the 2026-12-23 17:40 set)
#
# Exit: 0 healthy · 1 unhealthy (a check failed) · 2 state unknown (a node was unreachable)
#
# Environment overrides: XID_BASELINE, ENGINE_HEALTH_URL, PROXY_HEALTH_URL.
set -uo pipefail

RECIPE=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=../site/lane.env
. "$RECIPE/site/lane.env"
# shellcheck source=../site/fabric/cluster.env
. "$RECIPE/site/fabric/cluster.env"

SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=8)
XID_BASELINE=${XID_BASELINE:-1}
ENGINE_HEALTH_URL=${ENGINE_HEALTH_URL:-http://127.0.0.1:${API_PORT:-8000}/health}
PROXY_HEALTH_URL=${PROXY_HEALTH_URL:-http://127.0.0.1:4000/health}
SIGNATURE_RE='sparknet-mesh|No available shared memory broadcast|NCCL WARN|EngineDeadError|TimeoutError: RPC call to execute model'

fail=0
unknown=0
bad()     { printf '[health] FAIL  %s\n' "$*" >&2; fail=1; }
unk()     { printf '[health] UNK   %s\n' "$*" >&2; unknown=1; }
ok()      { printf '[health] ok    %s\n' "$*"; }

host_for() {
  if [ "$1" = "$(hostname -s 2>/dev/null)" ]; then printf '%s' "$1"; else printf '%s.shawndo.intra' "$1"; fi
}

# ------------------------------------------------------------------ local HTTP health
for spec in "engine $ENGINE_HEALTH_URL" "proxy $PROXY_HEALTH_URL"; do
  label=${spec%% *}; url=${spec#* }
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$url" 2>/dev/null) || true
  [ -n "$code" ] || code="000"
  if [ "$code" = "200" ]; then ok "$label health 200 ($url)"; else bad "$label health HTTP $code ($url)"; fi
done

# ------------------------------------------------------------------ per-node checks
for node in ${NODES:-}; do
  host=$(host_for "$node")

  if ! ps=$(ssh "${SSH_OPTS[@]}" "$host" \
        "docker ps --format '{{.Names}} {{.Status}}' 2>/dev/null || sudo -n docker ps --format '{{.Names}} {{.Status}}' 2>/dev/null" \
        2>/dev/null); then
    unk "$node unreachable or docker unreadable"
    continue
  fi

  for ctn in ${CONTAINER_NAMES:-}; do
    line=$(printf '%s\n' "$ps" | tr -d '\r' | grep -F "$ctn " | head -n 1)
    if [ -n "$line" ]; then ok "$node $ctn: ${line#"$ctn "}"; else bad "$node $ctn not running"; fi
  done

  # Container log signatures (stdout+stderr merged on the remote side).
  for ctn in ${CONTAINER_NAMES:-}; do
    hits=$(ssh "${SSH_OPTS[@]}" "$host" \
      "docker logs $ctn 2>&1 | grep -E '$SIGNATURE_RE' | tail -n 5" 2>/dev/null) || hits=""
    if [ -n "$hits" ]; then
      bad "$node $ctn log signatures:"
      printf '%s\n' "$hits" | sed 's/^/               /' >&2
    else
      ok "$node $ctn log: no crash/hang signature"
    fi
  done

  # Kernel Xid count for the current boot vs the known baseline.
  xcount=$(ssh "${SSH_OPTS[@]}" "$host" \
    "journalctl -k -b --no-pager 2>/dev/null | grep -c 'Xid'" 2>/dev/null) || xcount=""
  xcount=$(printf '%s' "$xcount" | tr -dc '0-9')
  if [ -z "$xcount" ]; then
    unk "$node Xid count unavailable (journalctl)"
  elif [ "$xcount" -gt "$XID_BASELINE" ]; then
    bad "$node kernel Xid count $xcount (baseline $XID_BASELINE)"
  else
    ok "$node kernel Xid count $xcount (baseline $XID_BASELINE)"
  fi
done

if [ "$unknown" = 1 ]; then
  printf '[health] UNKNOWN — at least one node could not be checked\n' >&2
  exit 2
fi
if [ "$fail" = 1 ]; then
  printf '[health] UNHEALTHY\n' >&2
  exit 1
fi
printf '[health] HEALTHY\n'
exit 0
