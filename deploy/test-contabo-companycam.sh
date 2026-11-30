#!/usr/bin/env bash
set -euo pipefail
umask 077

if (( EUID != 0 )) || (( $# != 1 )) || [[ ! "$1" =~ ^([A-Za-z0-9][A-Za-z0-9_.[:space:]-]*|--new-test-project)$ ]]; then
  echo 'Supply the authorized CompanyCam test project name, numeric ID, or --new-test-project.' >&2
  exit 1
fi

stage=$(dirname "$(readlink -f -- "$0")")
target=/opt/landscape-sme/modules/reactive-maintenance/supabase
release=$(docker inspect --type container --format \
  '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' landscape-rmcs-restore-app-1)
case "$release" in
  "$target"/private/preview.*) ;;
  *) echo 'The active private RMCS release could not be identified.' >&2; exit 1 ;;
esac
auth=(docker compose --project-directory "$target" -p landscape-rmcs-supabase
  -f "$target/docker-compose.yml" -f "$target/compose.rmcs.yaml" exec -T db)
qa_db="rmcs_test_companycam_$(openssl rand -hex 8)"
"${auth[@]}" createdb -U postgres "$qa_db"
trap '"${auth[@]}" dropdb -U postgres "$qa_db"' EXIT
password=$(sed -n 's/^POSTGRES_PASSWORD=//p' "$target/.env")
[[ "$password" =~ ^[0-9a-f]+$ ]]
export DATABASE_URL="postgresql://postgres:$password@rmcs-db:5432/$qa_db"
export RMCS_QA_PROJECT_ID="$1"
export RMCS_QA_PNG_BASE64
RMCS_QA_PNG_BASE64=$(base64 -w0 "$stage/rmcs-test.png")
unset password
cd "$release"
docker compose -p landscape-rmcs-restore -f compose.contabo.yaml -f compose.restore.yaml \
  exec -T -e DATABASE_URL -e RMCS_DATABASE_MANAGED=false -e RMCS_AUTH_MODE=local \
  -e RMCS_QA_PROJECT_ID -e RMCS_QA_PNG_BASE64 app node --input-type=module - < "$stage/companycam-live-smoke.mjs"
