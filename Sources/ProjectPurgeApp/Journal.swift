import Foundation
import ProjectPurgeCore

struct TrashRecord: Codable, Identifiable, Sendable {
    var id = UUID()
    let original: String
    let trash: FindingIdentity?
    let parent: FindingIdentity
    let bytes: UInt64
    let failure: String?
    var restored = false

    init(_ result: CleanupResultItem, bytes: UInt64) {
        original = result.path
        parent = FindingIdentity.make(for: URL(fileURLWithPath: original).deletingLastPathComponent())
        trash = result.trashedPath.map { FindingIdentity.make(for: URL(fileURLWithPath: $0)) }
        self.bytes = bytes
        failure = result.outcome == .failed ? result.message : nil
    }

    var available: Bool {
        guard !restored, failure == nil, let trash, trash.inode != nil else { return false }
        return FindingIdentity.make(for: URL(fileURLWithPath: trash.canonicalPath)) == trash
    }

    func restore(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        let destination = URL(fileURLWithPath: original)
        guard !restored, failure == nil, let trash, trash.inode != nil, parent.inode != nil,
              destination.deletingLastPathComponent().path == parent.canonicalPath,
              FindingIdentity.make(for: destination.deletingLastPathComponent()) == parent,
              destination.standardizedFileURL.path == original else { throw CocoaError(.fileWriteInvalidFileName) }
        let source = URL(fileURLWithPath: trash.canonicalPath)
        let folder = source.deletingLastPathComponent()
        let homeTrash = home.appendingPathComponent(".Trash")
        guard folder.path == homeTrash.path ||
                (folder.lastPathComponent == String(getuid()) && folder.deletingLastPathComponent().lastPathComponent == ".Trashes"),
              FindingIdentity.make(for: source) == trash else { throw CocoaError(.fileReadNoSuchFile) }
        // Trash is on the same volume. Refuse collisions atomically, including dangling links.
        guard renamex_np(source.path, original, UInt32(RENAME_EXCL)) == 0 else {
            let code = POSIXErrorCode(rawValue: errno) ?? .EIO
            guard code == .EEXIST else { throw POSIXError(code) }
            throw CocoaError(.fileWriteFileExists, userInfo: [
                NSLocalizedDescriptionKey: "Couldn’t restore because something is already at \((original as NSString).abbreviatingWithTildeInPath).",
                NSLocalizedRecoverySuggestionErrorKey: "Move or rename it, then choose Restore again. Your item is still in the Trash."
            ])
        }
    }
}

struct CleanupEvent: Codable, Identifiable, Sendable {
    var id = UUID()
    var date = Date()
    var records: [TrashRecord]
    let issues: [String]

    init(result: CleanupResult, plan: CleanupPlan) {
        let sizes = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.item.path, $0.inventory.estimatedAllocatedBytes) })
        records = result.results.map { TrashRecord($0, bytes: sizes[$0.path] ?? 0) }
        issues = result.issues.map { $0.path + " " + $0.message }
    }
}

struct Snapshot: Codable {
    let date: Date
    let roots: [String]
    let sizes: [String: UInt64]
    let partial: Bool
    /// Folders that could not be read. Scans missing the same ones are still comparable.
    var missed: [String]? = nil
    var total: UInt64 { sizes.values.reduce(0, +) }
}

struct Journal: Codable {
    var events: [CleanupEvent] = []
    var scans: [Snapshot] = []

    static let file = LocalStore.directory.appendingPathComponent("history.plist")

    static func load(at url: URL = file) throws -> Journal {
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { return Journal() }
        return try PropertyListDecoder().decode(Self.self, from: data)
    }

    static func update(at url: URL = file, _ edit: (inout Journal) throws -> Void) throws -> Journal {
        try LocalStore.locked(url) {
            var latest = try load(at: url)
            try edit(&latest)
            try PropertyListEncoder().encode(latest).write(to: url, options: .atomic)
            return latest
        }
    }

    /// Writes an empty history without reading the old one, so a damaged file can be cleared.
    static func clear(at url: URL = file) throws -> Journal {
        try LocalStore.locked(url) {
            try PropertyListEncoder().encode(Journal()).write(to: url, options: .atomic)
            return Journal()
        }
    }

    mutating func append(_ event: CleanupEvent) {
        events = [event] + events.prefix(19)
    }

    mutating func record(_ items: [PurgeItem], roots: [String], issues: [ScanIssue]) {
        let groups = Dictionary(grouping: items) { item in
            item.project?.root ?? (item.category == .buildFolder ? (item.path as NSString).deletingLastPathComponent : item.path)
        }
        let sizes = groups.mapValues { $0.reduce(UInt64(0)) { $0 + $1.estimatedAllocatedBytes } }
        let snapshot = Snapshot(date: Date(), roots: roots.sorted(), sizes: sizes, partial: !issues.isEmpty,
                                // nil, not [], so complete scans from 0.3.0 still compare
                                missed: issues.isEmpty ? nil : Set(issues.map(\.path)).sorted())
        // Keep the previous scan plus a daily sample for the last month.
        var days = Set<Date>()
        scans = [snapshot] + scans.prefix(1) + scans.dropFirst().filter {
            $0.date.timeIntervalSinceNow > -31 * 86400 && days.insert(Calendar.current.startOfDay(for: $0.date)).inserted
        }
    }

    /// The latest scan and the earlier ones of the same folders, newest first.
    var comparable: [Snapshot] {
        guard let current = scans.first, !current.partial || current.missed != nil else { return [] }
        return scans.filter { $0.partial == current.partial && $0.missed == current.missed && $0.roots == current.roots }
    }

    func baseline(days: Int) -> Snapshot? {
        let scans = comparable
        return scans.dropFirst().first { scans[0].date.timeIntervalSince($0.date) >= Double(days) * 86400 }
    }
}
