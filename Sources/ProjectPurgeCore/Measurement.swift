import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Estimated allocated size of an artifact. Not a reclaim guarantee.
public struct Measurement: Sendable {
    public let allocatedBytes: UInt64
    public let fileCount: Int
    public let directoriesVisited: Int
    public let entriesVisited: Int
    public let limitHit: Bool
    public let cancelled: Bool
    /// A git checkout sits in this folder or below it.
    public let containsRepository: Bool

    public init(allocatedBytes: UInt64, fileCount: Int,
                directoriesVisited: Int = 0, entriesVisited: Int = 0,
                limitHit: Bool = false, cancelled: Bool = false,
                containsRepository: Bool = false) {
        self.allocatedBytes = allocatedBytes
        self.fileCount = fileCount
        self.directoriesVisited = directoriesVisited
        self.entriesVisited = entriesVisited
        self.limitHit = limitHit
        self.cancelled = cancelled
        self.containsRepository = containsRepository
    }

    public static let zero = Measurement(allocatedBytes: 0, fileCount: 0)
}

/// Identifies a file independent of its path so hard links count once.
public struct FileKey: Hashable, Sendable {
    public let device: UInt64
    public let inode: UInt64

    public init(device: UInt64, inode: UInt64) {
        self.device = device
        self.inode = inode
    }
}

public enum MeasurementEngine {
    /// Walks `root` with `lstat`, never following symlinks. Hard-linked files
    /// already present in `seenHardLinks` are skipped, so a file shared by two
    /// findings is only charged once across the whole scan.
    public static func measure(_ root: URL, maxEntries: Int,
                               seenHardLinks: inout Set<FileKey>,
                               issues: inout [ScanIssue],
                               isCancelled: (@Sendable () -> Bool)? = nil) -> Measurement {
        let fm = FileManager.default
        var stack = [root]
        var allocated: UInt64 = 0
        var files = 0
        var directories = 0
        var examined = 0
        var containsRepository = false

        while let url = stack.popLast() {
            examined += 1
            if examined > maxEntries {
                return Measurement(allocatedBytes: allocated, fileCount: files,
                                   directoriesVisited: directories, entriesVisited: examined,
                                   limitHit: true)
            }
            if let isCancelled, isCancelled() {
                return Measurement(allocatedBytes: allocated, fileCount: files,
                                   directoriesVisited: directories, entriesVisited: examined,
                                   cancelled: true)
            }

            // A directory, or the file that worktrees and submodules use.
            if url.lastPathComponent.lowercased() == ".git", !isSwiftPMCheckout(url, in: root) {
                containsRepository = true
            }

            var info = stat()
            guard lstat(url.path, &info) == 0 else {
                issues.append(ScanIssue(path: url.path, message: "Could not read file metadata."))
                continue
            }

            let type = info.st_mode & 0o170000
            if type == 0o120000 { continue }              // symlink: never follow
            if type == 0o040000 {                         // directory
                directories += 1
                do {
                    let children = try fm.contentsOfDirectory(
                        at: url,
                        includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                        options: []
                    )
                    stack.append(contentsOf: children)
                } catch {
                    issues.append(ScanIssue(
                        path: url.path,
                        message: "Could not read directory: \(error.localizedDescription)"
                    ))
                }
                continue
            }
            guard type == 0o100000 else { continue }      // regular files only

            if info.st_nlink > 1 {
                let key = FileKey(device: UInt64(info.st_dev), inode: UInt64(info.st_ino))
                if !seenHardLinks.insert(key).inserted { continue }
            }

            allocated += UInt64(max(0, info.st_blocks)) * 512
            files += 1
        }

        return Measurement(allocatedBytes: allocated, fileCount: files,
                           directoriesVisited: directories, entriesVisited: examined,
                           containsRepository: containsRepository)
    }

    /// SwiftPM clones dependencies into `checkouts/` and clones them again when needed.
    // shortcut: edits made inside those clones are not detected, run `git status` in them if that matters.
    private static func isSwiftPMCheckout(_ git: URL, in root: URL) -> Bool {
        let holder = git.deletingLastPathComponent().deletingLastPathComponent()
        return root.lastPathComponent == ".build" && holder.lastPathComponent == "checkouts"
    }
}
