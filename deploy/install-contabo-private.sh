#!/usr/bin/env bash
set -euo pipefail

if (( EUID != 0 )); then
  echo 'Run this installer with sudo.' >&2
  exit 1
fi

staging=$(dirname "$(readlink -f -- "$0")")
module=/opt/landscape-sme/modules/reactive-maintenance
install -d -m 0755 "$module/releases"
cd "$staging"
sha256sum --check rmcs-contabo.sha256
test -s runtime.env
test -s supabase-ca.crt

release=$(mktemp -d "$module/releases/$(date -u +%Y%m%dT%H%M%SZ).XXXXXXXX")
tar --extract --gzip --file rmcs-contabo.tar.gz --directory "$release" --no-same-owner
install -m 0600 runtime.env "$release/.env"
install -d -m 0755 "$release/.local/certs"
install -m 0644 supabase-ca.crt "$release/.local/certs/supabase-ca.crt"

cd "$release"
export RMCS_DOMAIN=localhost
docker compose -f compose.contabo.yaml config --quiet
if ! docker network inspect landscape-rmcs-ingress >/dev/null 2>&1; then
  docker network create landscape-rmcs-ingress >/dev/null
fi
docker compose -f compose.contabo.yaml up -d --build --wait --wait-timeout 120
curl -fsS --max-time 10 http://127.0.0.1:18080/api/health
printf '\n'

next_link="$module/.current-${release##*/}"
ln -s "$release" "$next_link"
mv -Tf "$next_link" "$module/current"
printf 'Private RMCS release installed at %s\n' "$release"
