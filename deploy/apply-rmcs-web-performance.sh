#!/usr/bin/env bash
set -euo pipefail
umask 077

if (( EUID != 0 )); then
  echo 'Run the RMCS web update with sudo.' >&2
  exit 1
fi

stage=$(dirname "$(readlink -f -- "$0")")
domain=rmcs.italianplanters.com
origin="https://$domain"
curl_request=(curl --silent --show-error --max-time 20 --resolve "$domain:443:127.0.0.1")

"${curl_request[@]}" --fail "$origin/api/health"
printf '\n'
backup=$(mktemp -d /etc/nginx/rmcs-web-backup.XXXXXXXX)
paths=(
  /etc/nginx/snippets/rmcs-proxy.conf
  /etc/nginx/sites-available/rmcs-live
  /etc/nginx/sites-available/rmcs-public-default
)
candidates=(rmcs-proxy.conf rmcs-public.conf rmcs-default.conf)
for index in "${!paths[@]}"; do
  cp -p -- "${paths[$index]}" "$backup/$index"
done

rollback() {
  for index in "${!paths[@]}"; do
    cp -p -- "$backup/$index" "${paths[$index]}"
  done
  nginx -t && systemctl reload nginx
}
trap rollback EXIT
for index in "${!paths[@]}"; do
  install -m 0644 "$stage/${candidates[$index]}" "${paths[$index]}"
done
nginx -t
systemctl reload nginx

for asset in /main.dart.js /canvaskit/chromium/canvaskit.wasm; do
  compressed=false
  for attempt in {1..10}; do
    if headers=$("${curl_request[@]}" --fail --dump-header - --output /dev/null -H 'Accept-Encoding: gzip' "$origin$asset") &&
       grep -qi '^Content-Encoding:[[:space:]]*gzip' <<<"$headers"; then
      compressed=true
      break
    fi
    sleep 1
  done
  if [[ "$compressed" != true ]]; then
    echo "Compression check failed for $asset." >&2
    exit 1
  fi
done

bash "$stage/redeploy-contabo-preview.sh" "$stage/rmcs-web-update.tar.gz"
trap - EXIT
"${curl_request[@]}" --fail "$origin/api/health"
printf '\nNginx compression, HTTP/2 configuration, and RMCS web update applied.\n'
