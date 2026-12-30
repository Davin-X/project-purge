<div align="center">

<img src="docs/icon.svg" width="128" alt="Project Purge icon">

# Project Purge

**See what's eating your developer disk. Clean it without fear.**

A macOS app and command-line tool for build folders, package caches and Xcode data.

Listed on [Awesome Mac](https://github.com/jaywcjlove/awesome-mac#developer-utilities).

[![CI](https://github.com/Davin-X/project-purge/actions/workflows/ci.yml/badge.svg)](https://github.com/Davin-X/project-purge/actions/workflows/ci.yml)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-111111?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
[![License: MIT](https://img.shields.io/badge/license-MIT-11a08a)](LICENSE)
[![Listed on Are We Clean Yet?](https://arewecleanyet.org/badges/listed.svg)](https://arewecleanyet.org/apps/project-purge/)

[Install](#-install) · [The app](#-the-app) · [Command line](#-command-line) · [Safety](#-safe-by-design)

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/images/app-light.jpg">
  <img src="docs/images/app-dark.jpg" width="800" alt="Project Purge Overview showing 35.8 GB that can be cleaned, free disk space, six storage categories and a map of the biggest review-only folders">
</picture>

<sub>Shown with demo data.</sub>

</div>

---

## ✨ What it finds

| | What | Can it be moved to Trash? |
|---|---|---|
| 🏗️ | **Build folders**: `node_modules`, `Pods`, `target`, `build`, `dist`, `.next`, `.turbo`, `.parcel-cache`, `.nuxt`, `.build`, `.gradle`, `.venv`/`venv` | ✅ Yes, after safety checks |
| 📦 | **Package caches**: npm, pnpm, Yarn, Bun, Cargo, SwiftPM, CocoaPods, Gradle, Go, pip, Homebrew and more | ✅ Yes, except [toolchain homes](#-command-line) |
| 🤖 | **AI tool caches**: Claude, Codex, OpenCode | ✅ Yes |
| 🧩 | **Old editor extensions**: VS Code, Cursor, Windsurf | ✅ Yes, only versions the editor retired |
| 🔨 | **Xcode DerivedData** | ✅ Yes, while Xcode is closed |
| 📱 | **Xcode archives, simulators, device support** | 👀 Review only |
| 🐳 | **Container data**: Docker, OrbStack, Colima, Lima | 👀 Review only |
| 🗂️ | **App logs and AI agent worktrees** | 👀 Review only |

Findings are grouped by repository, with an estimated size, the evidence for
each one, and how long ago build folders were last worked on.

## 🔒 Safe by design

- **Read-only by default.** Scanning and planning leave the folders you inspect untouched. The app saves a local scan summary.
- **Trash only.** Nothing is ever permanently deleted.
- **You choose.** Only the items you select and confirm are moved.
- **Checked twice.** Each folder is checked again just before it moves.
- **Your work is protected.** Folders containing tracked work or nested repositories are protected, with narrow exceptions for clean tool-managed clones.

## 🚀 Install

Requires macOS 13 or later. Works on Apple Silicon and Intel.

1. Download **ProjectPurge.dmg** from the
   [latest release](https://github.com/Davin-X/project-purge/releases/latest) and open it.
2. Drag **Project Purge** onto **Applications**.
3. The app is not notarized by Apple, so macOS blocks it the first time. Open it
   once, then go to **System Settings → Privacy & Security** and click
   **Open Anyway**. If it is still blocked or macOS says it is damaged, and you
   downloaded it from the page above, run this in Terminal:

   ```sh
   xattr -dr com.apple.quarantine "/Applications/Project Purge.app"
   ```

4. Open Project Purge.

### Homebrew

```sh
brew install --cask davin-x/tap/project-purge
xattr -dr com.apple.quarantine "/Applications/Project Purge.app"
```

This installs the app and the `project-purge` command. The second line unblocks
both, since the app is not notarized. Run it again after
`brew upgrade --cask project-purge`.

Or let Homebrew build it on your Mac, which avoids the first-launch block. This
needs macOS 14 or later and Xcode or its Command Line Tools:

```sh
brew install davin-x/tap/project-purge-source
ln -s "$(brew --prefix)/opt/project-purge-source/Project Purge.app" /Applications/
```

Use one or the other: remove the cask or the downloaded app first. Update this
version with `brew upgrade project-purge-source`, not the download offered in the app.

### Update

**Project Purge → Check for Updates…** asks GitHub for the latest release and
offers to open the download page. This works even if you skipped that version.

Starting with 0.3.0, **Settings → Updates → Automatically check for updates**
is on by default. The app checks GitHub once every 24 hours while running.
Turn it off there to stop scheduled checks. A newer stable release adds **Update available** to the sidebar. Click it
to choose **Download**, **Remind Me Later** (24 hours), or **Skip Version**.
A requested reminder works locally even with automatic checks off.

Download opens the GitHub release page. Quit the app and replace the old copy
in Applications. The app never downloads or installs an update automatically.

<details>
<summary><b>Build from source instead</b></summary>
<br>

You need Xcode or the Swift 6 toolchain.

```sh
git clone https://github.com/Davin-X/project-purge.git
cd project-purge
./scripts/build-app.sh
open ".build/app/Project Purge.app"   # or drag it into /Applications
```

To update a source build, quit the app and run `./scripts/update-app.sh`. It
pulls the latest code, rebuilds, updates the copy in `/Applications` if you put
one there, and opens the app.

</details>

## 💻 The app

Upgrading? Choose **Project Purge → Check for Updates…** to find the new installer.

1. **Scan.** Default developer folders are scanned. Add your own with
   **File › Add Project Folder…** or in Settings.
2. **Review.** **Overview** shows how much can be cleaned, the largest items you can
   clean and what happens if you remove them, and how full your disk is. Click an item
   or a category to open its findings. **Biggest review-only folders** shows what takes the
   space Project Purge won't move, including what is inside `~/.cache`.
   **Review Recommended** selects the recommended items for you to check; it
   never cleans. In the findings, filter by category in the sidebar, search (⌘F), age, or movable and review-only. Sort by
   name, size or date, and collapse a project's group. Hover a finding for its
   evidence, or its **Review only** label to learn why it can't move.
3. **Select.** Tick items, tick a whole project folder, or use Select All. After
   clicking a row, the arrow keys move, Space ticks and ⌘A selects all.
   Changing a filter deselects whatever it hides.
4. **Move to Trash…** Confirm the list of paths and sizes. Project Purge rescans
   and checks everything again before moving it.

The Age menu offers any age, 1, 3 or 6 months, or a custom number of days,
months or years. You can cancel a running scan, pick a theme in Settings (⌘,),
and copy a look-only Terminal command for some review-only items. All sizes are
estimates.

### Review and recovery

- **Select Recommended** replaces the selection with eligible retired editor
  extensions and dependencies in projects with no detected activity for 90 days.
  For `node_modules` and `Pods`, the app requires a matching manifest or lockfile
  and checks process working directories at scan time and again before cleanup.
  A newly active project stops that cleanup so you can review it. This is a best-effort
  signal. An editor or build tool can use files without working in that directory.
  The **Show** menu can narrow the list to recommended or selected items.
  **Clear filters** resets category, search, age and the Show menu.
- Right-click a finding to protect its folder or project. Manage exclusions in
  Settings or **Protected Folders**. Both the CLI and the app read
  `~/Library/Application Support/Project Purge/protected.json`. An empty
  `.projectpurgeignore` file protects its containing folder and descendants.
  It does not take patterns. Protected findings remain visible for review.
- **File › Refresh Projects Only** rescans projects and reuses eligible global
  cache estimates. Use **Scan** for a fresh inventory. Cleanup always scans again.
- **Cleanup History** keeps the last 20 app cleanup events. Restore works while
  the same item remains accessible in Trash and its original parent still
  exists. It refuses to overwrite a new file or folder. Finder’s Put Back is
  another option if macOS denies access to Trash.
- After a cleanup, **Copy Image** copies a share card with the size you moved
  to the Trash. It contains no file, folder or project names.
- **Storage Trends** compares full scans of the same project folders, including
  estimates from approximately a week and a month ago when available. Scans
  with skipped folders cannot serve as baselines. **Clear Local History**
  removes both trends and restore links without affecting files in Trash.
- **Agent Sessions** lists saved Claude Code and Codex conversations by project,
  with size and last use. It is review only and never moves or deletes them.
- **Version Shelf** reviews older apps and installers. Settings also offers an
  optional menu bar item and daily, weekly or monthly reminders while running.
  Reminders never trigger cleanup.

Additional review-only findings include Python and web framework caches,
`.dart_tool`, `.terraform`, Kubernetes cache data, Ollama models and Xcode
application caches. Hugging Face models under `~/.cache` are included in that
bucket to avoid double counting.

### Local data and privacy

The app keeps cleanup paths, Trash locations, outcomes and project size summaries
in `~/Library/Application Support/Project Purge/history.plist`. Protection rules
are stored beside it in `protected.json`. Theme, reminder preferences and scan
roots are stored in app preferences. Clearing history leaves protected folders
and scan roots intact. The CLI reads protection rules and does not record app history.

The app checks working directories locally for activity. It does not upload
project paths, file contents, process details or scan history. Manual and scheduled
update checks contact GitHub. See [Privacy](PRIVACY.md) for retention
and removal details.

## 📟 Command line

From version 0.4.0 the app contains the command-line tool. Put it on your PATH:

```sh
sudo mkdir -p /usr/local/bin
sudo ln -sf "/Applications/Project Purge.app/Contents/MacOS/project-purge" /usr/local/bin/
```

If macOS blocks it, run the `xattr` command from [Install](#-install). To build it
from a clone of this repository instead:

```sh
swift build -c release
cp .build/release/project-purge /usr/local/bin/   # optional: put it on your PATH
```

```sh
project-purge [--scan] [--root PATH]... [--max-depth N] [--max-entries N] [--older-than DAYS] [--json]
project-purge --plan  --select PATH... [--root PATH]... [--json]
project-purge --clean --select PATH... --yes [--root PATH]... [--json]
project-purge --sessions [--json]
project-purge --version-shelf [--json]
```

<details>
<summary><b>Scanning and roots</b></summary>
<br>

- A reported folder owns everything inside it, so nothing is listed twice.
- With no `--root`, Project Purge scans the global developer locations:
  Xcode `DerivedData`, `Archives`, device support (iOS, watchOS, tvOS,
  visionOS), CoreSimulator `Devices`, Android SDK and emulators, Docker,
  OrbStack, Colima and Lima data, pnpm/npm/Yarn/Bun/Cargo/SwiftPM/CocoaPods/
  Gradle/Maven/Go/pip/Dart/NuGet caches, Homebrew and Playwright downloads, Rust
  toolchains, Claude, Codex and OpenCode caches, `~/Library/Logs`, old VS Code,
  VS Code Insiders, Cursor and Windsurf extension versions, and `~/.cache`. Missing default roots are skipped silently. A
  default root macOS will not let it read is reported but does not block cleaning
  other findings; OrbStack data may need Full Disk Access.
- `--root PATH` is repeatable and **exclusive**: when present, only those roots
  are scanned. Missing explicit roots are reported as issues.
- Nested or duplicate roots are deduplicated: the outer root wins and the
  skipped root is reported as an issue, so bytes are never counted twice. A
  nested cache root that the outer scan would miss is kept and scanned on its own.
- If no configured root exists, the scan reports an issue instead of returning a
  silent empty success.
- A provider root (DerivedData, a package cache, simulator/device support, or
  container data) is reported as a single bucket finding rather than descended.
  `Archives` is a normal root, so each `.xcarchive` is its own finding.
- Findings inside a directory with a `.git` child get a `project` reference;
  nested repositories override the outer repository. Cache buckets are ungrouped.
- Text output shows each finding's age as "changed N ago". `--older-than DAYS`
  lists only findings that are at least that many days old; findings with an
  unknown age are excluded. It applies to `--scan` only.
- JSON items include `lastModified` as an ISO 8601 timestamp, or omit the key
  when the age is unknown.

</details>

<details>
<summary><b>Plan and clean: every rule</b></summary>
<br>

`--plan` and `--clean` take one or more `--select PATH` values. Each path must
match exactly one current finding path reported by `--scan`; globs and "all" are
not accepted.

- `--plan` is read-only. It prints the selected findings, their identity, and
  their inventory (file count and estimated bytes), then exits. Plan-only paths
  are marked.
- `--clean` prints the same plan and refuses without `--yes`. On a TTY it also
  requires typing `yes`. On a non-TTY, `--yes` is the confirmation.
- Only build folders (for example `node_modules`, `target`), package caches, AI
  tool caches, old editor extension versions and
  `~/Library/Developer/Xcode/DerivedData` may be moved in this build. DerivedData is
  plan-only while Xcode or `xcodebuild` is running, and any other folder named
  `DerivedData` is always plan-only. Archives, simulator data, device
  support, container data, app logs, and AI agent worktrees (`.claude/worktrees`,
  which can hold uncommitted work) are plan-only. Toolchain/config homes that
  share the cache category (`~/.cargo`, `~/.m2/repository`, `~/.cache`,
  `~/.rustup`, `~/.pub-cache`, the Android SDK) are also plan-only because they
  can hold binaries and credentials, not just caches.
- A folder named `build`, `dist` or `target` is plan-only unless a project file
  (`package.json`, `Cargo.toml`, `pom.xml`, `build.gradle`, `pyproject.toml`,
  `CMakeLists.txt` and similar) sits beside it and a recognizable build marker
  such as `CMakeCache.txt`, `.rustc_info.json` or `.vite/manifest.json` is present
  inside. Other folders require their own project files, including `.build`
  (needs `Package.swift`), `.gradle` (needs a Gradle build file) and `.venv` or
  `venv` (needs `requirements.txt`, `pyproject.toml`, `setup.py` or `Pipfile`; packages you installed by hand will not come back from
  those files), `node_modules` (needs `package.json`) and `Pods` (needs `Podfile`).
  None of these count directly inside your home folder.
- Old editor extensions are only the versions VS Code (including Insiders),
  Cursor or Windsurf listed in their own `.obsolete` file. Installed extensions
  are never offered for moving, and the list is read again just before a move.
- A nested Git repository makes a finding review-only. The exception is a
  tool-managed checkout at a recognized SwiftPM, Xcode or Homebrew location
  when Git reports a clean working tree, no stash and no commits on HEAD,
  branches or tags outside remote-tracking history. Local edits, untracked
  or ignored files, and inconclusive Git checks block the move. This checks
  local Git metadata without contacting the remote.
- A finding that is a git repository, or sits inside one, is plan-only if git
  tracks any file in it (for example a committed `dist/` in a GitHub Action, or
  committed `Pods/`). If git cannot be run or fails, the move is refused too.
- Immediately before each move, Project Purge rechecks the canonical path,
  device, inode, creation date, file count, estimated bytes and a fingerprint
  of entry paths, inodes, sizes and change times. A mismatch
  aborts that item, leaves it in place, and is reported as a failure. The app
  also refuses a folder that was replaced after you confirmed it.
- Moves use the macOS Trash only. There is no permanent-delete fallback. If the
  Trash move fails, the item is left in place and reported.
- A duplicate/unknown selection, a nested selection, a cancelled scan, a scan
  that hit the entry limit, or a scan issue on a selection, inside it, above it,
  or on a `--root` you passed blocks the whole clean before anything moves.
  Issues elsewhere in the scanned roots (an unreadable folder in another cache)
  and the depth limit do not block it.
- At the `yes` prompt, Ctrl-C exits immediately; nothing has moved yet.
- A build folder in a project where another program's working directory is (or
  when that cannot be checked) blocks the clean. This is stricter than the app,
  which lets you confirm a project that was already active. The check is
  best-effort; this tool and the shell that started it are not counted.

</details>

<details>
<summary><b>Exit codes</b></summary>
<br>

| Code | Meaning |
|---|---|
| 0 | Scan clean, plan printed, or all selected items moved |
| 1 | Scan/plan issues or limits, blocked selection, revalidation abort, or a move failure |
| 130 | Cancelled with SIGINT; a partial report is still printed |
| 64 | Usage error, disabled command, or `--clean` without `--yes` (or without a typed `yes`) |

</details>

<details>
<summary><b>JSON output</b></summary>
<br>

Text mode prints findings plus a one-line estimation note. JSON is an object:

```json
{
  "schemaVersion": 1,
  "scan": {
    "roots": ["~/.npm"],
    "directoriesVisited": 12,
    "entriesVisited": 340,
    "cancelled": false,
    "limitsHit": [],
    "measurement": "allocated-estimate"
  },
  "items": [],
  "issues": [],
  "groups": []
}
```

Each item carries `identity` (stable across scans), `evidence`,
`estimatedAllocatedBytes`, `fileCount`, `category`, `path`, `detail`, an
optional `project` (`{ "name", "root" }`, omitted for cache buckets), and an
optional `lastModified` (omitted when the age is unknown).
`groups` aggregates items by project and is derived from them, so group sizes
never add to the item total. `scan.directoriesVisited` and `scan.entriesVisited`
include both traversal and size measurement, so cache-bucket scans do not report
zero entries. In JSON mode, stdout stays valid JSON; human-readable issues go to
stderr only in text mode.

`--plan --json` prints `{ schemaVersion, items, issues, cancelled }`, where each
item is `{ item, inventory }`. `--clean --json` prints one result object:
`{ schemaVersion, results, issues, cancelled }`, where each result carries
`path`, `category`, `outcome` (`moved` or `failed`), `message`, and an optional
`trashedPath`. A refused clean uses the same result shape, with every selected
item marked `failed` and the blocking issues listed.

</details>

<details>
<summary><b>Agent Sessions</b></summary>
<br>

`--sessions` groups saved Claude Code (`~/.claude/projects`) and Codex
(`~/.codex/sessions`, `~/.codex/archived_sessions`) conversations by project,
largest first. It is review only: nothing can be moved or deleted, and Claude's
`memory` notes are not counted. Projects come from the working directory each
agent recorded, read from the start of a transcript or from Codex's local index.
Codex sessions without a readable record appear as "Unknown project". It exits
`1` when a folder cannot be read. Its JSON output is an object with `groups` and
`issues` arrays.

</details>

<details>
<summary><b>Version Shelf</b></summary>
<br>

`--version-shelf` reports older app copies and versioned installers (`.dmg`,
`.pkg`, `.xip` in Downloads). App sizes use the same allocated-bytes estimate
as the scan. It is
informational only: nothing can be archived or restored. Like `--scan`, it
exits `1` and prints unreadable roots to stderr. Its JSON output is an object
with `candidates` and `issues` arrays.

</details>

<details>
<summary><b>Known limits</b></summary>
<br>

- Sizes are estimated allocated bytes (`st_blocks * 512`). Hard links are counted
  once across a scan. APFS clones and shared extents are not detectable, so do
  not treat the total as space you can reclaim.
- Symlinks are never followed, in traversal or measurement. A root that is
  itself a symlink is reported as an issue; pass its target with `--root`.
- Traversal stops at `--max-depth` (default 12) and `--max-entries`
  (default 50,000,000, counted separately for each root). Hitting either is reported and exits `1`.
- Age means the newest modification date of a regular file in the folder that
  holds a build-folder finding, ignoring build folders and `.git`. Package
  caches, unreadable folders, and runs that hit a limit have no age; they are
  hidden by every age filter except "Any age".
- Clean revalidation compares device, inode, creation date, file count, and
  estimated bytes. It is a coarse inventory check, not a per-file manifest, and
  a change between validation and the Trash move is still possible.

</details>

## 🧑‍💻 Development

```sh
swift build
swift run project-purge --scan
swift run ProjectPurgeApp   # the GUI
swift test
```

The tests use XCTest. A full Xcode toolchain is required; a Command Line
Tools-only install does not include XCTest. If `xcode-select` points at the
Command Line Tools, run SwiftPM with the Xcode developer directory:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

For a separate local app build, run `PREVIEW=1 ./scripts/build-app.sh`.
For a synthetic scan benchmark, build the CLI and run
`python3 scripts/benchmark-scan.py .build/debug/project-purge`.

Local packaging uses ad-hoc signing by default. For a notarized disk image,
set `SIGN_IDENTITY` to a Developer ID Application signing identity and
`NOTARY_PROFILE` to an existing notarytool keychain profile before running
`./scripts/package-dmg.sh`. This submits the signed disk image to Apple and
staples the ticket. The default release workflow has no signing credentials.

To publish a release, push a version tag from `main`. GitHub Actions runs the
tests, builds the installer and attaches it to a new release. `v0.0.x` tags are
published as pre-releases, which the download link and update check skip:

```sh
git tag vX.Y.Z
git push origin vX.Y.Z
```

To build the installer locally, run `./scripts/package-dmg.sh`. It is written
to `.build/dist/`.

Contributions are welcome; see [CONTRIBUTING.md](CONTRIBUTING.md).

## 🧰 More Mac apps by me

| | App | What it does |
|:-:|---|---|
| <a href="https://davin-x.github.io/visto-gallery/"><img src="assets/apps/visto-gallery.png" width="40" alt=""></a> | [**VistoGallery**](https://davin-x.github.io/visto-gallery/) | Photo viewer, RAW editor and duplicate cleaner, with no cloud lock-in |
| <a href="https://davin-x.github.io/dockmission/"><img src="assets/apps/dockmission.png" width="40" alt=""></a> | [**DockMission**](https://davin-x.github.io/dockmission/) | Window switcher where every window keeps its seat |
| <a href="https://davin-x.github.io/mergefolders/"><img src="assets/apps/mergefolders.png" width="40" alt=""></a> | [**MergeFolders**](https://davin-x.github.io/mergefolders/) | Merge folders from Finder or Terminal without overwriting files |
| <a href="https://github.com/Davin-X/nymbra"><img src="assets/apps/nymbra.png" width="40" alt=""></a> | [**Nymbra**](https://github.com/Davin-X/nymbra) | A native terminal emulator written from scratch |

All of them: [davin-x.github.io](https://davin-x.github.io/)

## 📄 License

[MIT](LICENSE). To report a security problem, see [SECURITY.md](SECURITY.md).
