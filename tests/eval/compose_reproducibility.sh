#!/usr/bin/env bash
# EVAL-002
set -euo pipefail
export LC_ALL=C

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root"
mkdir -p artifacts/P01

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

sanitize_config() {
  local destination="$1"
  python3 - "$destination" <<'PY'
from pathlib import Path
import sys
root = Path.cwd()
sys.path.insert(0, str(root / "scripts"))
from lib.env import load_env
values = load_env(root / ".env")
text = (root / "state/cpa/config.yaml").read_text()
for name in ("CPA_MANAGEMENT_KEY", "CPA_API_KEY", "CPA_GUEST_API_KEY"):
    if values.get(name):
        text = text.replace(values[name], f"REDACTED_{name}")
Path(sys.argv[1]).write_text(text)
PY
}

for run in 1 2; do
  python3 scripts/render-cpa-config.py
  sanitize_config "$tmp/cpa-$run.yaml"
  docker compose --project-name cliproxyapi-repro --profile public config --format json \
    | jq -S . >"$tmp/compose-$run.json"
done

cmp -s "$tmp/cpa-1.yaml" "$tmp/cpa-2.yaml"
cmp -s "$tmp/compose-1.json" "$tmp/compose-2.json"

cpa_expected='sha256:9572811e274da309af7d34c26c18340a470d8591324c5bcc16db448899582655'
cpamp_expected='sha256:75084cb59fbff0382c39f09926093de177d87ede20782437840c052132e1c773'
cpa_actual="$(docker buildx imagetools inspect ghcr.io/prls-co/cli-proxy-api-patched:v8.1.27-prls.2-a329a758e166cb47353ae3e31c2b4ac204f7f345 | awk '/^Digest:/ {print $2; exit}')"
cpamp_actual="$(docker buildx imagetools inspect seakee/cpa-manager-plus:v1.14.14 | awk '/^Digest:/ {print $2; exit}')"
[[ "$cpa_actual" == "$cpa_expected" ]]
[[ "$cpamp_actual" == "$cpamp_expected" ]]

jq -n \
  --arg cpa_config_sha256 "$(sha256sum "$tmp/cpa-1.yaml" | awk '{print $1}')" \
  --arg compose_sha256 "$(sha256sum "$tmp/compose-1.json" | awk '{print $1}')" \
  --arg cpa_digest "$cpa_actual" \
  --arg cpamp_digest "$cpamp_actual" \
  '{render_match_rate:1,pinned_digest_match_rate:1,cpa_config_sha256:$cpa_config_sha256,compose_sha256:$compose_sha256,cpa_digest:$cpa_digest,cpamp_digest:$cpamp_digest,status:"pass"}' \
  > artifacts/P01/EVAL-002.json

printf 'compose reproducibility: ok\n'
