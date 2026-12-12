## What's new in 0.3.0

Project Purge now helps you choose what to clean, protect active projects and
restore items from Trash. No cleanup runs automatically.

### Review and recover

- **Select Recommended** highlights retired extensions and eligible dependencies in older projects. Review every path before confirming.
- **Protected Folders** and `.projectpurgeignore` keep selected locations safe in both the app and CLI.
- **Cleanup History** shows the last 20 cleanup attempts. Restore checks that the original parent and Trash item are unchanged and refuses to overwrite files.
- **Storage Trends** compares complete scans of the same folders. **Version Shelf** lists older apps and installers for review.

### Safer cleanup

- Nested repositories block cleanup. Tool-managed SwiftPM, Xcode and Homebrew clones need a clean Git check before they can move.
- Ambiguous build folders need evidence of generated output. The app rechecks project activity before cleanup.
- New review-only findings include Python, web framework, Kubernetes and model caches.

### Interface and performance

- The sidebar keeps text at a fixed size and groups tools directly below the storage categories. Clear filters resets the current view.
- Refresh Projects Only reuses eligible global cache estimates. A full scan refreshes all sizes.
- Settings offers an optional menu bar item and scan reminders while the app is running.
- Daily GitHub checks are on by default. New versions appear in the sidebar. Download, request a reminder in 24 hours or skip a version. Turn checks off in Settings → Updates. Installation stays manual.
- Scan summaries and cleanup history stay on your Mac. Clear Local History removes both without changing Trash.

## Install

1. Download **ProjectPurge.dmg** below and open it.
2. Drag **Project Purge** onto **Applications**.
3. Open it from Applications.

**First launch:** macOS blocks the app because it isn't notarized by Apple.

1. Open the app once and close the message.
2. Go to **System Settings → Privacy & Security** and click **Open Anyway**.

Still blocked? If you downloaded it from this page, run this in Terminal:

```
xattr -dr com.apple.quarantine "/Applications/Project Purge.app"
```

To update, quit the app and repeat these steps, replacing the old copy. Requires macOS 13 or later.
