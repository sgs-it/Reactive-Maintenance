#!/usr/bin/env bash
set -euo pipefail
umask 077

action=${1:-}
if (( EUID != 0 )) || [[ "$action" != issue && "$action" != compare && "$action" != publish ]]; then
  echo 'Run with sudo and specify issue [contact-email], compare, or publish.' >&2
  exit 1
fi

stage=$(dirname "$(readlink -f -- "$0")")
domain=rmcs.italianplanters.com
primary_ip=77.216.130.221
webroot=/var/www/rmcs-acme
private=http://127.0.0.1:18082
target=/opt/landscape-sme/modules/reactive-maintenance/supabase
site=/etc/nginx/sites-available/rmcs-live
link=/etc/nginx/sites-enabled/rmcs-live
default_link=/etc/nginx/sites-enabled/rmcs-public-default
tls_probe=/etc/nginx/sites-enabled/rmcs-tls-probe

[[ "$(getent ahostsv4 "$domain" | awk '{print $1}' | sort -u)" == "$primary_ip" ]]
curl -fsS --max-time 8 "$private/api/health"
printf '\n'
test "$(curl -sS -o /dev/null -w '%{http_code}' "$private/api/workspace")" = 401
test "$(curl -sS -o /dev/null -w '%{http_code}' "$private/auth/v1/settings")" = 404
if [[ -n "$(ss -H -lnt '( sport = :443 or sport = :18443 )')" ]]; then
  echo 'An existing listener uses an RMCS TLS port.' >&2
  exit 1
fi
[[ ! -e "$default_link" && ! -L "$default_link" && ! -e "$tls_probe" ]]

if [[ "$action" == issue ]]; then
  if [[ -L "$link" ]]; then
    [[ "$(readlink "$link")" == "$site" ]]
    cmp -s "$stage/rmcs-acme.conf" "$site"
  else
    [[ ! -e "$link" && -z "$(ss -H -lnt 'sport = :80')" ]]
    install -d -m 0755 "$webroot/.well-known/acme-challenge"
    install -m 0644 "$stage/rmcs-acme.conf" "$site"
    ln -s "$site" "$link"
  fi
  nginx -t
  systemctl reload nginx
  ufw allow 80/tcp

  contact=(--register-unsafely-without-email)
  if [[ -n "${2:-}" ]]; then
    contact=(--email "$2")
  fi
  certbot certonly --non-interactive --agree-tos "${contact[@]}" --webroot \
    --webroot-path "$webroot" --domain "$domain" --cert-name "$domain" --keep-until-expiring

  install -d -m 0755 /etc/letsencrypt/renewal-hooks/deploy
  cat > /etc/letsencrypt/renewal-hooks/deploy/reload-rmcs-nginx <<'HOOK'
#!/bin/sh
set -eu
[ "$RENEWED_LINEAGE" = /etc/letsencrypt/live/rmcs.italianplanters.com ] || exit 0
/usr/sbin/nginx -t
/usr/bin/systemctl reload nginx.service
HOOK
  chmod 0755 /etc/letsencrypt/renewal-hooks/deploy/reload-rmcs-nginx
  certbot renew --cert-name "$domain" --dry-run --run-deploy-hooks
  systemctl enable --now certbot.timer
  systemctl is-enabled --quiet certbot.timer
  systemctl is-active --quiet certbot.timer

  remove_probe() {
    rm -f -- "$tls_probe"
    nginx -t && systemctl reload nginx
  }
  trap remove_probe EXIT
  sed -n '/^    listen 443 ssl http2;$/,$p' "$stage/rmcs-public.conf" |
    sed '1s/^    listen 443 ssl http2;/server {\n    listen 127.0.0.1:18443 ssl http2;/' > "$tls_probe"
  nginx -t
  systemctl reload nginx
  curl -fsS --max-time 10 --resolve "$domain:18443:127.0.0.1" "https://$domain:18443/api/health"
  printf '\n'
  test "$(curl -sS --resolve "$domain:18443:127.0.0.1" -o /dev/null -w '%{http_code}' "https://$domain:18443/api/workspace")" = 401
  remove_probe
  trap - EXIT
  printf 'Certificate, renewal dry run, and private TLS verified. HTTP serves ACME challenges only.\n'
  exit 0
fi

test "$(readlink "$link")" = "$site"
cmp -s "$stage/rmcs-acme.conf" "$site"
systemctl is-active --quiet certbot.timer
manifest=$(docker compose --project-directory "$target" -p landscape-rmcs-supabase \
  -f "$target/docker-compose.yml" -f "$target/compose.rmcs.yaml" exec -T -e PGTZ=UTC db \
  psql -X -qAt -U postgres -v ON_ERROR_STOP=1 < "$stage/verify-rmcs-cutover-data.sql")
python3 - "$stage/source-manifest.json" "$manifest" "$target/private/approved-rmcs-cutover.json" "$action" <<'PY'
import json
import pathlib
import sys

with open(sys.argv[1], encoding="utf-8-sig") as source:
    expected = json.load(source)
actual = json.loads(sys.argv[2])
for area, before in sorted(expected.items()):
    after = actual[area]
    result = "match" if after == before else "DIFFERS"
    print(f"{area}: snapshot={before['count']}, Contabo={after['count']}, {result}")
if actual != expected:
    approval = pathlib.Path(sys.argv[3])
    if (sys.argv[4] != "publish" or not approval.is_file()
            or json.loads(approval.read_text()) != {"source": expected, "target": actual}):
        sys.exit("Snapshot and Contabo records differ. Reconcile before opening public access.")
    print("The operator approved keeping the verified Contabo update.")
print("Cutover data comparison passed.")
PY
if [[ "$action" == compare ]]; then
  exit 0
fi

rollback() {
  if [[ -L "$default_link" ]]; then unlink "$default_link"; fi
  install -m 0644 "$stage/rmcs-acme.conf" "$site"
  nginx -t && systemctl reload nginx
}
trap rollback EXIT

install -m 0644 "$stage/rmcs-public.conf" "$site"
install -m 0644 "$stage/rmcs-default.conf" /etc/nginx/sites-available/rmcs-public-default
ln -s /etc/nginx/sites-available/rmcs-public-default "$default_link"
nginx -t
systemctl reload nginx
ufw allow 443/tcp
curl -fsS --max-time 10 --resolve "$domain:443:127.0.0.1" "https://$domain/api/health"
printf '\n'
trap - EXIT
printf 'RMCS public HTTPS enabled at https://%s/\n' "$domain"
