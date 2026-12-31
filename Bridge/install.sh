#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
dir="$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts"
mkdir -p "$dir"
app="${1:-$PWD/build/Orbit.app}"
test -x "$app/Contents/MacOS/OrbitMusic"
python3 - "$dir" "$app" <<'PY'
from pathlib import Path
import json,sys
target=Path(sys.argv[1])/'local.zero.orbit.music.json'
ext=Path('Bridge/id').read_text().strip()
target.write_text(json.dumps(dict(name="local.zero.orbit.music",description="Orbit YouTube Music",path=str((Path(sys.argv[2])/'Contents/MacOS/OrbitMusic').resolve()),type="stdio",allowed_origins=[f"chrome-extension://{ext}/"]),indent=2))
PY
