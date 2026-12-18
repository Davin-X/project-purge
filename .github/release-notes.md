## What's new in 0.4.0

The command-line tool now comes inside the app, and you can share how much you
cleared. Cleanup is still manual and only moves items to the Trash.

### Command line

The installer now includes `project-purge`. Put it on your PATH:

```sh
sudo mkdir -p /usr/local/bin
sudo ln -sf "/Applications/Project Purge.app/Contents/MacOS/project-purge" /usr/local/bin/
```

### Share card

After a cleanup, **Copy Image** gives you a picture with the size you moved to
the Trash. It contains no file, folder or project names.

### Fixes

- The command-line tool refuses to clean a build folder in a project that is in use, and checks again right before moving.
- Windsurf and VS Code Insiders extension folders are now scanned by default.
- Quitting waits for a running cleanup to save its history. If the history cannot be saved, the app stays open with a warning.
- **Clear Local History** works when the history file is damaged.
- **Storage Trends** also compares scans that missed the same folders.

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
