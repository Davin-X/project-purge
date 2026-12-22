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

    public let containsProtection: Bool
    let hasHardLinks: Bool
    let fingerprint: Int

    public init(allocatedBytes: UInt64, fileCount: Int,
                directoriesVisited: Int = 0, entriesVisited: Int = 0,
                limitHit: Bool = false, cancelled: Bool = false,
                containsRepository: Bool = false, containsProtection: Bool = false, fingerprint: Int = 0, hasHardLinks: Bool = false) {
        self.allocatedBytes = allocatedBytes
        self.fileCount = fileCount
        self.directoriesVisited = directoriesVisited
        self.entriesVisited = entriesVisited
        self.limitHit = limitHit
        self.cancelled = cancelled
        self.containsRepository = containsRepository
        self.containsProtection = containsProtection
        self.fingerprint = fingerprint
        self.hasHardLinks = hasHardLinks
    }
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
        var containsProtection = false
        var fingerprint = 0
        var hasHardLinks = false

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
            if url.lastPathComponent.lowercased() == ".git", !isDisposableClone(url, in: root) {
                containsRepository = true
            }

            var info = stat()
            guard lstat(url.path, &info) == 0 else {
                issues.append(ScanIssue(path: url.path, message: "Could not read file metadata."))
                continue
            }

            if url.lastPathComponent.lowercased() == ".projectpurgeignore" { containsProtection = true }
            // Order-independent, process-local change detector for plan versus execution.
            var hash = Hasher()
            hash.combine(url.path)
            hash.combine(info.st_ino)
            hash.combine(info.st_size)
            hash.combine(info.st_ctimespec.tv_sec)
            hash.combine(info.st_ctimespec.tv_nsec)
            fingerprint ^= hash.finalize()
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
                hasHardLinks = true
                let key = FileKey(device: UInt64(info.st_dev), inode: UInt64(info.st_ino))
                if !seenHardLinks.insert(key).inserted { continue }
            }

            allocated += UInt64(max(0, info.st_blocks)) * 512
            files += 1
        }

        return Measurement(allocatedBytes: allocated, fileCount: files,
                           directoriesVisited: directories, entriesVisited: examined,
                           containsRepository: containsRepository, containsProtection: containsProtection, fingerprint: fingerprint, hasHardLinks: hasHardLinks)
    }

    /// A tool's directory layout alone cannot establish that a checkout is disposable.
    private static func isDisposableClone(_ git: URL, in root: URL) -> Bool {
        let root = root.resolvingSymlinksInPath()
        let clone = git.deletingLastPathComponent().resolvingSymlinksInPath()
        let holder = clone.deletingLastPathComponent()
        let brew = root.path.hasSuffix("/Library/Caches/Homebrew") &&
            holder.path == root.path && clone.lastPathComponent.hasSuffix("--git")
        let swift = root.lastPathComponent == ".build" &&
            holder.path == root.appendingPathComponent("checkouts").path
        let xcode = root.lastPathComponent == "DerivedData" &&
            holder.path.hasSuffix("/SourcePackages/checkouts") &&
            holder.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path == root.path
        guard brew || swift || xcode,
              git.lastPathComponent == ".git",
              let values = try? git.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink == false else { return false }

        // Worktrees, submodule pointers, malformed clones and failures stay protected.
        // Include ignored files and stashes, which can also contain local work.
        func output(_ arguments: [String], in repository: URL = clone) -> Data? {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["--no-optional-locks", "-C", repository.path, "-c", "core.fsmonitor=false",
                                 "-c", "core.untrackedCache=false"] + arguments
            process.environment = ["PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1",
                                   "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0",
                                   "GIT_NO_LAZY_FETCH": "1"]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? data : nil
        }
        // `status` runs filter programs named in the config of the clone or any submodule.
        func hasNoFilters(_ repository: URL) -> Bool {
            guard let names = output(["config", "--list", "--name-only"], in: repository),
                  !String(decoding: names, as: UTF8.self).split(separator: "\n")
                      .contains(where: { $0.hasPrefix("filter.") }),
                  let index = output(["ls-files", "-s", "-z"], in: repository) else { return false }
            return index.split(separator: 0).allSatisfy { entry in
                let line = String(decoding: entry, as: UTF8.self)
                guard line.hasPrefix("160000"), let tab = line.firstIndex(of: "\t") else { return true }
                let submodule = repository.appendingPathComponent(String(line[line.index(after: tab)...]))
                return !FileManager.default.fileExists(atPath: submodule.appendingPathComponent(".git").path)
                    || hasNoFilters(submodule)
            }
        }
        return hasNoFilters(clone)
            && output(["for-each-ref", "--count=1", "refs/stash"])?.isEmpty == true
            && output(["rev-list", "--max-count=1", "HEAD", "--branches", "--tags", "--not", "--remotes"])?.isEmpty == true
            && output(["status", "--porcelain=v1", "--untracked-files=normal", "--ignored",
                       "--ignore-submodules=none"])?.isEmpty == true
    }
}
