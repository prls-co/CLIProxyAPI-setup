#!/usr/bin/env bash
# TEST-005
set -euo pipefail
export LC_ALL=C

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root"
caller_model="${MODEL-}"
# shellcheck source=scripts/lib/common.sh
source scripts/lib/common.sh
source scripts/lib/sse.sh
load_env
if [[ -n "$caller_model" ]]; then
  MODEL="$caller_model"
fi

: "${CPA_LOCAL_BASE_URL:=http://127.0.0.1:8317}"
: "${MODEL:=gpt-6-astra}"
: "${CPA_API_KEY:?CPA_API_KEY is required in .env}"

docker compose up -d cli-proxy-api >/dev/null

ready=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 2 "$CPA_LOCAL_BASE_URL/healthz" >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 1
done
[[ "$ready" -eq 1 ]] || { printf 'CPA did not become healthy\n' >&2; exit 1; }

api_key="$CPA_API_KEY"
models="$(mktemp)"
stream="$(mktemp)"
request="$(mktemp)"
trap 'rm -f "$models" "$stream" "$request"' EXIT

printf 'Authorization: Bearer %s\n' "$api_key" |
  curl -qfsS --max-time 20 -H @- "$CPA_LOCAL_BASE_URL/v1/models" >"$models"
if ! jq -e --arg model "$MODEL" '.data | any(.id == $model)' "$models" >/dev/null; then
  printf 'required model is absent from CPA catalog: %s\n' "$MODEL" >&2
  exit 1
fi
if ! jq -e '.data | any(.id == "gpt-6-astra")' "$models" >/dev/null; then
  printf 'GPT-6 Astra is absent from CPA catalog\n' >&2
  exit 1
fi

codex_auth_count=0
claude_auth_count=0
antigravity_auth_count=0
while IFS= read -r auth_file; do
  mode="$(stat -c '%a' "$auth_file")"
  [[ "$mode" == 600 ]] || { printf 'OAuth auth file mode is %s, expected 600\n' "$mode" >&2; exit 1; }
  owner_uid="$(stat -c '%u' "$auth_file")"
  [[ "$owner_uid" == "$(id -u)" ]] || { printf 'OAuth auth file is not owned by the operator uid\n' >&2; exit 1; }
  auth_type="$(jq -r '.type // empty' "$auth_file")"
  case "$auth_type" in
    codex)
      jq -e '(.access_token | type == "string" and length > 0) and (.refresh_token | type == "string" and length > 0)' "$auth_file" >/dev/null
      codex_auth_count=$((codex_auth_count + 1))
      ;;
    claude)
      if jq -e '.disabled == true' "$auth_file" >/dev/null; then continue; fi
      jq -e '(.access_token | type == "string" and length > 0) and (.refresh_token | type == "string" and length > 0)' "$auth_file" >/dev/null
      claude_auth_count=$((claude_auth_count + 1))
      ;;
    antigravity)
      if jq -e '.disabled == true' "$auth_file" >/dev/null; then continue; fi
      jq -e '.prefix == "agy" and
        ([.access_token, .refresh_token, .project_id] | all(type == "string" and length > 0))' \
        "$auth_file" >/dev/null || { printf 'incomplete Antigravity OAuth state\n' >&2; exit 1; }
      antigravity_auth_count=$((antigravity_auth_count + 1))
      ;;
    *)
      printf 'unsupported OAuth auth type found in canonical auth directory\n' >&2
      exit 1
      ;;
  esac
done < <(find state/cpa/auths -maxdepth 1 -type f -name '*.json' | sort)
[[ "$codex_auth_count" -gt 0 ]] || { printf 'no usable Codex OAuth auth file\n' >&2; exit 1; }
if (( antigravity_auth_count > 0 )); then
  jq -e '[.data[] | select(.owned_by == "antigravity") | .id] |
    (index("agy/gemini-4-neon") != null and index("agy/gemini-4-carbon") != null)' "$models" >/dev/null ||
    { printf 'missing Neon or Carbon on the Antigravity route\n' >&2; exit 1; }
elif (( claude_auth_count == 0 )); then
  printf 'no usable Claude or Antigravity OAuth auth file\n' >&2
  exit 1
fi
if (( claude_auth_count > 0 )); then
  jq -e '.data | any(.id == "claude-sonnet-5")' "$models" >/dev/null ||
    { printf 'required Claude subscription model is absent from CPA catalog\n' >&2; exit 1; }
fi

for effort in low medium high xhigh max; do
  jq --arg model "$MODEL" --arg effort "$effort" \
    '.model = $model | .reasoning.effort = $effort' \
    tests/fixtures/responses/basic.json >"$request"
  printf 'Authorization: Bearer %s\n' "$api_key" |
    curl -qfsS -N --max-time 20 -H @- \
      -H 'Content-Type: application/json' \
      --data-binary @"$request" \
      "$CPA_LOCAL_BASE_URL/v1/responses" >"$stream"
  grep -q 'response.completed' "$stream"
  grep -q 'CPA_AUTH_READY' "$stream"
  sse_completed_event "$stream" | jq -e --arg effort "$effort" \
    '.response.status == "completed" and .response.reasoning.effort == $effort' >/dev/null
done

printf 'CPA auth and model readiness: ok\n'
