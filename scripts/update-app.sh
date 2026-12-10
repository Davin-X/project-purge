#!/bin/sh
# Gets the latest code, rebuilds "Project Purge.app", updates the copy in
# /Applications if there is one, and opens it.
set -eu
cd "$(dirname "$0")/.."

# A running copy would just be brought to the front instead of the new build.
if pgrep -x ProjectPurgeApp >/dev/null; then
    echo "Quit Project Purge first, then run this again." >&2
    exit 1
fi

git pull --ff-only
./scripts/build-app.sh
app=".build/app/Project Purge.app"
installed="/Applications/Project Purge.app"
if [ -d "$installed" ]; then
    # Removed first so files dropped from the new build do not linger.
    rm -rf "$installed"
    ditto "$app" "$installed"
    app="$installed"
fi
open "$app"
