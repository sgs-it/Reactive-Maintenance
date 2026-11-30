#!/usr/bin/env bash
set -euo pipefail
umask 077

overlay=false
if [[ ${1:-} == --overlay ]]; then
  overlay=true
  shift
fi
if (( EUID != 0 )) || (( $# != 1 )); then
  echo 'Usage: sudo bash redeploy-contabo-preview.sh [--overlay] /path/to/rmcs-update.tar.gz' >&2
  exit 1
fi

archive=$(realpath -e -- "$1")
base=/opt/landscape-sme/modules/reactive-maintenance/supabase/private
exec 9>"$base/rmcs-deploy.lock"
flock -n 9 || { echo 'Another RMCS deployment is in progress.' >&2; exit 1; }

previous=$(docker inspect --type container --format \
  '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' landscape-rmcs-restore-app-1)
case "$previous" in
  "$base"/preview.*) ;;
  *) echo 'Cannot locate the active self-hosted RMCS release.' >&2; exit 1 ;;
esac

release=$(mktemp -d "$base/preview.XXXXXXXX")
if [[ $overlay == true ]]; then
  cp -a -- "$previous"/{Dockerfile,.dockerignore,server} "$release/"
fi
# Keep the release directory private while leaving the app readable by the
# non-root user in the image. The environment file is installed separately.
(
  umask 022
  tar --extract --gzip --file "$archive" --directory "$release" --no-same-owner --no-same-permissions
)
test -s "$release/app/build/web/index.html"
test -s "$release/server/src/server.ts"
install -m 0600 "$previous/.env" "$release/.env"
install -m 0644 "$previous"/{compose.supabase.yaml,compose.contabo.yaml,compose.restore.yaml} "$release/"

compose=(docker compose -p landscape-rmcs-restore -f compose.contabo.yaml -f compose.restore.yaml)
cd "$release"
"${compose[@]}" config --quiet
"${compose[@]}" build app
if "${compose[@]}" up -d --no-deps --no-build --wait --wait-timeout 120 app &&
    curl -fsS --max-time 10 http://127.0.0.1:18081/api/health; then
  printf '\nRMCS deployed at %s\n' "$release"
  printf 'Previous release retained at %s\n' "$previous"
else
  echo 'The new release failed its health check. Restoring the previous release.' >&2
  cd "$previous"
  "${compose[@]}" up -d --no-deps --build --wait --wait-timeout 120 app
  exit 1
fi
