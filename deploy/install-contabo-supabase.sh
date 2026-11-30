#!/usr/bin/env bash
set -euo pipefail
umask 077

if (( EUID != 0 )); then
  echo 'Run this installer with sudo.' >&2
  exit 1
fi

stage=$(dirname "$(readlink -f -- "$0")")
target=/opt/landscape-sme/modules/reactive-maintenance/supabase
revision=0ee83da5e5c5c406747ffc35d293c81c144ba61f
test "$(git -c safe.directory="$stage/vendor" -C "$stage/vendor" rev-parse HEAD)" = "$revision"

if [[ ! -d "$target" ]]; then
  # Extract the pinned tree, excluding any working-tree changes in the upload.
  scratch=$(mktemp -d "${target}.XXXXXXXX")
  git -c safe.directory="$stage/vendor" -C "$stage/vendor" archive "$revision" docker |
    tar -x -C "$scratch" --strip-components=1
  cd "$scratch"
  install -m 0600 .env.example .env
  sed -i -e 's|^SUPABASE_PUBLIC_URL=.*|SUPABASE_PUBLIC_URL=https://rmcs-auth|' \
    -e 's|^API_EXTERNAL_URL=.*|API_EXTERNAL_URL=https://rmcs-auth/auth/v1|' \
    -e 's|^SITE_URL=.*|SITE_URL=http://127.0.0.1:18081|' \
    -e 's|^DISABLE_SIGNUP=.*|DISABLE_SIGNUP=true|' \
    -e 's|^ENABLE_PHONE_SIGNUP=.*|ENABLE_PHONE_SIGNUP=false|' .env
  sh utils/generate-keys.sh --update-env >/dev/null
  sh utils/add-new-auth-keys.sh --update-env >/dev/null
  rm -f -- .env.old
  chmod 0600 .env
  install -m 0644 "$stage/compose.contabo-supabase.yaml" compose.rmcs.yaml
  install -m 0644 "$stage/rmcs-auth.Caddyfile" rmcs-auth.Caddyfile
  install -d -m 0700 rmcs-tls
  openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:P-256 -sha256 -days 825 \
    -subj '/CN=RMCS private Auth CA' -addext 'basicConstraints=critical,CA:TRUE' \
    -addext 'keyUsage=critical,keyCertSign,cRLSign' \
    -keyout rmcs-tls/ca.key -out rmcs-tls/ca.crt 2>/dev/null
  openssl req -new -nodes -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
    -subj '/CN=rmcs-auth' -keyout rmcs-tls/server.key -out rmcs-tls/server.csr 2>/dev/null
  printf '%s\n' 'subjectAltName=DNS:rmcs-auth' 'extendedKeyUsage=serverAuth' |
    openssl x509 -req -in rmcs-tls/server.csr -CA rmcs-tls/ca.crt -CAkey rmcs-tls/ca.key \
      -CAcreateserial -days 397 -sha256 -extfile /dev/stdin -out rmcs-tls/server.crt 2>/dev/null
  install -d -m 0700 private
  mv rmcs-tls/ca.key rmcs-tls/ca.srl private/
  chmod 0644 rmcs-tls/ca.crt rmcs-tls/server.crt
  mv -T "$scratch" "$target"
fi

cd "$target"
if ! docker network inspect landscape-rmcs-backend >/dev/null 2>&1; then
  docker network create landscape-rmcs-backend >/dev/null
fi
docker compose -p landscape-rmcs-supabase -f docker-compose.yml -f compose.rmcs.yaml config --quiet
docker compose -p landscape-rmcs-supabase -f docker-compose.yml -f compose.rmcs.yaml \
  up -d --wait --wait-timeout 180 db auth api-gw rmcs-auth-tls
printf 'Private Supabase PostgreSQL and Auth installed at %s\n' "$target"
