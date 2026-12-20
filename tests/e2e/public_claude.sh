#!/usr/bin/env bash
# TEST-030
set -euo pipefail
export LC_ALL=C

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root"

: "${CPA_AUTH_DIR:=state/cpa/auths}"
: "${INCLUDE_CLAUDE_SMOKE:=0}"

has_active_claude_auth() {
  local auth_file
  [[ -d "$CPA_AUTH_DIR" ]] || return 1
  while IFS= read -r auth_file; do
    if jq -e 'type == "object" and .type == "claude" and (.disabled // false) != true' "$auth_file" >/dev/null 2>&1; then
      return 0
    fi
  done < <(find "$CPA_AUTH_DIR" -maxdepth 1 -type f -name '*.json' 2>/dev/null | sort)
  return 1
}

if [[ "$INCLUDE_CLAUDE_SMOKE" == "1" ]] || has_active_claude_auth; then
  exec fish scripts/smoke-claude.fish
fi

printf 'Claude public smoke skipped: no active Claude OAuth credential (set INCLUDE_CLAUDE_SMOKE=1 to force)\n'
