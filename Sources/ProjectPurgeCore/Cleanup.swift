import Foundation

/// Size and file count captured when a plan is made.
public struct PlanInventory: Sendable, Codable, Hashable {
    public let fileCount: Int
    public let estimatedAllocatedBytes: UInt64

    public init(fileCount: Int, estimatedAllocatedBytes: UInt64) {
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
    public let cancelled: Bool

    public init(schemaVersion: Int, results: [CleanupResultItem], cancelled: Bool) {
        self.schemaVersion = schemaVersion
        self.results = results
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
        .buildFolder, .packageCache
    ]

    public static func makePlan(selections: [String],
                                configuration: ScanConfiguration) -> CleanupPlan {
        let summary = ProjectPurgeScanner.scan(configuration)
        var issues: [ScanIssue] = []
        var wasCancelled = summary.scan.cancelled
        if summary.scan.cancelled {
            issues.append(ScanIssue(path: "", message: "Scan was cancelled; plan is incomplete."))
        }
        for limit in summary.scan.limitsHit {
            issues.append(ScanIssue(path: "", message: "\(limit) Plan may be incomplete."))
        }

        let byPath = Dictionary(
            summary.items.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first }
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
                    estimatedAllocatedBytes: measurement.allocatedBytes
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
    public static func executionIssues(for plan: CleanupPlan) -> [ScanIssue] {
        var issues = plan.issues
        for entry in plan.items where !cleanableCategories.contains(entry.item.category) {
            issues.append(ScanIssue(
                path: entry.item.path,
                message: "\(entry.item.category.rawValue) is plan-only in this build; nothing was moved."
            ))
        }
        return issues
    }

    public static func execute(plan: CleanupPlan,
                               configuration: ScanConfiguration,
                               mover: TrashMoving = FileManagerTrashMover()) -> CleanupResult {
        guard plan.issues.isEmpty else {
            let blocked = plan.items.map {
                CleanupResultItem(
                    path: $0.item.path, category: $0.item.category,
                    outcome: .failed,
                    message: "Plan has unresolved issues; nothing was moved.",
                    trashedPath: nil
                )
            }
            return CleanupResult(
                schemaVersion: plan.schemaVersion, results: blocked, cancelled: false
            )
        }

        var results: [CleanupResultItem] = []
        var cancelled = false

        for entry in plan.items {
            if configuration.isCancelled?() ?? false { cancelled = true; break }

            if !cleanableCategories.contains(entry.item.category) {
                results.append(CleanupResultItem(
                    path: entry.item.path, category: entry.item.category,
                    outcome: .failed,
                    message: "\(entry.item.category.rawValue) is plan-only in this build.",
                    trashedPath: nil
                ))
                continue
            }

            if let reason = revalidationFailure(for: entry, configuration: configuration) {
                results.append(CleanupResultItem(
                    path: entry.item.path, category: entry.item.category,
                    outcome: .failed, message: reason, trashedPath: nil
                ))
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

    private static func revalidationFailure(
        for entry: CleanupPlanItem, configuration: ScanConfiguration
    ) -> String? {
        let url = URL(fileURLWithPath: entry.item.path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return "Path is no longer a directory."
        }
        guard FindingIdentity.make(for: url) == entry.item.identity else {
            return "Path identity changed since the plan."
        }

        var seenHardLinks = Set<FileKey>()
        var measurementIssues: [ScanIssue] = []
        let measurement = MeasurementEngine.measure(
            url, maxEntries: configuration.maxEntries,
            seenHardLinks: &seenHardLinks, issues: &measurementIssues,
            isCancelled: configuration.isCancelled
        )
        if measurement.cancelled { return "Revalidation was cancelled." }
        if measurement.limitHit { return "Selection exceeds the measurement limit." }
        if !measurementIssues.isEmpty { return "Could not fully read the selected path." }
        guard measurement.fileCount == entry.inventory.fileCount,
              measurement.allocatedBytes == entry.inventory.estimatedAllocatedBytes else {
            return "Contents changed since the plan."
        }
        return nil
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
