#!/usr/bin/env bash
# TEST-002
set -euo pipefail
export LC_ALL=C

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root"

for file in compose.yaml .env.example config/cpa/config.yaml.template; do
  [[ -f "$file" ]] || { printf 'missing %s\n' "$file" >&2; exit 1; }
done

rendered="$(mktemp)"
trap 'rm -f "$rendered"' EXIT
docker compose --project-name cliproxyapi-test --profile public config --format json >"$rendered"

cpa_digest='ghcr.io/prls-co/cli-proxy-api-patched@sha256:8ea9bca8c630b2fbd81479b79701a1a8f2d0e61f3e3d8bc136767eb9d277e1ca'
cpamp_digest='seakee/cpa-manager-plus@sha256:75084cb59fbff0382c39f09926093de177d87ede20782437840c052132e1c773'
cloudflared_digest='cloudflare/cloudflared@sha256:59bab8d3aceec09bf6bdb07d6beca0225ca5cd7ab79436a87ea97978fe1dc4f9'
caddy_digest='caddy@sha256:c3d7ee5d2b11f9dc54f947f68a734c84e9c9666c92c88a7f30b9cba5da182adb'

jq -e --arg v "$cpa_digest" '.services["cli-proxy-api"].image == $v' "$rendered" >/dev/null
jq -e '.services["cli-proxy-api"].environment.CPA_CODEX_ADMISSION == "1"' "$rendered" >/dev/null
jq -e --arg v "$cpamp_digest" '.services["cpa-manager-plus"].image == $v' "$rendered" >/dev/null
jq -e --arg v "$cloudflared_digest" '.services.cloudflared.image == $v' "$rendered" >/dev/null
jq -e --arg v "$caddy_digest" '.services["cpamp-public"].image == $v' "$rendered" >/dev/null
jq -e '.services["cpamp-public"].user == "1000:1000"' "$rendered" >/dev/null
jq -e '.services["cli-proxy-api"].ports[] | select(.host_ip == "127.0.0.1" and .published == "8317" and .target == 4000)' "$rendered" >/dev/null
jq -e '.services["cpa-manager-plus"].ports[] | select(.host_ip == "127.0.0.1" and .published == "18317" and .target == 18317)' "$rendered" >/dev/null
jq -e '.services["cpamp-public"].ports[] | select(.host_ip == "127.0.0.1" and .published == "18417" and .target == 4000)' "$rendered" >/dev/null
jq -e '.services["cpamp-public"].networks.gateway.aliases | index("cpa-edge")' "$rendered" >/dev/null
jq -e '.services["cpamp-public"].networks | keys == ["gateway"]' "$rendered" >/dev/null
jq -e '.networks | keys == ["gateway"]' "$rendered" >/dev/null
jq -e '.services.cloudflared.profiles | index("public")' "$rendered" >/dev/null
jq -e '.services.cloudflared.user == "65532:65532" and .services.cloudflared.read_only == true' "$rendered" >/dev/null
jq -e '.services.cloudflared.cap_drop | index("ALL")' "$rendered" >/dev/null
jq -e '.services.cloudflared.security_opt | index("no-new-privileges:true")' "$rendered" >/dev/null
jq -e '.services["cpamp-public"].read_only == true and (.services["cpamp-public"].cap_drop | index("ALL"))' "$rendered" >/dev/null
jq -e '.services["cpamp-public"].cap_add | index("NET_BIND_SERVICE")' "$rendered" >/dev/null
jq -e '.services["cpamp-public"].security_opt | index("no-new-privileges:true")' "$rendered" >/dev/null
jq -e '.services["cpamp-public"].depends_on["cpa-manager-plus"].condition == "service_healthy"' "$rendered" >/dev/null
jq -e '.services.cloudflared.depends_on["cpamp-public"].condition == "service_healthy"' "$rendered" >/dev/null
jq -e '.services["cloudflared-token-init"].image == .services["cli-proxy-api"].image' "$rendered" >/dev/null
jq -e '.services["cloudflared-token-init"].network_mode == "none" and .services["cloudflared-token-init"].restart == "no"' "$rendered" >/dev/null
jq -e '.services["cloudflared-token-init"].command[] | contains("chown 65532:65532") and contains("chmod 0400")' "$rendered" >/dev/null
jq -e '.services.cloudflared.depends_on["cloudflared-token-init"].condition == "service_completed_successfully"' "$rendered" >/dev/null
jq -e '.services["cli-proxy-api"].restart == "unless-stopped" and .services["cpa-manager-plus"].restart == "unless-stopped" and .services["cpamp-public"].restart == "unless-stopped"' "$rendered" >/dev/null
jq -e '.services["cpa-manager-plus"].volumes[] | select(.target == "/data")' "$rendered" >/dev/null
jq -e '.services["cpa-manager-plus"].environment.CPA_UPSTREAM_URL == "http://cli-proxy-api:4000"' "$rendered" >/dev/null
jq -e '.services["cpa-manager-plus"].environment.CPA_MANAGEMENT_KEY_FILE == "/run/secrets/cpa_management_key"' "$rendered" >/dev/null
jq -e '.services["cpa-manager-plus"].secrets[] | select(.source == "cpa_management_key" and .target == "/run/secrets/cpa_management_key")' "$rendered" >/dev/null
jq -e '.secrets.cpamp_admin_key.environment == "CPAMP_ADMIN_KEY"' "$rendered" >/dev/null
jq -e '.secrets.cpa_management_key.environment == "CPA_MANAGEMENT_KEY"' "$rendered" >/dev/null
jq -e '.secrets.tunnel_token.environment == "CPA_TUNNEL_TOKEN"' "$rendered" >/dev/null
jq -e '([.. | strings] | any(test("state/secrets"))) | not' "$rendered" >/dev/null
jq -e '.services["cpa-manager-plus"].depends_on["cli-proxy-api"].condition == "service_healthy"' "$rendered" >/dev/null
jq -e '.services["cli-proxy-api"].healthcheck.test[1] | contains("bash -c")' "$rendered" >/dev/null

grep -Eq '^port: 4000$' config/cpa/config.yaml.template
grep -Eq '^usage-statistics-enabled: true$' config/cpa/config.yaml.template
grep -Eq '^redis-usage-queue-retention-seconds: 3600$' config/cpa/config.yaml.template
grep -Eq '^disable-image-generation: "passthrough"$' config/cpa/config.yaml.template
if grep -Eqi 'openai-api-key|OPENAI_API_KEY' config/cpa/config.yaml.template compose.yaml; then
  printf 'paid OpenAI provider configuration is forbidden\n' >&2
  exit 1
fi

printf 'compose contract: ok\n'
