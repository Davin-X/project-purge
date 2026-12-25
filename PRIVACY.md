# Project Purge privacy

This describes Project Purge 0.5.0. The app and command-line tool inspect files
on your Mac. They do not send scan results, filenames, project paths, process
information or cleanup history to a server.

## What stays on your Mac

- **Scan history** includes scan dates, project roots, paths grouped by project
  or cache, estimated sizes and whether a scan was incomplete. The app keeps
  the latest two scans and up to one older sample per day for roughly a month.
- **Cleanup history** covers the last 20 app cleanup attempts. Records can
  include original and Trash paths, parent and item identities, sizes, errors
  and restoration status. These records are references, not backups.
- Both histories live in `~/Library/Application Support/Project Purge/history.plist`.
  Protected paths live in `protected.json` in the same folder. The app and CLI
  read those rules. The CLI does not add to app history.
- App preferences include scan roots, theme, menu bar visibility and reminder
  interval. The app reads working directories of running processes to help flag
  active projects. It does not save that list.
- Agent Sessions reads the start of Claude and Codex transcripts and Codex's
  local index to find each project folder. It does not save or show what the
  conversations say.

## Your controls

Choose **Clear Local History** in Cleanup History or Storage Trends to remove
the saved records and restore links. This leaves Trash, protection rules and
the configured scan roots intact. Later scans create new records. Remove scan
roots in Settings and exclusions in Protected Folders. A marker you created
inside a project stays there until you remove it.

Scan summaries and paths can reveal project names. Redact them before sharing
screenshots, CLI output or diagnostics. Full Disk Access is optional.

**Copy Image** after a cleanup puts a picture on your clipboard. It shows only
the size moved to the Trash and the app name. The app does not send it anywhere.

## Network requests

Choosing **Check for Updates…** requests the latest public release metadata
from GitHub. **Automatically check for updates** is on by default.
The app makes the same request once every 24 hours while running unless
you turn it off in Settings → Updates. GitHub
receives normal connection data such as your IP address. The app compares
version numbers locally. It saves the last check time, available version,
skipped version and reminder time in app preferences. Turning off automatic
checks stops scheduled requests. An explicit reminder uses the cached result.

Download opens the GitHub release page in your browser. No installer runs
automatically. The project website is hosted by GitHub Pages and
stores your theme choice in the browser's local storage.
