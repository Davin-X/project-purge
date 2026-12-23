import SwiftUI
import ProjectPurgeCore

enum AgeFilter: String, CaseIterable, Identifiable {
    case any = "Any age"
    case month1 = "Older than 1 month"
    case month3 = "Older than 3 months"
    case month6 = "Older than 6 months"
    case custom = "Custom…"

    var id: Self { self }

    var days: Int? {
        switch self {
        case .any, .custom: nil
        case .month1: 30
        case .month3: 90
        case .month6: 180
        }
    }
}

enum AgeUnit: String, CaseIterable, Identifiable {
    case days, months, years

    var id: Self { self }

    var days: Int {
        switch self {
        case .days: 1
        case .months: 30
        case .years: 365
        }
    }
}

enum SortKey { case name, modified, size }

enum MoveFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case recommended = "Recommended"
    case selected = "Selected items"
    case movable = "Can be moved"
    case reviewOnly = "Review only"

    var id: Self { self }
}

@MainActor
final class AppModel: ObservableObject {
    let updates = UpdateMonitor()
    @Published var items: [PurgeItem] = [] {
        didSet {
            counts = Dictionary(grouping: items, by: \.category).mapValues { ($0.count, $0.reduce(UInt64(0)) { $0 + $1.estimatedAllocatedBytes }) }
            cachedGroups = nil
        }
    }
    var counts: [PurgeCategory: (Int, UInt64)] = [:]
    private var cachedGroups: [ItemGroup]?
    /// The screen shown instead of the findings; nil shows the findings.
    @Published var tool: Tool? = .overview
    /// Separate from `search`, which would deselect findings that are out of sight.
    @Published var toolSearch = ""
    @Published var showingResults = false
    @Published var protectedPaths = (try? Protection.paths()) ?? []
    @Published var recommended = Set<FindingIdentity>() { didSet { cachedGroups = nil } }
    @Published var active = Set<FindingIdentity>()
    @Published var visited = 0
    @Published var scanStart = Date()
    @Published var journal = (try? Journal.load()) ?? Journal()
    @Published var historyProblem: String?
    @Published var activityUnknown = false
    @Published var shelf: VersionShelfScanResult?
    @Published var loadingShelf = false
    @Published var sessions: AgentSessionsResult?
    @Published var loadingSessions = false
    @Published var sessionFilter = SessionFilter.all
    @Published var sessionSort = SortKey.size
    @Published var sessionAscending = false
    @Published var reusedCaches = false
    @Published var reminderDue = false
    @Published var issues: [ScanIssue] = []
    @Published var limitsHit: [String] = []
    @Published var wasCancelled = false
    /// Something was skipped, so size totals may be low.
    var totalsMayBeLow: Bool { wasCancelled || !limitsHit.isEmpty || !issues.isEmpty }
    @Published var search = "" {
        didSet {
            if tool == .overview && !search.isEmpty { tool = nil }  // results are in the findings list
            deselectHidden()
        }
    }
    /// Sidebar filter; nil shows all findings.
    @Published var category: PurgeCategory? { didSet { tool = nil; deselectHidden() } }
    /// Age filter; unknown ages are hidden by every option except "Any age".
    @Published var ageFilter: AgeFilter = .any { didSet { deselectHidden() } }
    @Published var moveFilter = MoveFilter.all { didSet { deselectHidden() } }
    @Published var customAge = 2 { didSet { deselectHidden() } }
    @Published var customAgeUnit = AgeUnit.months { didSet { deselectHidden() } }

    /// Minimum age to show, in days; nil shows every age.
    var ageDays: Int? {
        ageFilter == .custom ? min(max(customAge, 1), 999) * customAgeUnit.days : ageFilter.days
    }
    @Published var selectedIDs = Set<FindingIdentity>() {
        didSet { if moveFilter == .selected { cachedGroups = nil } }
    }
    /// Findings the CLI may move; the rest are plan-only and cannot be selected.
    @Published var moveableIDs = Set<FindingIdentity>() { didSet { cachedGroups = nil } }
    /// Why each of the others cannot be moved.
    @Published var moveBlocks: [FindingIdentity: String] = [:]
    @Published var disk: (total: UInt64, free: UInt64)?
    @Published var isScanning = false
    /// Live count and folder while scanning.
    @Published var scanFound = 0
    @Published var scanPath = ""
    /// One per scan, so cancelling never affects a later scan or a move.
    private var scanCancel = CancellationFlag()
    /// Folders scanned for build folders on top of the default cache roots.
    @Published var projectFolders: [String] {
        didSet { UserDefaults.standard.set(projectFolders, forKey: "projectFolders") }
    }

    init(autoScan: Bool = true, folders: [String]? = nil) {
        projectFolders = folders ?? UserDefaults.standard.stringArray(forKey: "projectFolders") ?? []
        if autoScan { scan(); loadSessions() }
    }

    /// Scan and move must use the same roots, or a selection outside them is refused.
    func configuration() -> ScanConfiguration {
        ScanConfiguration(roots: ScanConfiguration.defaultRoots() + projectFolders.map { URL(fileURLWithPath: $0, isDirectory: true) },
                          rootsAreExplicit: false)
    }

    func addProjectFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose folders that contain your projects. Project Purge looks for build folders in them."
        guard panel.runModal() == .OK else { return }
        let new = panel.urls.map(\.path).filter { !projectFolders.contains($0) }
        guard !new.isEmpty else { return }
        projectFolders += new
        rescanForFolderChange()
    }

    /// Visible findings that can be moved: what "Select All" selects.
    var selectableIDs: Set<FindingIdentity> {
        Set(visibleItems.map(\.id)).intersection(moveableIDs)
    }

    /// What a folder or repo header's checkbox covers: its shown, movable items.
    func selectableIDs(in group: ItemGroup) -> Set<FindingIdentity> {
        Set(group.items.map(\.id)).intersection(moveableIDs)
    }

    var isFiltered: Bool {
        category != nil || !search.isEmpty || ageFilter != .any || moveFilter != .all
    }

    func clearFilters() {
        search = ""
        category = nil
        ageFilter = .any
        moveFilter = .all
    }

    func cancelScan() { rescanQueued = false; scanCancel.cancel() }
    private var rescanQueued = false

    /// Folders changed: a running scan covers the old set, so stop it and scan again when it ends.
    func rescanForFolderChange() {
        guard isScanning else { return scan() }
        rescanQueued = true
        scanCancel.cancel()
    }

    var selectedItems: [PurgeItem] {
        items.filter { selectedIDs.contains($0.id) }
    }

    /// Selected bytes that would free space on the home disk. Other disks have their own Trash.
    var estimatedHomeDiskSelectedBytes: UInt64 {
        selectedItems.filter { homeDiskIDs.contains($0.id) }.reduce(0) { $0 + $1.estimatedAllocatedBytes }
    }

    var estimatedSelectedBytes: UInt64 {
        selectedItems.reduce(0) { $0 + $1.estimatedAllocatedBytes }
    }

    var estimatedSelectedSize: String { Self.size(estimatedSelectedBytes) }

    /// Nothing the user cannot see may stay selected, or it could be trashed unnoticed.
    private func deselectHidden() {
        cachedGroups = nil
        let shown = Set(visibleItems.map(\.id))
        selectedIDs.formIntersection(shown)
    }

    /// Findings after the sidebar category, the search text, and the age filter.
    var visibleItems: [PurgeItem] {
        items.filter { item in
            (category == nil || item.category == category) &&
            matchesFilter(item) &&
            (ageDays.map { item.isOlderThan(days: $0) } ?? true) && (search.isEmpty ||
            item.name.localizedCaseInsensitiveContains(search) ||
            item.path.localizedCaseInsensitiveContains(search))
        }
    }

    private func matchesFilter(_ item: PurgeItem) -> Bool {
        switch moveFilter {
        case .all: true
        case .selected: selectedIDs.contains(item.id)
        case .recommended: recommended.contains(item.id)
        case .movable: moveableIDs.contains(item.id)
        case .reviewOnly: !moveableIDs.contains(item.id)
        }
    }

    private static let cacheRoots = ScanConfiguration.defaultRoots().map(\.path)

    /// Row order inside each group; groups stay biggest first.
    @Published var sortKey = SortKey.size { didSet { cachedGroups = nil } }
    @Published var sortAscending = false { didSet { cachedGroups = nil } }
    /// Group ids the user folded away; their items stay selected.
    @Published var collapsedGroups = Set<String>()
    /// Overview rows showing their largest items.
    @Published var expandedCategories = Set<String>()
    /// The clicked row the keyboard acts on, and the window it is in.
    @Published var cursor: FindingIdentity?
    weak var listWindow: NSWindow?

    /// Rows on screen, in order; keys must never act on a filtered or folded-away item.
    var rowIDs: [FindingIdentity] {
        visibleGroups.filter { !collapsedGroups.contains($0.id) }.flatMap(\.items).map(\.id)
    }

    /// ↑/↓ move the cursor row, Space toggles it, ⌘A selects all. False passes the key on.
    func handleListKey(_ event: NSEvent) -> Bool {
        // Not while typing in search, nor in a sheet, popover or other window, where the list is out of sight.
        guard let id = cursor, let window = event.window, window === listWindow, window.attachedSheet == nil,
              !confirmingTrash, !(window.firstResponder is NSText) else { return false }
        let rows = rowIDs
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock])
        switch (event.keyCode, mods) {
        case (125, []), (126, []):  // down, up
            guard !rows.isEmpty else { return false }
            let index = rows.firstIndex(of: id)
            cursor = rows[event.keyCode == 126 ? max((index ?? 1) - 1, 0) : min((index ?? -1) + 1, rows.count - 1)]
        case (49, []):  // space
            guard !isScanning, !isCleaning, rows.contains(id), moveableIDs.contains(id) else { return true }
            if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
        case (_, .command) where event.charactersIgnoringModifiers == "a":
            guard !isScanning && !isCleaning else { return false }
            selectedIDs = selectableIDs
        default:
            return false
        }
        return true
    }

    /// Picks a column, or flips the direction when it is already picked.
    func sort(by key: SortKey) {
        if sortKey == key { sortAscending.toggle() } else { sortKey = key; sortAscending = key == .name }
    }

    /// Unknown dates go last either way; ties fall back to the path so rows never jump.
    private func inSortOrder(_ a: PurgeItem, _ b: PurgeItem) -> Bool {
        let order: ComparisonResult
        switch sortKey {
        case .name: order = a.name.localizedStandardCompare(b.name)
        case .size: order = a.estimatedAllocatedBytes == b.estimatedAllocatedBytes ? .orderedSame
            : a.estimatedAllocatedBytes < b.estimatedAllocatedBytes ? .orderedAscending : .orderedDescending
        case .modified:
            switch (a.lastModified, b.lastModified) {
            case let (x?, y?): order = x.compare(y)
            case (nil, nil): order = .orderedSame
            case (nil, _): return false
            case (_, nil): return true
            }
        }
        return order == .orderedSame ? a.path < b.path : (order == .orderedAscending) == sortAscending
    }

    /// Visible findings grouped by owning project, biggest group first.
    var visibleGroups: [ItemGroup] {
        if let cachedGroups { return cachedGroups }
        let grouped = Dictionary(grouping: visibleItems) { item -> String in
            if let root = item.project?.root { return root }
            // Only the known cache locations are shared; anything else belongs to the folder holding it.
            return Self.cacheRoots.contains { item.path == $0 || item.path.hasPrefix($0 + "/") }
                ? "" : (item.path as NSString).deletingLastPathComponent
        }
        let result: [ItemGroup] = grouped.map { root, groupItems -> ItemGroup in
            let project = groupItems.first?.project
            return ItemGroup(
                id: root.isEmpty ? "global" : root,
                title: project?.name ?? (root.isEmpty ? "Global caches" : (root as NSString).lastPathComponent),
                icon: root.isEmpty ? "globe" : "folder",
                root: root.isEmpty ? nil : root,
                items: groupItems.sorted(by: inSortOrder),
                totalBytes: groupItems.reduce(0) { $0 + $1.estimatedAllocatedBytes }
            )
        }.sorted {
            $0.totalBytes != $1.totalBytes
                ? $0.totalBytes > $1.totalBytes
                : $0.title < $1.title
        }
        cachedGroups = result
        return result
    }

    /// The disk holding the home folder. "Important usage" matches the free space Finder shows.
    nonisolated static func diskSpace() -> (total: UInt64, free: UInt64)? {
        let values = try? FileManager.default.homeDirectoryForCurrentUser.resourceValues(
            forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        guard let total = values?.volumeTotalCapacity,
              let free = values?.volumeAvailableCapacityForImportantUsage,
              total > 0, free >= 0, free <= total else { return nil }
        return (UInt64(total), UInt64(free))
    }

    nonisolated static func isOnHomeDisk(_ path: String) -> Bool {
        func volume(_ url: URL) -> NSObject? {
            (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        }
        guard let home = volume(FileManager.default.homeDirectoryForCurrentUser),
              let other = volume(URL(fileURLWithPath: path)) else { return false }
        return home.isEqual(other)
    }

    /// Bytes per category, largest first.
    static func byCategory(_ items: [PurgeItem]) -> [(category: PurgeCategory, bytes: UInt64)] {
        Dictionary(grouping: items, by: \.category)
            .map { (category: $0.key, bytes: $0.value.reduce(0) { $0 + $1.estimatedAllocatedBytes }) }
            .sorted { $0.bytes > $1.bytes }
    }

    nonisolated static func size(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false  // "0 KB", not "Zero KB"
        return formatter.string(fromByteCount: Int64(bytes))
    }

    @Published var isCleaning = false { didSet { QuitGuard.cleaningChanged(isCleaning) } }
    @Published var detailID: FindingIdentity?
    @Published var showingIssues = false
    /// Findings on the same disk as the home folder, the one the ring shows.
    @Published var homeDiskIDs: Set<FindingIdentity> = []
    @Published var confirmingTrash = false
    /// Presented in the scrollable results sheet.
    @Published var cleanupReport: String?
    /// Size moved by the last cleanup, for the share card. Zero offers no card.
    @Published var sharedBytes: UInt64 = 0
    @Published var cardCopied = false

    /// Same path as `project-purge --clean`: rescan, re-check every selection, then move.
    func moveSelectedToTrash() {
        let shown = selectedItems
        let paths = shown.map(\.path)
        let confirmed = shown.map(\.identity)
        let acknowledged = active
        let acknowledgedUnknown = activityUnknown
        guard !paths.isEmpty, !isCleaning, !isScanning else { return }
        let configuration = configuration()
        isCleaning = true
        Task.detached { [weak self] in
            let plan = CleanupEngine.makePlan(selections: paths, configuration: configuration, confirmed: confirmed)
            var blocking = CleanupEngine.executionIssues(for: plan)
            let previous = Dictionary(uniqueKeysWithValues: shown.map { ($0.id, $0) })
            for entry in plan.items {
                guard let item = previous[entry.item.id],
                      item.fileCount == entry.item.fileCount,
                      item.estimatedAllocatedBytes == entry.item.estimatedAllocatedBytes else {
                    blocking.append(ScanIssue(path: entry.item.path, message: "Size or file count changed. Review the new scan."))
                    continue
                }
            }
            if blocking.isEmpty && shown.contains(where: { $0.category == .buildFolder }) {
                let current = Activity.assess(plan.items.map(\.item), blocked: [:], cancelled: CancellationFlag())
                blocking += current.changes(in: shown, acknowledged: acknowledged, unknown: acknowledgedUnknown)
            }
            let result = blocking.isEmpty
                ? CleanupEngine.execute(plan: plan, configuration: configuration)
                : CleanupEngine.blocked(plan: plan, issues: blocking)
            let event = CleanupEvent(result: result, plan: plan)
            let bytes = Dictionary(plan.items.map { ($0.item.path, $0.inventory.estimatedAllocatedBytes) },
                                   uniquingKeysWith: { first, _ in first })
            let report = AppModel.report(result, bytes: bytes)
            let moved = AppModel.movedBytes(result, bytes: bytes)
            await MainActor.run {
                guard let self else { return }
                self.cleanupReport = report
                self.sharedBytes = moved
                self.cardCopied = false
                do {
                    self.journal = try Journal.update { $0.append(event) }
                    self.historyProblem = nil
                } catch {
                    self.journal.append(event)
                    self.historyProblem = "Could not save cleanup history. Use Finder to put items back."
                }
                self.showingResults = true
                if self.historyProblem != nil { QuitGuard.cancelQuit() }  // keep the warning on screen
                self.isCleaning = false  // after the history is saved, so a waiting quit loses nothing
                self.scan()
            }
        }
    }

    /// Planned size of the items that really moved.
    nonisolated static func movedBytes(_ result: CleanupResult, bytes: [String: UInt64]) -> UInt64 {
        guard result.issues.isEmpty else { return 0 }
        return result.results.filter { $0.outcome == .moved }.reduce(0) { $0 + (bytes[$1.path] ?? 0) }
    }

    /// `bytes` is the planned size of each selected path.
    nonisolated static func report(_ result: CleanupResult, bytes: [String: UInt64]) -> String {
        func line(_ path: String, _ message: String) -> String {
            let text = message.replacingOccurrences(of: "plan-only", with: "review only")
            return path.isEmpty ? text : "\((path as NSString).abbreviatingWithTildeInPath): \(text)"
        }
        var lines: [String] = []
        if !result.issues.isEmpty {
            lines.append("Nothing was moved:")
            lines += result.issues.map { line($0.path, $0.message) }
        } else {
            let moved = result.results.filter { $0.outcome == .moved }
            if moved.isEmpty {
                lines.append("Nothing was moved.")
            } else {
                let total = movedBytes(result, bytes: bytes)
                lines.append("Moved \(moved.count == 1 ? "1 item" : "\(moved.count) items") (about \(size(total))) to the Trash. "
                             + "Empty the Trash to get the space back.")
            }
            lines += result.results.filter { $0.outcome == .failed }.map { line($0.path, $0.message) }
            if result.cancelled { lines.append("Stopped before all items were moved.") }
        }
        return lines.joined(separator: "\n")
    }

    /// Core scan messages are written for the command line; say them plainly here.
    nonisolated static func plainNote(_ issue: ScanIssue) -> String {
        let name = RootProviders.match(for: URL(fileURLWithPath: issue.path))?.evidence
            ?? (issue.path as NSString).abbreviatingWithTildeInPath
        let message = issue.message
        if message.hasPrefix("Could not read directory") {
            return "Couldn’t open \(name), so its size may be missing. Full Disk Access may fix this."
        }
        if message.hasPrefix("Could not read file metadata") || message.hasPrefix("Could not enumerate") {
            return "Couldn’t read \(name), so its size may be missing."
        }
        if message.hasPrefix("Root is a symlink") {
            return "\(name) is a link to another folder, so it was skipped. Add the real folder in Settings."
        }
        if message.hasPrefix("Root is inside another") {
            return "\(name) is inside another scanned folder, so it is counted once."
        }
        if message.hasSuffix("does not exist.") {
            return "\(name) no longer exists. You can remove it in Settings."
        }
        if message.hasPrefix("No scan roots") {
            return "Nothing to scan yet. Add a project folder in Settings."
        }
        return "\(name): \(message)"
    }

    nonisolated static func plainLimit(_ limit: String) -> String {
        if limit.hasPrefix("Maximum entries") {
            return "There were too many files to count them all, so some sizes may be low."
        }
        if limit.hasPrefix("Skipped folders nested deeper") {
            return "Very deeply nested folders were skipped."
        }
        return limit
    }

    /// A command that shows what is in a review-only finding. Read-only on purpose:
    /// even `git worktree remove` deletes ignored files such as `.env` for good.
    nonisolated static func reviewCommand(_ item: PurgeItem) -> String? {
        if item.category == .agentWorktree {
            // Folder names are untrusted input to a shell.
            guard !item.path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
            let quoted = "'" + item.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
            return "git -C \(quoted) -c core.fsmonitor=false status --short --ignored"
        }
        switch item.evidence {
        case "Simulator devices": return "xcrun simctl list devices"
        case "Docker data", "OrbStack data", "Colima data": return "docker system df"
        case "Lima data": return "limactl list"
        case "Rust toolchains": return "rustup toolchain list"
        default: return nil
        }
    }

    func scan(projectsOnly: Bool = false) {
        guard !isScanning, !isCleaning else { return }
        isScanning = true
        detailID = nil
        showingIssues = false
        scanFound = 0
        visited = 0
        scanStart = Date()
        scanPath = ""
        let flag = CancellationFlag()
        scanCancel = flag
        let configuration = ScanConfiguration(
            roots: configuration().roots, rootsAreExplicit: false,
            progress: { [weak self] progress in
                Task { @MainActor in
                    guard self?.scanCancel === flag, self?.isScanning == true else { return }
                    self?.visited = progress.directoriesVisited
                    self?.scanFound = progress.findings
                    self?.scanPath = progress.currentPath
                }
            },
            isCancelled: { flag.isCancelled })
        let folderPaths = projectFolders
        let previous = projectsOnly ? items.filter { item in
            !issues.contains { issue in issue.path == item.path || issue.path.hasPrefix(item.path + "/") }
        } : []
        Task.detached { [weak self] in
            let summary = projectsOnly
                ? ProjectPurgeScanner.refreshProjects(configuration, previous: previous)
                : ProjectPurgeScanner.scan(configuration)
            let blocks = CleanupEngine.moveBlocks(summary.items, isCancelled: { flag.isCancelled })
            let activity = Activity.assess(summary.items, blocked: blocks, cancelled: flag)
            let moveable = Set(summary.items.map(\.id)).subtracting(blocks.keys)
            let missing = folderPaths
                .filter { !FileManager.default.fileExists(atPath: $0) }
                .map { ScanIssue(path: $0, message: "Project folder does not exist.") }
            let issues = summary.issues + missing
            let homeDisk = Set(summary.items.filter { Self.isOnHomeDisk($0.path) }.map(\.id))
            await MainActor.run {
                // Partial results from a scan stopped for a folder change would drop live selections.
                if self?.rescanQueued == true {
                    self?.rescanQueued = false
                    self?.isScanning = false
                    self?.scan()
                    return
                }
                if flag.isCancelled && !summary.scan.cancelled {
                    self?.isScanning = false
                    self?.wasCancelled = true
                    return
                }
                self?.active = activity.active
                self?.activityUnknown = activity.unknown
                self?.recommended = summary.scan.limitsHit.isEmpty && !summary.scan.cancelled
                    ? activity.recommended : []
                self?.reusedCaches = projectsOnly
                if !projectsOnly && !summary.scan.cancelled && summary.scan.limitsHit.isEmpty {
                    do {
                        self?.journal = try Journal.update { $0.record(summary.items, roots: folderPaths, issues: issues) }
                    } catch {
                        self?.historyProblem = "Could not save storage trends."
                    }
                    self?.reminderDue = false
                }
                self?.homeDiskIDs = homeDisk
                self?.moveableIDs = moveable
                self?.moveBlocks = blocks
                self?.disk = Self.diskSpace()
                self?.items = summary.items
                self?.issues = issues
                self?.limitsHit = summary.scan.limitsHit
                self?.wasCancelled = summary.scan.cancelled
                // Keep only selections that survived the rescan, can still move, and are still shown.
                self?.selectedIDs.formIntersection(moveable)
                self?.deselectHidden()
                self?.isScanning = false
            }
        }
    }
}

struct ItemGroup: Identifiable {
    let id: String
    let title: String
    let icon: String
    let root: String?
    let items: [PurgeItem]
    let totalBytes: UInt64
}
