#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
umask 077

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  cat <<'EOF'
Usage: bash scripts/cpamp-cleanup-derived.sh

Safely runs CPA Manager Plus offline derived database maintenance
(`cleanup-derived --db-path /data/usage.sqlite`) during a brief stop of
`cpa-manager-plus` while keeping `cli-proxy-api` online, then restarts
`cpa-manager-plus` and verifies `databaseMaintenance.required == false`.
EOF
  exit 0
fi

if (( $# > 0 )); then
  printf 'unexpected argument: %s\n' "$1" >&2
  exit 1
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
# shellcheck source=scripts/lib/common.sh
source scripts/lib/common.sh
load_env

: "${CPAMP_BASE_URL:=http://127.0.0.1:18317}"
: "${CPAMP_ADMIN_KEY:?CPAMP_ADMIN_KEY is required in .env}"
[[ -f state/cpamp/data/usage.sqlite ]] || { printf 'CPAMP usage database is unavailable: state/cpamp/data/usage.sqlite\n' >&2; exit 1; }

admin_key="$CPAMP_ADMIN_KEY"
cpamp_stopped=0

restart_cpamp() {
  if (( cpamp_stopped == 1 )); then
    docker compose up -d cpa-manager-plus >&2
    timeout 90 bash -c 'until curl -fsS "$1/health" 2>/dev/null | jq -e ".ok == true" >/dev/null; do sleep 1; done' _ "$CPAMP_BASE_URL"
    cpamp_stopped=0
  fi
}

trap 'restart_cpamp || true' EXIT

docker compose stop cpa-manager-plus >&2
cpamp_stopped=1

docker compose run --rm --no-deps -T cpa-manager-plus cleanup-derived --db-path /data/usage.sqlite

restart_cpamp

status_json="$(printf 'Authorization: Bearer %s\n' "$admin_key" | curl -qfsS --max-time 15 -H @- "$CPAMP_BASE_URL/status")"
jq -e '
  .collector.collector == "running" and
  (.collector.lastError // "") == "" and
  (.databaseMaintenance.required // false) == false and
  (.databaseMaintenance.performanceDegraded // false) == false and
  (.databaseMaintenance.deferredIndexes // 0) == 0
' <<<"$status_json" >/dev/null || {
  printf 'CPAMP status still reports unhealthy collector or pending database maintenance\n' >&2
  exit 1
}

jq -c '{
  events: .events,
  collector: .collector.collector,
  deadLetters: .deadLetters,
  databaseMaintenance: .databaseMaintenance
}' <<<"$status_json"
