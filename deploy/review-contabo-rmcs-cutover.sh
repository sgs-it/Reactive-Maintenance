#!/usr/bin/env bash
set -euo pipefail
umask 077

if (( EUID != 0 )) || [[ ! -t 0 ]]; then
  echo 'Run this review with sudo in an interactive SSH session.' >&2
  exit 1
fi

stage=$(dirname "$(readlink -f -- "$0")")
target=/opt/landscape-sme/modules/reactive-maintenance/supabase
db=(docker compose --project-directory "$target" -p landscape-rmcs-supabase
  -f "$target/docker-compose.yml" -f "$target/compose.rmcs.yaml" exec -T -e PGTZ=UTC db
  psql -X -qAt -U postgres -v ON_ERROR_STOP=1)
manifest=$("${db[@]}" < "$stage/verify-rmcs-cutover-data.sql")
records=$("${db[@]}" < "$stage/inspect-rmcs-cutover-delta.sql")

python3 - "$stage" "$manifest" "$records" <<'PY'
import json
import pathlib
import sys

stage = pathlib.Path(sys.argv[1])
source = json.loads((stage / "source-manifest.json").read_text(encoding="utf-8-sig"))
before = json.loads((stage / "source-records.json").read_text(encoding="utf-8-sig"))
target, after = map(json.loads, sys.argv[2:])

areas = {name for name in source if source[name] != target.get(name)}
if areas != {"history", "requests"} or before["requests"].keys() != after["requests"].keys():
    sys.exit("A new difference was detected. Review the data before cutover.")
if any(after["history"].get(key) != entry for key, entry in before["history"].items()):
    sys.exit("Existing activity history was modified. Review the data before cutover.")
changed = [key for key, item in after["requests"].items() if item != before["requests"][key]]
added = [entry for key, entry in after["history"].items() if key not in before["history"]]
if len(changed) != 1 or len(added) != 1 or added[0]["request"] != changed[0]:
    sys.exit("The difference extends beyond one request and its new history entry.")

old, new, entry = before["requests"][changed[0]], after["requests"][changed[0]], added[0]
fields = [key for key in sorted(old["fields"].keys() | new["fields"].keys())
          if old["fields"].get(key) != new["fields"].get(key)]
print("Request:", json.dumps(new["code"]))
print("Changed fields:", ", ".join(fields))
print("Status:", json.dumps(old["status"]), "->", json.dumps(new["status"]))
print("Progress:", old["progress"], "->", new["progress"])
print("New history action:", json.dumps(entry["action"]), "at", entry["created_at"])
PY

echo 'To keep this Contabo update and publish RMCS, type KEEP AND PUBLISH.'
IFS= read -r decision
if [[ "$decision" != 'KEEP AND PUBLISH' ]]; then
  echo 'Review ended. RMCS remains private.'
  exit 0
fi

approval="$target/private/approved-rmcs-cutover.json"
candidate=$(mktemp "$target/private/cutover-approval.XXXXXXXX")
trap 'rm -f -- "$candidate"' EXIT
python3 - "$stage/source-manifest.json" "$manifest" > "$candidate" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8-sig") as source:
    json.dump({"source": json.load(source), "target": json.loads(sys.argv[2])}, sys.stdout)
PY
mv -T "$candidate" "$approval"
bash "$stage/publish-contabo-rmcs.sh" publish
