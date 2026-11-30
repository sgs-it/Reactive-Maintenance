#!/usr/bin/env bash
set -euo pipefail
umask 077

if (( EUID != 0 )) || [[ ! -t 0 ]]; then
  echo 'Run this rehearsal with sudo in an interactive SSH session.' >&2
  exit 1
fi

stage=$(dirname "$(readlink -f -- "$0")")
module=/opt/landscape-sme/modules/reactive-maintenance
target="$module/supabase"
image=supabase/postgres:17.6.1.136
[[ -L "$module/current" && -f "$target/.env" ]]
db=(docker compose --project-directory "$target" -p landscape-rmcs-supabase
  -f "$target/docker-compose.yml" -f "$target/compose.rmcs.yaml" exec -T -e PGTZ=UTC db)
local_psql=("${db[@]}" psql -X -qAt -U postgres -v ON_ERROR_STOP=1)

if [[ "$("${local_psql[@]}" -c "SELECT to_regnamespace('rmcs') IS NULL AND NOT EXISTS (SELECT FROM auth.users)")" != t ]]; then
  echo 'The restore target already contains data. Use a fresh private target for another rehearsal.' >&2
  exit 1
fi

work=$(mktemp -d "$target/private/transfer.XXXXXXXX")
trap 'rm -f -- "$work/source.env" "$work/rmcs.dump" "$work/auth.dump" "$work/restore.sql"' EXIT
printf 'Paste the Supabase Session pooler URL for the postgres administrator (hidden): ' >&2
IFS= read -rs source_url
printf '\n' >&2
printf '%s' "$source_url" | python3 -c '
from urllib.parse import urlsplit, unquote
import sys
u = urlsplit(sys.stdin.read())
expected = "postgres.gikevvhxbpsyrsxigtya"
if (u.scheme not in ("postgres", "postgresql") or u.username != expected
        or not (u.hostname or "").endswith(".pooler.supabase.com")
        or u.port not in (None, 5432) or u.path != "/postgres" or not u.password):
    sys.exit("Use the RMCS project’s IPv4 Session pooler URL for the postgres administrator.")
password = unquote(u.password)
if any(c in password for c in "\r\n\x00"):
    sys.exit("The source password must be a single line.")
for k, v in dict(PGHOST=u.hostname, PGPORT="5432", PGUSER=expected, PGDATABASE="postgres",
                 PGPASSWORD=password, PGSSLMODE="verify-full", PGSSLROOTCERT="/source.crt",
                 PGCONNECT_TIMEOUT="10", PGTZ="UTC").items():
    print(f"{k}={v}")
' > "$work/source.env"
unset source_url

source_client() {
  local entrypoint=$1
  shift
  docker run --rm -i --env-file "$work/source.env" \
    -v "$stage/supabase-ca.crt:/source.crt:ro" --entrypoint "$entrypoint" "$image" "$@"
}

scope=$(source_client psql -X -qAt -v ON_ERROR_STOP=1 -c "
  SELECT NOT EXISTS (SELECT FROM auth.users a WHERE NOT EXISTS (
           SELECT FROM rmcs.users u WHERE u.auth_user_id=a.id))
     AND NOT EXISTS (SELECT FROM storage.objects)
     AND NOT EXISTS (SELECT FROM storage.buckets)
     AND NOT EXISTS (SELECT FROM pg_tables WHERE schemaname='public');")
if [[ "$scope" != t ]]; then
  echo 'The source includes unlinked Auth accounts, Supabase Storage, or other application tables. Review migration scope before copying that data.' >&2
  exit 1
fi

source_client psql -X -qAt -v ON_ERROR_STOP=1 < "$stage/verify-contabo-migration.sql" > "$work/source-manifest.json"
source_client pg_dump --format=custom --no-owner --schema=rmcs --schema=rmcs_auth \
  --exclude-table-data=rmcs.sessions > "$work/rmcs.dump"
source_client pg_dump --format=custom --data-only --no-owner \
  --table=auth.users --table=auth.identities --table=auth.mfa_factors > "$work/auth.dump"
source_client psql -X -qAt -v ON_ERROR_STOP=1 < "$stage/verify-contabo-migration.sql" > "$work/source-after.json"
cmp -s "$work/source-manifest.json" "$work/source-after.json" || {
  echo 'The source changed during export. Retry when the source is idle.' >&2
  exit 1
}
rm -f -- "$work/source.env"

IFS= read -rsp 'CompanyCam key from Azure (hidden, Enter to skip during rehearsal): ' companycam
printf '\n'
if [[ "$companycam" == *"'"* || "$companycam" == *$'\r'* ]]; then
  echo 'Use the single-line CompanyCam application key.' >&2
  exit 1
fi

restore_sql() {
  docker run --rm -i --entrypoint pg_restore "$image" --no-owner --file=- < "$1"
}

runtime_password=$(openssl rand -hex 32)
if ! {
  printf "CREATE ROLE rmcs_runtime LOGIN PASSWORD '%s';\n" "$runtime_password"
  printf '%s\n' 'ALTER ROLE rmcs_runtime SET search_path TO rmcs, pg_catalog;'
  # Managed Supabase adds pg_attver column metadata that the self-hosted
  # PostgreSQL build cannot restore. Keep COPY data and all other SQL intact.
  restore_sql "$work/auth.dump" &&
    restore_sql "$work/rmcs.dump" | awk '
      /^COPY .* FROM stdin;$/ { copying = 1 }
      copying { print; if ($0 == "\\.") copying = 0; next }
      /^ALTER TABLE ONLY rmcs(_auth)?\.[a-z_][a-z0-9_]* ALTER COLUMN [a-z_][a-z0-9_]* SET \(pg_attver=[0-9]+\);$/ { next }
      { print }
    '
} >"$work/restore.sql" 2>"$work/restore-producer.log"; then
  printf 'The restore SQL could not be generated. See %s.\n' "$work/restore-producer.log" >&2
  exit 1
fi
if ! "${local_psql[@]}" --single-transaction -f - <"$work/restore.sql" >"$work/restore.log" 2>&1; then
  printf 'The restore failed. The private diagnostics are in %s. Do not share raw database logs.\n' "$work" >&2
  exit 1
fi

"${local_psql[@]}" < "$stage/verify-contabo-migration.sql" > "$work/target-manifest.json"
if ! cmp -s "$work/source-manifest.json" "$work/target-manifest.json"; then
  printf 'Restore counts or photo references differ. Review the private manifests in %s.\n' "$work" >&2
  exit 1
fi
echo 'Operational data, authentication counts, and photo references matched.'

preview=$(mktemp -d "$target/private/preview.XXXXXXXX")
cp -a "$module/current"/{Dockerfile,.dockerignore,compose.supabase.yaml,compose.contabo.yaml,app,server} "$preview/"
install -m 0644 "$stage/compose.contabo-restore.yaml" "$preview/compose.restore.yaml"
read_setting() {
  sed -n "s/^$1=//p" "$target/.env"
}
{
  printf '%s\n' 'RMCS_DATABASE_MANAGED=true' 'RMCS_DOMAIN=localhost' 'SUPABASE_URL=https://rmcs-auth'
  printf "DATABASE_URL='postgresql://rmcs_runtime:%s@rmcs-db:5432/postgres'\n" "$runtime_password"
  printf "SUPABASE_PUBLISHABLE_KEY='%s'\n" "$(read_setting SUPABASE_PUBLISHABLE_KEY)"
  printf "SUPABASE_SECRET_KEY='%s'\n" "$(read_setting SUPABASE_SECRET_KEY)"
  printf "RMCS_AUTH_CA='%s/rmcs-tls/ca.crt'\n" "$target"
  printf "COMPANYCAM_KEY='%s'\n" "$companycam"
} > "$preview/.env"
unset companycam runtime_password

cd "$preview"
printf 'Rehearsal release directory: %s\n' "$preview"
docker compose -p landscape-rmcs-restore -f compose.contabo.yaml -f compose.restore.yaml config --quiet
docker compose -p landscape-rmcs-restore -f compose.contabo.yaml -f compose.restore.yaml \
  up -d --build --wait --wait-timeout 120
curl -fsS --max-time 10 http://127.0.0.1:18081/api/health
printf '\nPrivate rehearsal installed at %s\n' "$preview"
