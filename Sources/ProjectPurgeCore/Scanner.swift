import Foundation

public enum PurgeCategory: String, Sendable, Codable, CaseIterable, Hashable {
    case buildFolder = "Build folder"
    case packageCache = "Package cache"
    case xcodeCache = "Xcode cache"
    case xcodeArchive = "Xcode archive"
    case simulatorData = "Simulator data"
    case deviceSupport = "Device support"
    case containerData = "Container data"
    case appCache = "App cache"
    case oldExtension = "Old extension"
    case agentWorktree = "Agent worktree"
}

/// Which repository a finding belongs to, when the scan can prove one.
public struct ProjectReference: Sendable, Codable, Hashable {
    public let name: String
    public let root: String

    public init(name: String, root: String) {
        self.name = name
        self.root = root
    }
}

/// Aggregation of findings by project. Derived from items; never an item itself.
public struct ScanGroup: Sendable, Codable {
    public let name: String
    public let root: String
    public let estimatedAllocatedBytes: UInt64
    public let itemCount: Int

    public init(name: String, root: String,
                estimatedAllocatedBytes: UInt64, itemCount: Int) {
        self.name = name
        self.root = root
        self.estimatedAllocatedBytes = estimatedAllocatedBytes
        self.itemCount = itemCount
    }
}

public struct PurgeItem: Identifiable, Sendable, Codable {
    public let identity: FindingIdentity
    public let name: String
    public let path: String
    public let category: PurgeCategory
    public let estimatedAllocatedBytes: UInt64
    public let fileCount: Int
    public let evidence: String
    public let detail: String
    public let project: ProjectReference?
    /// Newest source change in the project holding this finding. Nil when the
    /// age is unknown (package caches, unreadable folders, or a scan limit).
    public let lastModified: Date?
    /// A git checkout sits inside, so the folder may hold work that exists nowhere else.
    public let containsRepository: Bool

    public let containsProtection: Bool?
    let hasHardLinks: Bool?
    /// Sizes by name inside a folder many tools share, so its total can be explained.
    public let contents: [String: UInt64]?

    public var id: FindingIdentity { identity }

    public var size: String {
        ByteCountFormatter.string(fromByteCount: Int64(estimatedAllocatedBytes), countStyle: .file)
    }

    /// "changed 5 months ago"; nil when the age is unknown.
    public var ageDescription: String? {
        guard let lastModified else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return "changed " + formatter.localizedString(for: lastModified, relativeTo: Date())
    }

    /// True only when the age is known and at least `days` old.
    public func isOlderThan(days: Int, now: Date = Date()) -> Bool {
        guard let lastModified else { return false }
        return lastModified <= now.addingTimeInterval(-Double(days) * 86_400)
    }

    public init(identity: FindingIdentity, name: String, path: String,
                category: PurgeCategory, estimatedAllocatedBytes: UInt64,
                fileCount: Int = 0, evidence: String = "", detail: String,
                project: ProjectReference? = nil, lastModified: Date? = nil,
                containsRepository: Bool = false, containsProtection: Bool = false, hasHardLinks: Bool = false,
                contents: [String: UInt64]? = nil) {
        self.identity = identity
        self.name = name
        self.path = path
        self.category = category
        self.estimatedAllocatedBytes = estimatedAllocatedBytes
        self.fileCount = fileCount
        self.evidence = evidence
        self.detail = detail
        self.project = project
        self.lastModified = lastModified
        self.containsRepository = containsRepository
        self.containsProtection = containsProtection ? true : nil
        self.hasHardLinks = hasHardLinks ? true : nil
        self.contents = contents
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

public struct ScanStats: Sendable, Codable {
    public let roots: [String]
    public let directoriesVisited: Int
    public let entriesVisited: Int
    public let cancelled: Bool
    public let limitsHit: [String]
    public let measurement: String

    public init(roots: [String], directoriesVisited: Int, entriesVisited: Int,
                cancelled: Bool, limitsHit: [String], measurement: String) {
        self.roots = roots
        self.directoriesVisited = directoriesVisited
        self.entriesVisited = entriesVisited
        self.cancelled = cancelled
        self.limitsHit = limitsHit
        self.measurement = measurement
    }

    public static let empty = ScanStats(
        roots: [], directoriesVisited: 0, entriesVisited: 0,
        cancelled: false, limitsHit: [], measurement: "allocated-estimate"
    )
}

public struct PurgeScanSummary: Sendable, Codable {
    public let schemaVersion: Int
    public let scan: ScanStats
    public let items: [PurgeItem]
    public let issues: [ScanIssue]
    public let groups: [ScanGroup]

    public var sizeBytes: UInt64 {
        items.reduce(0) { $0 + $1.estimatedAllocatedBytes }
    }

    public var size: String {
        ByteCountFormatter.string(fromByteCount: Int64(sizeBytes), countStyle: .file)
    }

    public init(items: [PurgeItem], issues: [ScanIssue] = [], scan: ScanStats = .empty,
                schemaVersion: Int = ProjectPurgeScanner.schemaVersion,
                groups: [ScanGroup]? = nil) {
        self.schemaVersion = schemaVersion
        self.scan = scan
        self.items = items
        self.issues = issues
        self.groups = groups ?? PurgeScanSummary.makeGroups(from: items)
    }

    /// Groups are derived from items so a project can never add size of its own.
    private static func makeGroups(from items: [PurgeItem]) -> [ScanGroup] {
        var byRoot: [String: (name: String, bytes: UInt64, count: Int)] = [:]
        for item in items {
            guard let project = item.project else { continue }
            var entry = byRoot[project.root] ?? (project.name, 0, 0)
            entry.bytes += item.estimatedAllocatedBytes
            entry.count += 1
            byRoot[project.root] = entry
        }
        return byRoot.map {
            ScanGroup(name: $0.value.name, root: $0.key,
                      estimatedAllocatedBytes: $0.value.bytes,
                      itemCount: $0.value.count)
        }.sorted {
            $0.estimatedAllocatedBytes != $1.estimatedAllocatedBytes
                ? $0.estimatedAllocatedBytes > $1.estimatedAllocatedBytes
                : $0.root < $1.root
        }
    }
}

public enum ProjectPurgeScanner {
    public static let schemaVersion = 1
    static let depthLimitPrefix = "Skipped folders nested deeper than"

    private static let pruneNames: Set<String> = [
        ".git", "vendor", "Library", "Applications"
    ]

    /// Editors whose `extensions` folder holds installed code that must not be touched.
    static let editorFolders = [".vscode", ".vscode-insiders", ".cursor", ".windsurf"]

    private static func isEditorExtensions(_ url: URL) -> Bool {
        url.lastPathComponent == "extensions"
            && editorFolders.contains(url.deletingLastPathComponent().lastPathComponent)
    }

    private static func isAgentWorktrees(_ url: URL) -> Bool {
        url.lastPathComponent == "worktrees"
            && url.deletingLastPathComponent().lastPathComponent == ".claude"
    }

    /// Versions the editor itself marked for removal in `.obsolete`. The file is
    /// untrusted: only a real folder directly inside `extensions` counts.
    static func obsoleteExtensions(in folder: URL) -> [URL] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(".obsolete")),
              let marked = try? JSONDecoder().decode([String: Bool].self, from: data) else { return [] }
        return marked.filter(\.value).keys.sorted().compactMap { name in
            // No dot names: that rules out `.`, `..` and `.git`.
            guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/") else { return nil }
            let url = folder.appendingPathComponent(name, isDirectory: true)
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true ? url : nil
        }
    }

    private static func isDescendant(_ candidate: URL, of ancestor: URL) -> Bool {
        let ancestorComponents = ancestor.pathComponents
        let candidateComponents = candidate.pathComponents
        guard candidateComponents.count >= ancestorComponents.count else { return false }
        return Array(candidateComponents.prefix(ancestorComponents.count)) == ancestorComponents
    }

    /// Drops duplicate or nested roots so the same bytes are never reported twice.
    /// The outer root wins, except over a nested cache it would not report as one:
    /// that stays a root of its own and the outer walk steps around it.
    private static func deduplicateRoots(_ roots: [URL]) -> (kept: [URL], skipped: [URL]) {
        let canonical = roots.map { $0.standardizedFileURL.resolvingSymlinksInPath() }
        var kept: [URL] = []
        var skipped: [URL] = []
        for (index, root) in roots.enumerated() {
            var redundant = false
            for (otherIndex, other) in canonical.enumerated() where otherIndex != index {
                guard isDescendant(canonical[index], of: other) else { continue }
                if canonical[index].path == other.path {
                    redundant = otherIndex < index
                } else {
                    // A cache root is measured whole, so it already covers anything inside it.
                    let between = canonical[index].pathComponents.dropFirst(other.pathComponents.count)
                    redundant = RootProviders.match(for: other) != nil
                        || (RootProviders.match(for: canonical[index]) == nil
                            && !between.contains(where: pruneNames.contains))
                }
                if redundant { break }
            }
            if redundant { skipped.append(root) } else { kept.append(root) }
        }
        return (kept, skipped)
    }

    public static func scan(_ configuration: ScanConfiguration) -> PurgeScanSummary {
        scan(configuration, cachedProviders: [:])
    }

    /// Display only. Refresh project trees while retaining previously measured global buckets.
    /// Cleanup plans always call scan(_:) with no cached measurements.
    public static func refreshProjects(_ configuration: ScanConfiguration, previous: [PurgeItem]) -> PurgeScanSummary {
        let cached = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return scan(configuration, cachedProviders: cached)
    }

    private static func scan(_ configuration: ScanConfiguration,
                             cachedProviders: [FindingIdentity: PurgeItem]) -> PurgeScanSummary {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let detector = DefaultDetector()
        let requestedRoots = ProjectPurgeScanner.deduplicateRoots(configuration.roots)

        let rootPaths = requestedRoots.kept.map { $0.standardizedFileURL.resolvingSymlinksInPath() }
        let rootNames = Set(rootPaths.map(\.lastPathComponent))

        var items: [PurgeItem] = []
        var issues: [ScanIssue] = configuration.rootsAreExplicit
            ? requestedRoots.skipped.map {
                ScanIssue(
                    path: $0.path,
                    message: "Root is inside another scan root; skipped to avoid double counting."
                )
            }
            : []
        var limitsHit: [String] = []
        var seenFindings = Set<String>()
        var seenHardLinks = Set<FileKey>()
        var scannedRoots: [String] = []
        var directoriesVisited = 0
        var entriesVisited = 0
        var cancelled = false
        // The entry limit is per root, so one huge cache cannot hide the roots after it.
        var rootStart = 0
        var stoppedByLimit = false
        var depthLimitReported = false
        var lastProgress = Date.distantPast
        // One age probe per project folder, shared by all findings in it.
        var ageCache: [String: Date?] = [:]

        func relative(_ url: URL) -> String {
            let path = url.path
            let homePath = home.path
            if path == homePath { return "~" }
            let prefix = homePath.hasSuffix("/") ? homePath : homePath + "/"
            guard path.hasPrefix(prefix) else { return path }
            return "~/" + String(path.dropFirst(prefix.count))
        }

        func isCancelled() -> Bool {
            configuration.isCancelled?() ?? false
        }

        func lastModified(for url: URL, category: PurgeCategory) -> Date? {
            // Only build folders sit in a project; caches are single buckets.
            guard category == .buildFolder else { return nil }
            let holder = url.deletingLastPathComponent()
            let key = holder.standardizedFileURL.resolvingSymlinksInPath().path
            if let cached = ageCache[key] { return cached }
            let date = FileAge.newestModification(
                in: holder,
                maxEntries: configuration.maxEntries,
                isCancelled: configuration.isCancelled
            )
            ageCache[key] = date
            return date
        }

        func reportProgress(_ path: String, force: Bool = false, measuredDirectories: Int = 0, measuredEntries: Int = 0) {
            guard let progress = configuration.progress else { return }
            let now = Date()
            if !force && now.timeIntervalSince(lastProgress) < 0.1 { return }
            lastProgress = now
            progress(ScanProgress(
                directoriesVisited: directoriesVisited + measuredDirectories,
                entriesVisited: entriesVisited + measuredEntries,
                findings: items.count,
                currentPath: path
            ))
        }

        func record(_ url: URL, name: String, category: PurgeCategory,
                    evidence: String, project: ProjectReference?) {
            let identity = FindingIdentity.make(for: url)
            guard seenFindings.insert(identity.canonicalPath).inserted else { return }
            let measurement = MeasurementEngine.measure(
                url, maxEntries: max(0, configuration.maxEntries - (entriesVisited - rootStart)),
                seenHardLinks: &seenHardLinks, issues: &issues,
                isCancelled: configuration.isCancelled,
                progress: { reportProgress($0, measuredDirectories: $1, measuredEntries: $2) }
            )
            directoriesVisited += measurement.directoriesVisited
            entriesVisited += measurement.entriesVisited
            if measurement.cancelled { cancelled = true }
            if measurement.limitHit {
                limitsHit.append("Maximum entries \(configuration.maxEntries) reached while measuring \(relative(url)).")
                stoppedByLimit = true
            }
            guard measurement.allocatedBytes > 0 || measurement.fileCount > 0 else { return }
            items.append(PurgeItem(
                identity: identity,
                name: name,
                path: identity.canonicalPath,
                category: category,
                estimatedAllocatedBytes: measurement.allocatedBytes,
                fileCount: measurement.fileCount,
                evidence: evidence,
                detail: relative(url),
                project: project,
                lastModified: lastModified(for: url, category: category),
                containsRepository: measurement.containsRepository,
                containsProtection: measurement.containsProtection || measurement.limitHit || measurement.cancelled,
                hasHardLinks: measurement.hasHardLinks,
                contents: url.lastPathComponent == ".cache" && !measurement.contents.isEmpty ? measurement.contents : nil
            ))
        }

        // Installed extensions carry their own `node_modules`, so this folder is never walked.
        func recordObsolete(in folder: URL) {
            for url in ProjectPurgeScanner.obsoleteExtensions(in: folder) {
                record(url, name: url.lastPathComponent, category: .oldExtension,
                       evidence: "Old extension version the editor marked for removal", project: nil)
            }
        }

        for root in requestedRoots.kept {
            if isCancelled() { cancelled = true; break }
            rootStart = entriesVisited
            stoppedByLimit = false
            let rootURL = root.standardizedFileURL
            guard fm.fileExists(atPath: rootURL.path) else {
                if configuration.rootsAreExplicit {
                    issues.append(ScanIssue(path: root.path, message: "Root does not exist."))
                }
                continue
            }
            // Measurement never follows symlinks, so a linked root would silently read as empty.
            if (try? rootURL.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                issues.append(ScanIssue(
                    path: root.path,
                    message: "Root is a symlink; pass its target with --root to scan it."
                ))
                continue
            }

            scannedRoots.append(relative(rootURL))

            // Provider roots are reported as one bucket, not descended.
            if let match = RootProviders.match(for: rootURL) {
                let identity = FindingIdentity.make(for: rootURL)
                if let cached = cachedProviders[identity], cached.category == match.category,
                   cached.containsProtection != true, cached.hasHardLinks != true {
                    items.append(cached)
                    continue
                }
                record(rootURL, name: rootURL.lastPathComponent,
                       category: match.category, evidence: match.evidence, project: nil)
                reportProgress(rootURL.path, force: true)
                if cancelled { break }
                continue
            }

            if ProjectPurgeScanner.isEditorExtensions(rootURL) {
                recordObsolete(in: rootURL)
                reportProgress(rootURL.path, force: true)
                if cancelled { break }
                continue
            }

            var stack: [(url: URL, depth: Int, project: ProjectReference?)] = [(rootURL, 0, nil)]
            while let entry = stack.popLast() {
                if isCancelled() { cancelled = true; break }

                directoriesVisited += 1

                let children: [URL]
                do {
                    children = try fm.contentsOfDirectory(
                        at: entry.url,
                        includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                        options: []
                    )
                } catch {
                    issues.append(ScanIssue(
                        path: entry.url.path,
                        message: "Could not read directory: \(error.localizedDescription)"
                    ))
                    continue
                }

                // A directory with a `.git` child is a repository root and
                // overrides any outer project for its subtree.
                let currentProject: ProjectReference?
                if children.contains(where: { $0.lastPathComponent == ".git" }) {
                    let canonical = entry.url.standardizedFileURL.resolvingSymlinksInPath()
                    currentProject = ProjectReference(
                        name: canonical.lastPathComponent, root: canonical.path
                    )
                } else {
                    currentProject = entry.project
                }

                for child in children {
                    if isCancelled() { cancelled = true; break }
                    if stoppedByLimit { break }

                    let values = try? child.resourceValues(
                        forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
                    )
                    if values?.isSymbolicLink == true { continue }
                    guard values?.isDirectory == true else { continue }

                    let name = child.lastPathComponent
                    if ProjectPurgeScanner.isAgentWorktrees(entry.url) {
                        record(child, name: name, category: .agentWorktree,
                               evidence: "Git worktree made by an AI agent", project: currentProject)
                        continue
                    }
                    if ProjectPurgeScanner.pruneNames.contains(name) { continue }
                    // Scanned as its own root.
                    if rootNames.contains(name),
                       rootPaths.contains(where: { $0.path == child.resolvingSymlinksInPath().path }) {
                        continue
                    }
                    if ProjectPurgeScanner.isEditorExtensions(child) {
                        recordObsolete(in: child)
                        continue
                    }
                    // `venv` is an ordinary word; only a real virtual environment counts.
                    if name == "venv" || name == ".venv",
                       !fm.fileExists(atPath: child.appendingPathComponent("pyvenv.cfg").path) {
                        continue
                    }

                    // Only a directory beyond the limit can hide a finding, so
                    // files and pruned directories never count as a limit hit.
                    let childDepth = entry.depth + 1
                    if childDepth > configuration.maxDepth {
                        if !depthLimitReported {
                            limitsHit.append("\(Self.depthLimitPrefix) \(configuration.maxDepth) levels.")
                            depthLimitReported = true
                        }
                        continue
                    }

                    entriesVisited += 1
                    if entriesVisited - rootStart > configuration.maxEntries {
                        limitsHit.append("Maximum entries \(configuration.maxEntries) reached.")
                        stoppedByLimit = true
                        break
                    }

                    // A match that holds another root (`~/.gradle`) is walked, not counted twice.
                    if let match = detector.match(directoryName: name),
                       !rootPaths.contains(where: {
                           ProjectPurgeScanner.isDescendant($0, of: child.resolvingSymlinksInPath())
                       }) {
                        record(child, name: name, category: match.category,
                               evidence: match.evidence, project: currentProject)
                        continue // a reported artifact owns its descendants
                    }

                    stack.append((child, childDepth, currentProject))
                }

                if cancelled || stoppedByLimit { break }
                reportProgress(entry.url.path)
            }

            if cancelled { break }
        }

        if scannedRoots.isEmpty && issues.isEmpty {
            issues.append(ScanIssue(
                path: configuration.roots.first?.path ?? home.path,
                message: "No scan roots exist. Pass --root PATH to scan a directory."
            ))
        }

        items.sort {
            $0.estimatedAllocatedBytes != $1.estimatedAllocatedBytes
                ? $0.estimatedAllocatedBytes > $1.estimatedAllocatedBytes
                : $0.path < $1.path
        }

        let stats = ScanStats(
            roots: scannedRoots,
            directoriesVisited: directoriesVisited,
            entriesVisited: entriesVisited,
            cancelled: cancelled,
            limitsHit: limitsHit,
            measurement: "allocated-estimate"
        )
        return PurgeScanSummary(items: items, issues: issues, scan: stats)
    }
}
