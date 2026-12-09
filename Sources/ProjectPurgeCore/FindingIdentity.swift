import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Stable identity for a finding so repeated scans of an unchanged object agree.
public struct FindingIdentity: Sendable, Codable, Hashable {
    public let canonicalPath: String
    public let device: UInt64?
    public let inode: UInt64?
    public let createdAt: Date?

    public init(canonicalPath: String, device: UInt64? = nil,
                inode: UInt64? = nil, createdAt: Date? = nil) {
        self.canonicalPath = canonicalPath
        self.device = device
        self.inode = inode
        self.createdAt = createdAt
    }

    /// Builds an identity from the filesystem. File metadata is best-effort: if
    /// `lstat` fails, the canonical path alone still gives a usable identity.
    public static func make(for url: URL) -> FindingIdentity {
        let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
        let created = (try? canonical.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        #if canImport(Darwin)
        var info = stat()
        if lstat(canonical.path, &info) == 0 {
            return FindingIdentity(
                canonicalPath: canonical.path,
                device: UInt64(info.st_dev),
                inode: UInt64(info.st_ino),
                createdAt: created
            )
        }
        #endif
        return FindingIdentity(canonicalPath: canonical.path, createdAt: created)
    }
}
