import Foundation

/// Size and file count captured when a plan is made.
public struct PlanInventory: Sendable, Codable, Hashable {
    public let fileCount: Int
    public let estimatedAllocatedBytes: UInt64

    // Execution requires a fresh in-process plan. Never persist random Hasher output.
    var fingerprint: Int? = nil
    private enum CodingKeys: CodingKey { case fileCount, estimatedAllocatedBytes }

    public init(fileCount: Int, estimatedAllocatedBytes: UInt64, fingerprint: Int? = nil) {
        self.fingerprint = fingerprint
        self.fileCount = fileCount
        self.estimatedAllocatedBytes = estimatedAllocatedBytes
    }
}

public struct CleanupPlanItem: Sendable, Codable {
    public let item: PurgeItem
    public let inventory: PlanInventory

    public init(item: PurgeItem, inventory: PlanInventory) {
        self.item = item
        self.inventory = inventory
    }
}

public struct CleanupPlan: Sendable, Codable {
    public let schemaVersion: Int
    public let items: [CleanupPlanItem]
    public let issues: [ScanIssue]
    public let cancelled: Bool

    public init(schemaVersion: Int, items: [CleanupPlanItem],
                issues: [ScanIssue], cancelled: Bool) {
        self.schemaVersion = schemaVersion
        self.items = items
        self.issues = issues
        self.cancelled = cancelled
    }
}

public enum CleanupOutcome: String, Sendable, Codable {
    case moved
    case failed
}

public struct CleanupResultItem: Sendable, Codable {
    public let path: String
    public let category: PurgeCategory
    public let outcome: CleanupOutcome
    public let message: String
    public let trashedPath: String?

    public init(path: String, category: PurgeCategory, outcome: CleanupOutcome,
                message: String, trashedPath: String?) {
        self.path = path
        self.category = category
        self.outcome = outcome
        self.message = message
        self.trashedPath = trashedPath
    }
}

public struct CleanupResult: Sendable, Codable {
    public let schemaVersion: Int
    public let results: [CleanupResultItem]
    public let issues: [ScanIssue]
    public let cancelled: Bool

    public init(schemaVersion: Int, results: [CleanupResultItem],
                issues: [ScanIssue] = [], cancelled: Bool) {
        self.schemaVersion = schemaVersion
        self.results = results
        self.issues = issues
        self.cancelled = cancelled
    }

    public var moved: Int { results.filter { $0.outcome == .moved }.count }
    public var failures: Int { results.filter { $0.outcome == .failed }.count }
}

/// Moves a path off its current location. The only production implementation
/// uses the macOS Trash; tests inject a fake.
public protocol TrashMoving: Sendable {
    func trash(_ url: URL) throws -> URL?
}

public struct FileManagerTrashMover: TrashMoving {
    public init() {}

    public func trash(_ url: URL) throws -> URL? {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return resulting as URL?
    }
}

public enum CleanupEngine {
    /// Categories this build is allowed to move. Everything else stays plan-only.
    public static let cleanableCategories: Set<PurgeCategory> = [
        .buildFolder, .packageCache, .xcodeCache, .appCache, .oldExtension
    ]

    private static let xcodeRunningReason =
        "Xcode or xcodebuild is running, so DerivedData is plan-only until you quit it and scan again"

    /// True while Xcode or a terminal build may be writing DerivedData.
    public static func isXcodeRunning() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-x", "Xcode|xcodebuild"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return true }
        process.waitUntilExit()
        return process.terminationStatus != 1  // 1 is "no match"; anything else fails closed
    }

    /// `confirmed` is what the user was shown when they agreed; a different
    /// folder now at one of those paths blocks the plan.
    public static func makePlan(selections: [String],
                                configuration: ScanConfiguration,
                                confirmed: [FindingIdentity] = []) -> CleanupPlan {
        let summary = ProjectPurgeScanner.scan(configuration)
        var issues: [ScanIssue] = []
        var wasCancelled = summary.scan.cancelled
        if summary.scan.cancelled {
            issues.append(ScanIssue(path: "", message: "Scan was cancelled; plan is incomplete."))
        }
        // The depth limit only hides folders from discovery; a selection that was
        // found is still measured in full, so it does not block.
        for limit in summary.scan.limitsHit where !limit.hasPrefix(ProjectPurgeScanner.depthLimitPrefix) {
            issues.append(ScanIssue(path: "", message: "\(limit) Plan may be incomplete."))
        }
        // Only issues that touch a selection, or a root the user passed, block this plan.
        // A default root macOS will not let us read must not block everything else.
        let selected = selections.map(canonicalPath)
        let rootPaths = configuration.rootsAreExplicit
            ? Set(configuration.roots.flatMap { [$0.path, $0.standardizedFileURL.path] })
            : []
        issues.append(contentsOf: summary.issues.filter { issue in
            if issue.path.isEmpty || rootPaths.contains(issue.path) { return true }
            let path = canonicalPath(issue.path)
            return selected.contains {
                $0 == path || isDescendant(path, of: $0) || isDescendant($0, of: path)
            }
        })

        let byPath = Dictionary(
            summary.items.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let confirmedByPath = Dictionary(
            confirmed.map { ($0.canonicalPath, $0) }, uniquingKeysWith: { first, _ in first }
        )
        var matched: [CleanupPlanItem] = []
        var seenSelections = Set<String>()

        for raw in selections {
            let path = canonicalPath(raw)
            guard seenSelections.insert(path).inserted else {
                issues.append(ScanIssue(path: path, message: "Path is selected more than once."))
                continue
            }
            guard let item = byPath[path] else {
                issues.append(ScanIssue(path: path, message: "Path is not a current finding."))
                continue
            }

            if !confirmed.isEmpty, confirmedByPath[item.path] != item.identity {
                issues.append(ScanIssue(
                    path: path,
                    message: "This folder was replaced after you confirmed it. Check it and confirm again."
                ))
                continue
            }

            var seenHardLinks = Set<FileKey>()
            var measurementIssues: [ScanIssue] = []
            let measurement = MeasurementEngine.measure(
                URL(fileURLWithPath: path),
                maxEntries: configuration.maxEntries,
                seenHardLinks: &seenHardLinks,
                issues: &measurementIssues,
                isCancelled: configuration.isCancelled
            )
            if !measurementIssues.isEmpty {
                issues.append(contentsOf: measurementIssues)
                issues.append(ScanIssue(
                    path: path, message: "Selection could not be fully read."
                ))
                continue
            }
            if measurement.cancelled {
                wasCancelled = true
                issues.append(ScanIssue(path: path, message: "Selection measurement was cancelled."))
                continue
            }
            if measurement.limitHit {
                issues.append(ScanIssue(
                    path: path,
                    message: "Selection exceeds the measurement limit; cannot plan a move."
                ))
                continue
            }

            matched.append(CleanupPlanItem(
                item: item,
                inventory: PlanInventory(
                    fileCount: measurement.fileCount,
                    estimatedAllocatedBytes: measurement.allocatedBytes, fingerprint: measurement.fingerprint
                )
            ))
        }

        for first in matched.indices {
            for second in matched.indices where second > first {
                let a = matched[first].item.path
                let b = matched[second].item.path
                if isDescendant(a, of: b) || isDescendant(b, of: a) {
                    issues.append(ScanIssue(
                        path: a,
                        message: "Nested selections cannot be moved together."
                    ))
                }
            }
        }

        return CleanupPlan(
            schemaVersion: ProjectPurgeScanner.schemaVersion,
            items: matched,
            issues: issues,
            cancelled: wasCancelled
        )
    }

    /// Issues that block a `--clean` run before any move happens.
    public static func executionIssues(for plan: CleanupPlan,
                                       xcodeRunning: () -> Bool = isXcodeRunning,
                                       home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [ScanIssue] {
        var issues = plan.issues
        var git = GitTrackedFiles()
        for entry in plan.items {
            if let reason = moveBlock(entry.item, git: &git, xcodeRunning: xcodeRunning, home: home) {
                issues.append(ScanIssue(
                    path: entry.item.path,
                    message: "\(reason); nothing was moved."
                ))
            }
        }
        return issues
    }

    /// Whether this exact finding may be moved. Category alone is not enough:
    /// a toolchain/config home can share a cache category.
    public static func isMoveable(_ item: PurgeItem) -> Bool {
        var git = GitTrackedFiles()
        return moveBlock(item, git: &git) == nil
    }

    /// Batched `isMoveable` for a whole scan: one `git ls-files` per repository
    /// instead of one per finding. Returns the identities that may move.
    public static func moveableIDs(_ items: [PurgeItem]) -> Set<FindingIdentity> {
        Set(items.map(\.id)).subtracting(moveBlocks(items).keys)
    }

    /// Why each plan-only finding cannot be moved. Findings not listed can be.
    public static func moveBlocks(_ items: [PurgeItem],
                                  xcodeRunning: () -> Bool = isXcodeRunning,
                                  isCancelled: () -> Bool = { false }) -> [FindingIdentity: String] {
        var git = GitTrackedFiles()
        var blocks: [FindingIdentity: String] = [:]
        for item in items {
            if isCancelled() {
                for unchecked in items { blocks[unchecked.id] = "Safety checks cancelled, plan-only" }
                break
            }
            blocks[item.id] = moveBlock(item, git: &git, xcodeRunning: xcodeRunning)
        }
        return blocks
    }

    /// A refusal result. Every planned item is reported as blocked and no mover
    /// runs. `execute` returns this shape when the plan already has issues.
    public static func blocked(plan: CleanupPlan, issues: [ScanIssue]) -> CleanupResult {
        CleanupResult(
            schemaVersion: plan.schemaVersion,
            results: plan.items.map {
                CleanupResultItem(
                    path: $0.item.path, category: $0.item.category,
                    outcome: .failed,
                    message: "Blocked; nothing was moved.",
                    trashedPath: nil
                )
            },
            issues: issues,
            cancelled: plan.cancelled
        )
    }

    public static func execute(plan: CleanupPlan,
                               configuration: ScanConfiguration,
                               mover: TrashMoving = FileManagerTrashMover(),
                               xcodeRunning: () -> Bool = isXcodeRunning,
                               home: URL = FileManager.default.homeDirectoryForCurrentUser) -> CleanupResult {
        guard plan.issues.isEmpty else {
            return blocked(plan: plan, issues: plan.issues)
        }

        var results: [CleanupResultItem] = []
        var cancelled = false
        var git = GitTrackedFiles()

        items: for entry in plan.items {
            if configuration.isCancelled?() ?? false { cancelled = true; break }

            if let reason = moveBlock(entry.item, git: &git, xcodeRunning: xcodeRunning, home: home) {
                results.append(CleanupResultItem(
                    path: entry.item.path, category: entry.item.category,
                    outcome: .failed,
                    message: "\(reason); nothing was moved.",
                    trashedPath: nil
                ))
                continue
            }

            switch revalidate(for: entry, configuration: configuration) {
            case .cancelled:
                cancelled = true
                break items
            case .failed(let reason):
                results.append(CleanupResultItem(
                    path: entry.item.path, category: entry.item.category,
                    outcome: .failed, message: reason, trashedPath: nil
                ))
                continue
            case .ok:
                break
            }

            if configuration.isCancelled?() ?? false { cancelled = true; break }

            // Measuring a large folder takes a while; Xcode may have started since the check above.
            if entry.item.category == .xcodeCache, xcodeRunning() {
                results.append(CleanupResultItem(
                    path: entry.item.path, category: entry.item.category,
                    outcome: .failed, message: "\(xcodeRunningReason); nothing was moved.",
                    trashedPath: nil
                ))
                continue
            }

            if entry.item.category == .oldExtension, !isStillObsolete(entry.item.path) {
                results.append(CleanupResultItem(
                    path: entry.item.path, category: entry.item.category,
                    outcome: .failed,
                    message: "The editor no longer marks this extension for removal; nothing was moved.",
                    trashedPath: nil
                ))
                continue
            }

            // The Git index and protection policy can change while measuring.
            var fresh = GitTrackedFiles()
            if let reason = moveBlock(entry.item, git: &fresh, xcodeRunning: { false }, home: home) {
                results.append(CleanupResultItem(path: entry.item.path, category: entry.item.category,
                    outcome: .failed, message: reason, trashedPath: nil))
                continue
            }
            if configuration.isCancelled?() ?? false { cancelled = true; break }
            do {
                let trashed = try mover.trash(URL(fileURLWithPath: entry.item.path))
                results.append(CleanupResultItem(
                    path: entry.item.path, category: entry.item.category,
                    outcome: .moved, message: "Moved to Trash.",
                    trashedPath: trashed?.path
                ))
            } catch {
                results.append(CleanupResultItem(
                    path: entry.item.path, category: entry.item.category,
                    outcome: .failed, message: error.localizedDescription,
                    trashedPath: nil
                ))
            }
        }

        return CleanupResult(
            schemaVersion: plan.schemaVersion, results: results, cancelled: cancelled
        )
    }

    // MARK: - Internals

    private enum RevalidationStatus {
        case ok
        case cancelled
        case failed(String)
    }

    private static func moveBlock(_ item: PurgeItem, git: inout GitTrackedFiles,
                                  xcodeRunning: () -> Bool = isXcodeRunning,
                                  home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        guard cleanableCategories.contains(item.category) else {
            return "\(item.category.rawValue) is plan-only in this build"
        }
        // Any folder can be named DerivedData; only the one at Xcode's own location is known to be a cache.
        if item.category == .xcodeCache,
           canonicalPath(item.path) != canonicalPath(home.appendingPathComponent("Library/Developer/Xcode/DerivedData").path) {
            return "Only Xcode's own DerivedData folder can be moved, so this one is plan-only"
        }
        guard RootProviders.isMoveable(URL(fileURLWithPath: item.path)) else {
            return "This path is a toolchain or config home, plan-only in this build"
        }
        // A scan started inside an installed extension still must not break it.
        if item.category == .buildFolder,
           ProjectPurgeScanner.editorFolders.contains(where: { canonicalPath(item.path).contains("/\($0)/extensions/") }) {
            return "This folder belongs to an installed editor extension, plan-only"
        }
        if item.category == .buildFolder, ProjectMarkers.isMissing(for: canonicalPath(item.path)) {
            return "No project file (package.json, Package.swift, requirements.txt, ...) beside this folder, plan-only"
        }
        if item.containsRepository {
            return "A git repository is inside this folder, plan-only"
        }
        guard let paths = git.protectedPaths, item.containsProtection != true,
              !Protection.blocks(item.path, paths: paths) else {
            return "Protected folder or incomplete safety check, plan-only"
        }
        if item.category == .buildFolder, let reason = ProjectMarkers.outputBlock(item.path) { return reason }
        // Check the folder and every parent, not just item.project: the folder can
        // be a repository itself, or the scan root can sit inside one.
        var directory = URL(fileURLWithPath: canonicalPath(item.path))
        while directory.path != "/" {
            if FileManager.default.fileExists(atPath: directory.path + "/.git"),
               !git.hasNoTrackedFiles(item.path, in: directory.path) {
                return "This path holds files tracked by git (or git could not check), plan-only"
            }
            directory.deleteLastPathComponent()
        }
        if item.category == .xcodeCache, xcodeRunning() {
            return xcodeRunningReason
        }
        return nil
    }

    /// Caches one `git ls-files` result per repository for a scan or clean run.
    /// A nil result means git could not check; callers treat that as tracked.
    private struct GitTrackedFiles {
        let protectedPaths = try? Protection.paths()
        private var repositories: [String: Set<String>?] = [:]

        mutating func hasNoTrackedFiles(_ path: String, in repository: String) -> Bool {
            let root = CleanupEngine.canonicalPath(repository)
            let tracked: Set<String>?
            if let cached = repositories[root] {
                tracked = cached
            } else {
                tracked = readTrackedFiles(in: root)
                repositories[root] = tracked
            }
            guard let tracked else { return false }

            let target = CleanupEngine.canonicalPath(path)
            let relative: String
            if target == root {
                relative = ""
            } else if target.hasPrefix(root + "/") {
                relative = String(target.dropFirst(root.count + 1))
            } else {
                return false
            }
            guard !relative.isEmpty else { return tracked.isEmpty }
            // Git may precompose macOS names; APFS is case-insensitive by default.
            // Comparing folded paths makes a match more likely (fail closed).
            let folded = Self.fold(relative)
            let prefix = folded + "/"
            return !tracked.contains { $0 == folded || $0.hasPrefix(prefix) }
        }

        private static func fold(_ path: String) -> String {
            path.precomposedStringWithCanonicalMapping.lowercased()
        }

        /// Paths are relative to the repository root and folded for
        /// case-insensitive comparison. An inherited `GIT_DIR` would override
        /// `-C`, so the mutation-prone variables are cleared.
        private func readTrackedFiles(in repository: String) -> Set<String>? {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-C", repository, "ls-files", "-z"]
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            var environment = ProcessInfo.processInfo.environment
            for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE",
                        "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES",
                        "GIT_NAMESPACE", "GIT_COMMON_DIR"] {
                environment.removeValue(forKey: key)
            }
            process.environment = environment
            do { try process.run() } catch { return nil }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return Set(data.split(separator: 0).map {
                Self.fold(String(decoding: $0, as: UTF8.self))
            })
        }
    }

    private static func revalidate(
        for entry: CleanupPlanItem, configuration: ScanConfiguration
    ) -> RevalidationStatus {
        let url = URL(fileURLWithPath: entry.item.path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return .failed("Path is no longer a directory.")
        }
        guard FindingIdentity.make(for: url) == entry.item.identity else {
            return .failed("Path identity changed since the plan.")
        }

        var seenHardLinks = Set<FileKey>()
        var measurementIssues: [ScanIssue] = []
        let measurement = MeasurementEngine.measure(
            url, maxEntries: configuration.maxEntries,
            seenHardLinks: &seenHardLinks, issues: &measurementIssues,
            isCancelled: configuration.isCancelled
        )
        if measurement.cancelled { return .cancelled }
        if measurement.limitHit { return .failed("Selection exceeds the measurement limit.") }
        if !measurementIssues.isEmpty { return .failed("Could not fully read the selected path.") }
        guard !measurement.containsRepository, !measurement.containsProtection,
              FindingIdentity.make(for: url) == entry.item.identity,
              measurement.fingerprint == entry.inventory.fingerprint,
              measurement.fileCount == entry.inventory.fileCount,
              measurement.allocatedBytes == entry.inventory.estimatedAllocatedBytes else {
            return .failed("Contents changed since the plan.")
        }
        return .ok
    }

    private static func isStillObsolete(_ path: String) -> Bool {
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        return ProjectPurgeScanner.obsoleteExtensions(in: folder)
            .contains { canonicalPath($0.path) == canonicalPath(path) }
    }

    private static func canonicalPath(_ raw: String) -> String {
        URL(fileURLWithPath: raw).standardizedFileURL.resolvingSymlinksInPath().path
    }

    private static func isDescendant(_ candidate: String, of ancestor: String) -> Bool {
        let ancestorParts = URL(fileURLWithPath: ancestor).pathComponents
        let candidateParts = URL(fileURLWithPath: candidate).pathComponents
        guard candidateParts.count > ancestorParts.count else { return false }
        return Array(candidateParts.prefix(ancestorParts.count)) == ancestorParts
    }
}
