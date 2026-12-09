import Foundation

public enum PurgeCategory: String, Sendable, Codable, CaseIterable {
    case buildFolder = "Build folder"
    case packageCache = "Package cache"
    case xcodeCache = "Xcode cache"
}

public struct PurgeItem: Identifiable, Sendable, Codable {
    public let id: UUID
    public let name: String
    public let path: String
    public let category: PurgeCategory
    public let sizeBytes: UInt64
    public let detail: String

    public var size: String {
        ByteCountFormatter.string(fromByteCount: Int64(sizeBytes), countStyle: .file)
    }

    public init(id: UUID = UUID(), name: String, path: String, category: PurgeCategory,
                sizeBytes: UInt64, detail: String) {
        self.id = id
        self.name = name
        self.path = path
        self.category = category
        self.sizeBytes = sizeBytes
        self.detail = detail
    }
}

public struct ScanIssue: Sendable, Codable, Hashable {
    public let path: String
    public let message: String

    public init(path: String, message: String) {
        self.path = path
        self.message = message
    }
}

public struct PurgeScanSummary: Sendable, Codable {
    public let items: [PurgeItem]
    public let issues: [ScanIssue]

    public var sizeBytes: UInt64 { items.reduce(0) { $0 + $1.sizeBytes } }
    public var size: String { ByteCountFormatter.string(fromByteCount: Int64(sizeBytes), countStyle: .file) }

    public init(items: [PurgeItem], issues: [ScanIssue] = []) {
        self.items = items
        self.issues = issues
    }
}

public enum ProjectPurgeScanner {
    // Hidden directory names (.next, .turbo, .parcel-cache, .nuxt) are not
    // reachable while traversal skips hidden entries. Re-add them when hidden
    // traversal lands (Batch 1).
    private static let buildNames: Set<String> = [
        "node_modules", "target", "build", "dist", "DerivedData", "Pods"
    ]

    private static let defaultRoots: [String] = [
        "Development", "Developer", "Projects", "code", "Code", "src",
    ]

    private static let cacheRoots: [String] = [
        "Library/Developer/Xcode/DerivedData",
        "Library/Caches",
        ".npm",
        ".cache",
        ".cargo",
        "go/pkg/mod/cache",
    ]

    public static func scan(customRoots: [URL]? = nil) -> PurgeScanSummary {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let explicitRoots = customRoots
        let roots: [URL]
        if let explicitRoots {
            roots = explicitRoots
        } else {
            roots = defaultRoots.map { home.appendingPathComponent($0) }
                + cacheRoots.map { home.appendingPathComponent($0) }
        }

        var found: [PurgeItem] = []
        var issues: [ScanIssue] = []
        var seen = Set<String>()
        for root in roots {
            guard fm.fileExists(atPath: root.path) else {
                if explicitRoots != nil {
                    issues.append(ScanIssue(path: root.path, message: "Root does not exist."))
                }
                continue
            }
            let cacheRoot = root.path.contains("/Library/Caches")
                || root.path.hasSuffix("/.npm")
                || root.path.hasSuffix("/.cache")
                || root.path.hasSuffix("/.cargo")
                || root.path.hasSuffix("/go/pkg/mod/cache")
            if cacheRoot || root.path.hasSuffix("/DerivedData") {
                addCacheItem(for: root, home: home, seen: &seen, found: &found, issues: &issues, fm: fm)
            } else {
                scanDirectory(root, home: home, fm: fm, seen: &seen, found: &found, issues: &issues)
            }
        }
        found.sort { $0.sizeBytes != $1.sizeBytes ? $0.sizeBytes > $1.sizeBytes : $0.path < $1.path }
        return PurgeScanSummary(items: found, issues: issues)
    }

    private static func scanDirectory(_ directory: URL, home: URL, fm: FileManager,
                                      seen: inout Set<String>, found: inout [PurgeItem],
                                      issues: inout [ScanIssue]) {
        let children: [URL]
        do {
            children = try fm.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            issues.append(ScanIssue(
                path: directory.path,
                message: "Could not read directory: \(error.localizedDescription)"
            ))
            return
        }

        for child in children {
            let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true { continue }
            guard values?.isDirectory == true else { continue }

            let name = child.lastPathComponent
            if buildNames.contains(name) {
                let category: PurgeCategory = name == "DerivedData" ? .xcodeCache : .buildFolder
                let size = directorySize(at: child, fm: fm, issues: &issues)
                if size >= 1024 * 1024 {
                    let key = child.path
                    if seen.insert(key).inserted {
                        found.append(PurgeItem(
                            name: name,
                            path: child.path,
                            category: category,
                            sizeBytes: size,
                            detail: relativeDescription(for: child, home: home)
                        ))
                    }
                }
                if name == "node_modules" || name == "Pods" || name == "DerivedData" { continue }
            }

            if !["Library", "Applications", ".git", ".venv", "venv", "vendor"].contains(name) {
                scanDirectory(child, home: home, fm: fm, seen: &seen, found: &found, issues: &issues)
            }
        }

        if directory.path.contains("/Library/Caches") || directory.path.contains("/.cache")
            || directory.path.contains("/.npm") || directory.path.contains("/.cargo") {
            addCacheItem(for: directory, home: home, seen: &seen, found: &found, issues: &issues, fm: fm)
        }
    }

    private static func addCacheItem(for directory: URL, home: URL, seen: inout Set<String>,
                                     found: inout [PurgeItem], issues: inout [ScanIssue],
                                     fm: FileManager) {
        let size = directorySize(at: directory, fm: fm, issues: &issues)
        guard size >= 1024 * 1024 else { return }
        if seen.insert(directory.path).inserted {
            let category: PurgeCategory = directory.path.contains("DerivedData") ? .xcodeCache : .packageCache
            found.append(PurgeItem(
                name: directory.lastPathComponent,
                path: directory.path,
                category: category,
                sizeBytes: size,
                detail: relativeDescription(for: directory, home: home)
            ))
        }
    }

    private static func relativeDescription(for url: URL, home: URL) -> String {
        let path = url.path
        if path.hasPrefix(home.path) {
            let relative = String(path.dropFirst(home.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return "~/" + relative
        }
        return path
    }

    private static func directorySize(at url: URL, fm: FileManager,
                                      issues: inout [ScanIssue]) -> UInt64 {
        guard let enumerator = fm.enumerator(
            at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            issues.append(ScanIssue(
                path: url.path,
                message: "Could not enumerate directory to estimate size."
            ))
            return 0
        }
        var total: UInt64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            total += UInt64(values.fileSize ?? 0)
        }
        return total
    }
}
