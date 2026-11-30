#!/usr/bin/env bash
set -euo pipefail
umask 077

if (( EUID != 0 )) || [[ ! -t 0 ]]; then
  echo 'Run this installer with sudo in an interactive SSH session.' >&2
  exit 1
fi

release=$(docker inspect --type container --format \
  '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' landscape-rmcs-restore-app-1)
case "$release" in
  /opt/landscape-sme/modules/reactive-maintenance/supabase/private/preview.*) ;;
  *) echo 'The active private RMCS release could not be identified.' >&2; exit 1 ;;
esac

cd "$release"
compose=(docker compose -p landscape-rmcs-restore -f compose.contabo.yaml -f compose.restore.yaml)
unset COMPANYCAM_KEY
if ! "${compose[@]}" exec -T app node src/check-companycam.ts; then
  IFS= read -rsp 'CompanyCam Application Key (hidden): ' key
  printf '\n'
  if [[ -z "$key" || "$key" == *[[:space:]]* || "$key" == *"'"* ]]; then
    echo 'Enter the complete CompanyCam Application Key on one line.' >&2
    exit 1
  fi

  candidate=$(mktemp .env.companycam.XXXXXXXX)
  backup=$(mktemp .env.previous.XXXXXXXX)
  trap 'rm -f -- "$candidate" "$backup"' EXIT
  awk '$0 !~ /^[[:space:]]*COMPANYCAM_KEY[[:space:]]*=/' .env > "$candidate"
  printf "COMPANYCAM_KEY='%s'\n" "$key" >> "$candidate"
  unset key
  "${compose[@]}" --env-file "$candidate" config --quiet
  "${compose[@]}" --env-file "$candidate" run -T --rm --no-deps app node src/check-companycam.ts

  install -m 0600 .env "$backup"
  mv -T "$candidate" .env
  if ! "${compose[@]}" up -d --no-deps --no-build --wait --wait-timeout 90 app ||
     ! "${compose[@]}" exec -T app node src/check-companycam.ts; then
    mv -T "$backup" .env
    "${compose[@]}" up -d --no-deps --no-build --wait --wait-timeout 90 app
    echo 'The new setting could not be activated. The previous setting was restored.' >&2
    exit 1
  fi
fi

"${compose[@]}" exec -T app node --input-type=module - <<'NODE'
import { db } from './src/db.ts';

try {
  const { rows: [references] } = await db.query(`
    SELECT
      (SELECT companycam_project_id FROM jobs WHERE companycam_project_id ~ '^[0-9]+$'
       ORDER BY created_at DESC LIMIT 1) AS project_id,
      (SELECT provider_id FROM photos WHERE provider_id ~ '^[0-9]+$'
       ORDER BY created_at DESC LIMIT 1) AS photo_id
  `);
  for (const [label, id, collection] of [
    ['project', references.project_id, 'projects'],
    ['photo', references.photo_id, 'photos'],
  ]) {
    if (!id) {
      console.log(`No imported CompanyCam ${label} reference to check.`);
      continue;
    }
    try {
      const response = await fetch(`https://app.companycam.com/public_api/v1/${collection}/${id}`, {
        headers: { Authorization: `Bearer ${process.env.COMPANYCAM_KEY}`, Accept: 'application/json' },
        redirect: 'error',
        signal: AbortSignal.timeout(15_000),
      });
      console.log(`CompanyCam existing ${label} read: HTTP ${response.status}`);
      await response.body?.cancel();
    } catch {
      console.log(`CompanyCam existing ${label} read could not be confirmed.`);
    }
  }
} finally {
  await db.end();
}
NODE
curl -fsS --max-time 10 http://127.0.0.1:18081/api/health
printf '\n'
