#!/usr/bin/env bash
set -euo pipefail
umask 077

if (( EUID != 0 )); then
  echo 'Run this private setup with sudo.' >&2
  exit 1
fi

stage=$(dirname "$(readlink -f -- "$0")")
target=/opt/landscape-sme/modules/reactive-maintenance/supabase
if [[ -n "$(ss -H -lnt '( sport = :80 or sport = :443 )')" ]]; then
  echo 'An existing service is using a public HTTP port. Review it before staging Nginx.' >&2
  exit 1
fi
curl -fsS --max-time 10 http://127.0.0.1:18081/api/health
printf '\n'

if ! command -v nginx >/dev/null; then
  # Prevent the package's default public site from starting during installation.
  systemctl mask nginx.service
fi
apt-get -q update
DEBIAN_FRONTEND=noninteractive apt-get -q install -y nginx certbot

install -m 0644 "$stage/rmcs-proxy.conf" /etc/nginx/snippets/rmcs-proxy.conf
install -m 0644 "$stage/rmcs-private.conf" /etc/nginx/sites-available/rmcs-private
if [[ "$(readlink /etc/nginx/sites-enabled/default || true)" == '/etc/nginx/sites-available/default' ]]; then
  unlink /etc/nginx/sites-enabled/default
fi
ln -sfn /etc/nginx/sites-available/rmcs-private /etc/nginx/sites-enabled/rmcs-private
nginx -t
systemctl unmask nginx.service
systemctl enable --now nginx.service
systemctl reload nginx.service
if [[ -n "$(ss -H -lnt '( sport = :80 or sport = :443 )')" ]]; then
  systemctl stop nginx.service
  echo 'Unexpected public listener after private setup.' >&2
  exit 1
fi

cd "$target"
auth=(docker compose -p landscape-rmcs-supabase -f docker-compose.yml -f compose.rmcs.yaml)
grep -qx 'API_EXTERNAL_URL=https://rmcs-auth/auth/v1' .env
grep -qx 'SUPABASE_PUBLIC_URL=https://rmcs-auth' .env
candidate=$(mktemp .env.rmcs-site.XXXXXXXX)
backup=$(mktemp .env.rmcs-backup.XXXXXXXX)
trap 'rm -f -- "$candidate" "$backup"' EXIT
awk '$0 !~ /^(SITE_URL|ADDITIONAL_REDIRECT_URLS)=/' .env > "$candidate"
printf '%s\n' 'SITE_URL=https://rmcs.italianplanters.com' 'ADDITIONAL_REDIRECT_URLS=https://rmcs.italianplanters.com' >> "$candidate"
"${auth[@]}" --env-file "$candidate" config --quiet
install -m 0600 .env "$backup"
mv -T "$candidate" .env
if ! "${auth[@]}" up -d --no-deps --wait --wait-timeout 90 auth; then
  mv -T "$backup" .env
  "${auth[@]}" up -d --no-deps --wait --wait-timeout 90 auth
  exit 1
fi

manifest=$("${auth[@]}" exec -T -e PGTZ=UTC db psql -X -qAt -U postgres -v ON_ERROR_STOP=1 < "$stage/verify-rmcs-cutover-data.sql")
python3 - "$stage/source-manifest.json" "$manifest" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8-sig") as source:
    expected = json.load(source)
actual = json.loads(sys.argv[2])
for area, before in sorted(expected.items()):
    after = actual[area]
    result = "match" if after == before else "DIFFERS"
    print(f"{area}: hosted={before['count']}, Contabo={after['count']}, {result}")
if actual != expected:
    sys.exit("Reconcile the databases before public cutover.")
PY

private=http://127.0.0.1:18082
curl -fsS --max-time 10 "$private/api/health"
printf '\n'
test "$(curl -sS -o /dev/null -w '%{http_code}' "$private/api/workspace")" = 401
test "$(curl -sS -o /dev/null -w '%{http_code}' "$private/auth/v1/settings")" = 404
test "$(curl -sS -o /dev/null -w '%{http_code}' "$private/rest/v1/")" = 404
if ! curl -fsS "$private/" | grep -q flutter_bootstrap.js; then
  echo 'The private proxy did not return the RMCS website.' >&2
  exit 1
fi
printf 'Private Nginx, production Auth site URL, and data comparison passed.\n'
