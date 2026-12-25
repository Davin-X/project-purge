## What's new in 0.5.0

A new Overview screen shows where your disk space went, and a review-only list
shows saved Claude and Codex sessions. Cleanup is still manual and only moves
items to the Trash.

### Security fix

Scanning could run programs named in a repository's Git configuration or
submodules. Scans no longer run them, and disposable clones with filter
settings are now review-only. Please update if you use 0.4.0 or earlier.

### Overview

The app now opens on Overview: disk usage, what can be cleaned by category,
detected size over time, and the biggest review-only folders as a space map.

### Agent sessions

**Agent Sessions** (or `project-purge --sessions`) groups saved Claude and Codex
conversations by project, with size and last use. Nothing there can be moved or
deleted.

### Other changes

- History, trends, sessions, shelf and protected folders open as full screens instead of pop-ups.
- Available space shows as soon as a scan starts, and progress keeps moving while large folders are measured.
- Incomplete totals are marked, and restore conflicts are explained.
- `node_modules` and `Pods` are offered only beside their `package.json` or `Podfile`.
