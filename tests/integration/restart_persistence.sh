#!/usr/bin/env bash
# TEST-012
set -euo pipefail
export LC_ALL=C

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root"
# shellcheck source=scripts/lib/common.sh
source scripts/lib/common.sh
caller_model="${MODEL-}"
load_env
if [[ -n "$caller_model" ]]; then
  MODEL="$caller_model"
fi
mkdir -p artifacts/P06
[[ -x scripts/restart-private.sh ]] || { printf 'private restart implementation is unavailable\n' >&2; exit 1; }

: "${CPAMP_ADMIN_KEY:?CPAMP_ADMIN_KEY is required in .env}"
admin_key="$CPAMP_ADMIN_KEY"
auth_before="$(python3 tests/integration/restart_manifest.py)"
events_before="$(curl -fsS -H "Authorization: Bearer $admin_key" http://127.0.0.1:18317/status | jq '.events')"
connector_before="$(docker compose --profile public ps --status running -q cloudflared)"
[[ -n "$connector_before" ]]

python3 tests/integration/management_v8.py | jq -e '.inFlight == 0' >/dev/null
bash scripts/restart-private.sh
# The process intentionally refuses new Codex calls for the first window.
# Include the wait in EVAL-006 recovery time. Never replay a test request.
ready_after=$(( $(date -d "$(docker inspect --format '{{.State.StartedAt}}' "$(docker compose ps -q cli-proxy-api)")" +%s) + 63 ))
now=$(date +%s)
if (( ready_after > now )); then
  sleep "$(( ready_after - now ))"
fi

auth_after="$(python3 tests/integration/restart_manifest.py "$auth_before")"
events_after_restart="$(curl -fsS -H "Authorization: Bearer $admin_key" http://127.0.0.1:18317/status | jq '.events')"
connector_after="$(docker compose --profile public ps --status running -q cloudflared)"

[[ "$connector_after" == "$connector_before" ]]
(( events_after_restart >= events_before ))

ARTIFACT_PATH=artifacts/P06/TEST-012-post-restart-collection.json \
  CORRELATION_ID="test012-$(date -u +%Y%m%dT%H%M%SZ)-$$" \
  bash tests/integration/cpamp_collection.sh

events_final="$(curl -fsS -H "Authorization: Bearer $admin_key" http://127.0.0.1:18317/status | jq '.events')"
(( events_final > events_after_restart ))

jq -n \
  --arg auth_manifest_sha256 "$(jq -r .raw <<<"$auth_after")" \
  --arg previous_manifest_sha256 "$(jq -r .raw <<<"$auth_before")" \
  --arg credential_manifest_sha256 "$(jq -r .stable <<<"$auth_after")" \
  --arg connector_id "$connector_after" \
  --argjson events_before "$events_before" \
  --argjson events_after_restart "$events_after_restart" \
  --argjson events_final "$events_final" \
  '{test:"TEST-012",status:"pass",auth_manifest_sha256:$auth_manifest_sha256,previous_manifest_sha256:$previous_manifest_sha256,credential_manifest_sha256:$credential_manifest_sha256,public_connector_unchanged:true,connector_id:$connector_id,events_before:$events_before,events_after_restart:$events_after_restart,events_final:$events_final,post_restart_collection:true}' \
  >artifacts/P06/TEST-012-green.json

printf 'service restart persistence: ok\n'
