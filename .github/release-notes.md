## Install

1. Download **ProjectPurge.dmg** below and open it.
2. Drag **Project Purge** onto **Applications**.
3. The app is not notarized by Apple, so macOS blocks it the first time. Run this once in Terminal:

   ```
   xattr -dr com.apple.quarantine "/Applications/Project Purge.app"
   ```

4. Open Project Purge.

To update, quit the app and repeat these steps, replacing the old copy. Requires macOS 13 or later.
