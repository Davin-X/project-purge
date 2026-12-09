import Foundation

public enum ShelfItemKind: String, Codable, Sendable {
    case application
    case installer
}

public struct VersionShelfCandidate: Identifiable, Codable, Sendable {
    public let id: UUID
    public let name: String
    public let path: String
    public let version: String
    public let bundleIdentifier: String?
    public let kind: ShelfItemKind
    public let sizeBytes: UInt64
    public let reason: String

    public var size: String {
        ByteCountFormatter.string(fromByteCount: Int64(sizeBytes), countStyle: .file)
    }

    public init(id: UUID = UUID(), name: String, path: String, version: String,
                bundleIdentifier: String?, kind: ShelfItemKind, sizeBytes: UInt64,
                reason: String) {
        self.id = id
        self.name = name
        self.path = path
        self.version = version
        self.bundleIdentifier = bundleIdentifier
        self.kind = kind
        self.sizeBytes = sizeBytes
        self.reason = reason
    }
}

public struct VersionShelfEntry: Identifiable, Codable, Sendable {
    public let id: UUID
    public let name: String
    public let version: String
    public let originalPath: String
    public let archivedPath: String
    public let kind: ShelfItemKind
    public let archivedAt: Date
}

public struct VersionShelfScanResult: Sendable, Codable {
    public let candidates: [VersionShelfCandidate]
    public let issues: [ScanIssue]

    public init(candidates: [VersionShelfCandidate], issues: [ScanIssue] = []) {
        self.candidates = candidates
        self.issues = issues
    }
}

public enum VersionShelf {
    public static var root: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/ProjectPurge/VersionShelf", isDirectory: true)
    }

    public static func scan(
        applicationsRoots: [URL]? = nil,
        downloadsRoot: URL? = nil
    ) -> VersionShelfScanResult {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let appRoots = applicationsRoots ?? [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true)
        ]
        let downloads = downloadsRoot ?? home.appendingPathComponent("Downloads", isDirectory: true)
        var bundles: [AppBundleRecord] = []
        var issues: [ScanIssue] = []
        for root in appRoots where fm.fileExists(atPath: root.path) {
            bundles.append(contentsOf: findApps(in: root, isInstalledRoot: true, fm: fm, issues: &issues))
        }
        if fm.fileExists(atPath: downloads.path) {
            bundles.append(contentsOf: findApps(in: downloads, isInstalledRoot: false, fm: fm, issues: &issues))
        }

        var candidates = olderApplicationCopies(bundles, fm: fm)
        candidates.append(contentsOf: olderInstallers(in: downloads, fm: fm, issues: &issues))
        let sorted = candidates.sorted {
            $0.sizeBytes != $1.sizeBytes ? $0.sizeBytes > $1.sizeBytes : $0.path < $1.path
        }
        return VersionShelfScanResult(candidates: sorted, issues: issues)
    }

    public static func archivedEntries(at shelfRoot: URL = root) -> [VersionShelfEntry] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: shelfRoot.path) else { return [] }
        let enumerator = fm.enumerator(
            at: shelfRoot,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )
        var entries: [VersionShelfEntry] = []
        while let url = enumerator?.nextObject() as? URL {
            guard url.lastPathComponent == "entry.json",
                  let data = try? Data(contentsOf: url),
                  let entry = try? JSONDecoder().decode(VersionShelfEntry.self, from: data)
            else { continue }
            entries.append(entry)
        }
        return entries.sorted { $0.archivedAt > $1.archivedAt }
    }

    private struct AppBundleRecord {
        let url: URL
        let identifier: String
        let version: String
        let installed: Bool
    }

    private static func findApps(in root: URL, isInstalledRoot: Bool, fm: FileManager,
                                 issues: inout [ScanIssue]) -> [AppBundleRecord] {
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            issues.append(ScanIssue(path: root.path, message: "Could not enumerate directory."))
            return []
        }
        var records: [AppBundleRecord] = []
        while let url = enumerator.nextObject() as? URL {
            guard url.pathExtension.lowercased() == "app" else { continue }
            enumerator.skipDescendants()
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink != true,
                  let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
                  let identifier = info["CFBundleIdentifier"] as? String,
                  let version = (info["CFBundleShortVersionString"] as? String)
                    ?? (info["CFBundleVersion"] as? String)
            else { continue }
            records.append(AppBundleRecord(url: url, identifier: identifier, version: version, installed: isInstalledRoot))
        }
        return records
    }

    private static func olderApplicationCopies(_ records: [AppBundleRecord], fm: FileManager) -> [VersionShelfCandidate] {
        let groups = Dictionary(grouping: records, by: \.identifier)
        var results: [VersionShelfCandidate] = []
        for group in groups.values where group.count > 1 {
            let newest = group.max { lhs, rhs in
                if lhs.installed != rhs.installed {
                    return !lhs.installed && rhs.installed
                }
                let comparison = compareVersions(lhs.version, rhs.version)
                return comparison == .orderedAscending
            }
            guard let newest else { continue }
            for record in group
                where record.url != newest.url
                    && compareVersions(record.version, newest.version) != .orderedDescending {
                results.append(VersionShelfCandidate(
                    name: record.url.deletingPathExtension().lastPathComponent,
                    path: record.url.path,
                    version: record.version,
                    bundleIdentifier: record.identifier,
                    kind: .application,
                    sizeBytes: directorySize(at: record.url, fm: fm),
                    reason: "A newer copy (\(newest.version)) is present at \(newest.url.path)"
                ))
            }
        }
        return results
    }

    private static func olderInstallers(in downloads: URL, fm: FileManager,
                                        issues: inout [ScanIssue]) -> [VersionShelfCandidate] {
        let supportedExtensions: Set<String> = ["dmg", "pkg", "xip", "zip"]
        let files: [URL]
        do {
            files = try fm.contentsOfDirectory(
                at: downloads,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            issues.append(ScanIssue(
                path: downloads.path,
                message: "Could not read directory: \(error.localizedDescription)"
            ))
            return []
        }

        let versioned = files.compactMap { url -> (URL, String, String, UInt64)? in
            guard supportedExtensions.contains(url.pathExtension.lowercased()),
                  let versionMatch = versionedName(url.deletingPathExtension().lastPathComponent),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true
            else { return nil }
            return (url, versionMatch.name, versionMatch.version, UInt64(values.fileSize ?? 0))
        }
        let groups = Dictionary(grouping: versioned, by: { $0.1.lowercased() })
        var results: [VersionShelfCandidate] = []
        for group in groups.values where group.count > 1 {
            guard let newest = group.max(by: { compareVersions($0.2, $1.2) == .orderedAscending }) else { continue }
            for item in group where item.0 != newest.0 {
                results.append(VersionShelfCandidate(
                    name: item.0.lastPathComponent,
                    path: item.0.path,
                    version: item.2,
                    bundleIdentifier: nil,
                    kind: .installer,
                    sizeBytes: item.3,
                    reason: "A newer installer version (\(newest.2)) is in Downloads"
                ))
            }
        }
        return results
    }

    private static func versionedName(_ name: String) -> (name: String, version: String)? {
        let pattern = #"(?i)[-_ ]v?(\d+(?:[._-]\d+){1,3})$"#
        guard let range = name.range(of: pattern, options: .regularExpression) else { return nil }
        let suffix = String(name[range])
        let version = suffix.trimmingCharacters(in: CharacterSet(charactersIn: "-_ v"))
        let base = String(name[..<range.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: "-_ "))
        guard !base.isEmpty, !version.isEmpty else { return nil }
        return (base, version)
    }

    private static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = lhs.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        let right = rhs.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a < b ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    private static func directorySize(at url: URL, fm: FileManager) -> UInt64 {
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: UInt64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            total += UInt64(values.fileSize ?? 0)
        }
        return total
    }
}
