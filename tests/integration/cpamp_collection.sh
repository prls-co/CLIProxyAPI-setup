#!/usr/bin/env bash
# TEST-007
set -euo pipefail
export LC_ALL=C

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root"
caller_model="${MODEL-}"
caller_antigravity_model_set=0
if [[ "${ANTIGRAVITY_MODEL+x}" == x ]]; then
  caller_antigravity_model_set=1
  caller_antigravity_model="$ANTIGRAVITY_MODEL"
fi
# shellcheck source=scripts/lib/common.sh
source scripts/lib/common.sh
load_env
if [[ -n "$caller_model" ]]; then
  MODEL="$caller_model"
fi
if (( caller_antigravity_model_set == 1 )); then
  ANTIGRAVITY_MODEL="$caller_antigravity_model"
fi

: "${CPAMP_BASE_URL:=http://127.0.0.1:18317}"
: "${CPA_LOCAL_BASE_URL:=http://127.0.0.1:8317}"
: "${MODEL:=gpt-6-astra}"
: "${ARTIFACT_PATH:=artifacts/P04/TEST-007-green.json}"
: "${CORRELATION_ID:=test007-$(date -u +%Y%m%dT%H%M%SZ)-$$}"

: "${CPAMP_ADMIN_KEY:?CPAMP_ADMIN_KEY is required in .env}"
: "${CPA_API_KEY:?CPA_API_KEY is required in .env}"

mkdir -p "$(dirname "$ARTIFACT_PATH")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
admin_key="$CPAMP_ADMIN_KEY"
api_key="$CPA_API_KEY"

cpamp_get() {
  printf 'Authorization: Bearer %s\n' "$admin_key" |
    curl -qfsS --max-time 10 -H @- "$CPAMP_BASE_URL$1"
}

cpamp_post_json() {
  local path="$1" body_file="$2"
  printf 'Authorization: Bearer %s\n' "$admin_key" |
    curl -qfsS --max-time 15 -H @- \
      -H 'Content-Type: application/json' \
      --data-binary @"$body_file" \
      "$CPAMP_BASE_URL$path"
}

has_active_antigravity_auth() {
  local auth_file
  while IFS= read -r auth_file; do
    if [[ "$(jq -r '.type // empty' "$auth_file")" == "antigravity" ]] &&
      ! jq -e '.disabled == true' "$auth_file" >/dev/null; then
      return 0
    fi
  done < <(find state/cpa/auths -maxdepth 1 -type f -name '*.json' 2>/dev/null | sort)
  return 1
}

verify_model_collection() {
  local target_model="$1"
  local corr_id="$2"
  local expected_provider="$3"
  local out_file="$4"
  local work="$tmp/$(printf '%s' "$target_model" | tr '/:' '__')"
  mkdir -p "$work"

  cpamp_get /status >"$work/before.json"
  local baseline_events baseline_inserted started_ms
  baseline_events="$(jq -r '.events' "$work/before.json")"
  baseline_inserted="$(jq -r '.collector.totalInserted' "$work/before.json")"
  started_ms="$(( $(date +%s%N) / 1000000 ))"

  jq --arg model "$target_model" \
    '.model=$model | .input="Reply with exactly CPA_USAGE_READY. The client correlation tag is carried only in the request header."' \
    tests/fixtures/responses/basic.json >"$work/request.json"

  local request_id
  request_id="$(printf 'Authorization: Bearer %s\n' "$api_key" |
    curl -qfsS -N --max-time 25 -D - -o "$work/response.sse" \
      -H @- \
      -H 'Content-Type: application/json' \
      -H "X-Client-Request-Id: $corr_id" \
      --data-binary @"$work/request.json" \
      "$CPA_LOCAL_BASE_URL/v1/responses" | python3 tests/integration/usage_event.py --request-id)"
  grep -q 'response.completed' "$work/response.sse"

  # Other requests may be collected before ours. Wait for both the collector
  # counters and this exact UUID within the original deadline.
  local deadline=$((SECONDS + 30))
  : >"$work/event.json"
  while (( SECONDS < deadline )); do
    cpamp_get /status >"$work/after.json"
    if jq -e \
      --argjson events "$baseline_events" \
      --argjson inserted "$baseline_inserted" \
      '.events > $events and .collector.totalInserted > $inserted and .collector.lastConsumedAt > 0 and .collector.lastInsertedAt > 0 and (.collector.lastError // "") == ""' \
      "$work/after.json" >/dev/null; then
      python3 tests/integration/usage_event.py "$request_id" "$target_model" "$started_ms" >"$work/event.json"
      if jq -e 'type == "object"' "$work/event.json" >/dev/null; then break; fi
    fi
    sleep 0.5
  done

  jq -e \
    --argjson events "$baseline_events" \
    --argjson inserted "$baseline_inserted" \
    '.events > $events and .collector.totalInserted > $inserted and .collector.lastConsumedAt > 0 and .collector.lastInsertedAt > 0 and (.collector.lastError // "") == ""' \
    "$work/after.json" >/dev/null

  jq -e 'type == "object" and (.request_id | length > 0) and .failed == false and .latency_ms >= 0 and .total_tokens > 0' "$work/event.json" >/dev/null
  if [[ -n "$expected_provider" ]]; then
    jq -e --arg provider "$expected_provider" '.provider == $provider' "$work/event.json" >/dev/null
  fi

  # Verify the persisted event is also visible through CPAMP's Monitoring API.
  local api_deadline=$((SECONDS + 15))
  local api_visible=0
  while (( SECONDS < api_deadline )); do
    local now_ms=$(( $(date +%s%N) / 1000000 ))
    jq -n \
      --argjson from_ms "$(( started_ms - 60000 ))" \
      --argjson to_ms "$(( now_ms + 60000 ))" \
      --argjson now_ms "$now_ms" \
      --arg model "$target_model" \
      '{from_ms:$from_ms,to_ms:$to_ms,now_ms:$now_ms,filters:{models:[$model]},include:{summary:true,events_page:{limit:20}}}' \
      >"$work/analytics-req.json"
    cpamp_post_json /v0/management/monitoring/analytics "$work/analytics-req.json" >"$work/analytics.json"
    if jq -e --arg rid "$request_id" --arg model "$target_model" \
      '(.summary.total_calls // 0) >= 1 and ((.events.items // []) | any(.request_id == $rid and .model == $model and .failed == false))' \
      "$work/analytics.json" >/dev/null; then
      api_visible=1
      break
    fi
    sleep 0.5
  done
  [[ "$api_visible" -eq 1 ]] || { printf 'CPAMP monitoring analytics did not expose %s (%s)\n' "$target_model" "$request_id" >&2; exit 1; }

  jq -n \
    --arg correlation_id "$corr_id" \
    --arg request_id "$(jq -r '.request_id' "$work/event.json")" \
    --arg model "$(jq -r '.model' "$work/event.json")" \
    --arg provider "$(jq -r '.provider // ""' "$work/event.json")" \
    --arg resolved_model "$(jq -r '.resolved_model // ""' "$work/event.json")" \
    --argjson baseline_events "$baseline_events" \
    --argjson final_events "$(jq '.events' "$work/after.json")" \
    --argjson last_consumed_at "$(jq '.collector.lastConsumedAt' "$work/after.json")" \
    --argjson last_inserted_at "$(jq '.collector.lastInsertedAt' "$work/after.json")" \
    --argjson latency_ms "$(jq '.latency_ms' "$work/event.json")" \
    --argjson total_tokens "$(jq '.total_tokens' "$work/event.json")" \
    '{test:"TEST-007",status:"pass",correlation_id:$correlation_id,cpamp_request_id:$request_id,correlation_method:"exact CPA request UUID and collector delta",model:$model,provider:$provider,resolved_model:$resolved_model,monitoring_api_visible:true,failed:false,baseline_events:$baseline_events,final_events:$final_events,last_consumed_at:$last_consumed_at,last_inserted_at:$last_inserted_at,latency_ms:$latency_ms,total_tokens:$total_tokens}' \
    >"$out_file"
}

curl -fsS --max-time 10 "$CPAMP_BASE_URL/health" | jq -e '.ok == true' >/dev/null
cpamp_get /status >"$tmp/before.json"

collector="$(jq -r '.collector.collector // ""' "$tmp/before.json")"
if [[ "$collector" != "running" ]]; then
  jq -n \
    --arg status "red" \
    --arg collector "$collector" \
    --arg correlation_id "$CORRELATION_ID" \
    '{test:"TEST-007",status:$status,collector:$collector,correlation_id:$correlation_id,reason:"collector is not running"}' \
    >"$ARTIFACT_PATH"
  printf 'CPAMP collector is not running: %s\n' "$collector" >&2
  exit 1
fi

verify_model_collection "$MODEL" "$CORRELATION_ID" "" "$tmp/primary.json"

extra_file="$tmp/additional.json"
printf '[]\n' >"$extra_file"
if [[ -z "$caller_model" ]]; then
  if (( caller_antigravity_model_set == 0 )); then
    ANTIGRAVITY_MODEL="agy/gemini-4-carbon"
  fi
  if [[ -n "${ANTIGRAVITY_MODEL:-}" && "$ANTIGRAVITY_MODEL" != "$MODEL" ]] && has_active_antigravity_auth; then
    verify_model_collection "$ANTIGRAVITY_MODEL" "${CORRELATION_ID}-antigravity" "antigravity" "$tmp/antigravity.json"
    jq -s '.' "$tmp/antigravity.json" >"$extra_file"
  fi
fi

jq --slurpfile extra "$extra_file" \
  'if ($extra[0] | length) > 0 then . + {additional_models: $extra[0]} else . end' \
  "$tmp/primary.json" >"$ARTIFACT_PATH"

printf 'CPAMP request collection: ok\n'
