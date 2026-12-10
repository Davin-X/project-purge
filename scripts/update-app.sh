#!/bin/sh
# Gets the latest code, rebuilds "Project Purge.app" and opens it.
set -eu
cd "$(dirname "$0")/.."

# A running copy would just be brought to the front instead of the new build.
if pgrep -x ProjectPurgeApp >/dev/null; then
    echo "Quit Project Purge first, then run this again." >&2
    exit 1
fi

git pull --ff-only
./scripts/build-app.sh
open ".build/app/Project Purge.app"
