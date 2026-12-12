#!/bin/zsh
set -euo pipefail
repo_dir="${0:A:h:h:h}"
preview_dir="${CSTATE_NATIVE_PREVIEW_OUTPUT:-$repo_dir/build/incident-preview}"
app_dir="$preview_dir/cState.app"
: "${CSTATE_INCIDENT_DEMO_FILE:?Set this to a disposable MonitorBot demo.json.}"
"$repo_dir/Tests/MonitorBot/build-preview.sh" >/dev/null
python3 - "$CSTATE_INCIDENT_DEMO_FILE" "$app_dir/Contents/Resources/fixture.json" <<'PY'
import json,sys
from urllib.parse import urlsplit,urlunsplit
source=json.load(open(sys.argv[1]));url=urlsplit(source['dashboard'])
assert url.hostname in ('localhost','127.0.0.1'), 'The UI fixture must use loopback.'
json.dump({'api':urlunsplit((url.scheme,url.netloc,'/','','')),'token':source['token']},open(sys.argv[2],'w'))
PY
codesign --force --sign - "$app_dir"
printf '%s\n' "$app_dir"
