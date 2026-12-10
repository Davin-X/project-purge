import Foundation

/// Finds when a project folder was last worked on: the newest modification
/// date of its regular files. Build folders and `.git` are ignored so a rebuild
/// or a git fetch cannot make an old project look active.
enum FileAge {
    /// Returns nil instead of guessing when the folder is unreadable, a
    /// subfolder cannot be read, or the entry budget runs out.
    static func newestModification(
        in holder: URL,
        maxEntries: Int,
        isCancelled: (@Sendable () -> Bool)?
    ) -> Date? {
        let fm = FileManager.default
        let detector = DefaultDetector()
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey
        ]
        var stack = [holder]
        var newest: Date?
        var examined = 0

        while let directory = stack.popLast() {
            if let isCancelled, isCancelled() { return nil }

            let children: [URL]
            do {
                children = try fm.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: Array(keys), options: []
                )
            } catch {
                return nil
            }

            for child in children {
                examined += 1
                if examined > maxEntries { return nil }
                if let isCancelled, isCancelled() { return nil }

                guard let values = try? child.resourceValues(forKeys: keys) else {
                    return nil
                }
                if values.isSymbolicLink == true { continue }

                let name = child.lastPathComponent
                if name == ".git" { continue }
                if values.isDirectory == true {
                    if detector.match(directoryName: name) != nil { continue }
                    stack.append(child)
                    continue
                }
                guard let date = values.contentModificationDate else { return nil }
                if newest == nil || date > newest! { newest = date }
            }
        }
        return newest
    }
}
