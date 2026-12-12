## What's new in 0.2.0

The app window has been redesigned. What can be moved to the Trash, and how, is unchanged.

### New features
- Search from the toolbar (⌘F).
- Sort the list by name, modified date or size.
- Fold project groups away.
- Keyboard control: after clicking a row, the arrow keys move, Space ticks and ⌘A selects all.
- Sidebar categories are grouped into sections.
- A group's checkbox shows a dash when only some of its items are selected.

### Improvements
- A native macOS look with calmer colors and better contrast.
- The header shows reclaimable, total detected and available space instead of the disk ring.
- The theme and Settings buttons left the toolbar. Both are in Settings (⌘,).
- Items outside a project are grouped by their folder. Only known cache locations appear under "Global caches".
- Clearer wording, including "review only" and the Move to Trash confirmation.

### Fixes
- Adding or removing a folder during a scan now rescans with the new folder list.
- The extra focus box around the sidebar is gone (macOS 14 and later).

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
