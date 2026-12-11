import SwiftUI
import AppKit
import ProjectPurgeCore

@main
struct ProjectPurgeApp: App {
    let model = AppModel()

    init() {
        // Unbundled SwiftPM executables start without a Dock icon or focus; make it a normal app.
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async { NSApplication.shared.activate(ignoringOtherApps: true) }
    }

    private func tidyTitleBar(_ window: NSWindow) {
        guard window.title == "Project Purge" else { return }
        // Top bar across the whole window; without this the sidebar runs up under it.
        if window.styleMask.contains(.fullSizeContentView) { window.styleMask.remove(.fullSizeContentView) }
        // The name is already in the menu bar. The title itself stays for the Window menu.
        if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
        // The toolbar's sidebar divider no longer lines up with the sidebar, so drop it.
        if let toolbar = window.toolbar,
           let divider = toolbar.items.firstIndex(where: { $0 is NSTrackingSeparatorToolbarItem }) {
            toolbar.removeItem(at: divider)
        }
        // Without the divider, the space before the sidebar button pushes it to the middle.
        if let toolbar = window.toolbar,
           let toggle = toolbar.items.firstIndex(where: { $0.itemIdentifier.rawValue.hasSuffix(".toggleSidebar") }),
           toggle > 0, toolbar.items[toggle - 1].itemIdentifier == .flexibleSpace {
            toolbar.removeItem(at: toggle - 1)
        }
    }

    var body: some Scene {
        // One window: every window would share the same scan and selection.
        Window("Project Purge", id: "main") {
            MainView(model: model)
                .frame(minWidth: 980, minHeight: 680)
                .onAppear {
                    applyAppearance(UserDefaults.standard.string(forKey: "appearance") ?? "system")
                }
                // SwiftUI restores the title and divider after its own updates, so re-apply on each one.
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didUpdateNotification)) { note in
                    if let window = note.object as? NSWindow { tidyTitleBar(window) }
                }
        }
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Task { await UpdateCheck.showAlert() } }
            }
            CommandGroup(replacing: .newItem) {
                Button("Scan Again") { model.scan() }
                    .keyboardShortcut("r", modifiers: [.command])
                Button("Add Project Folder…") { model.addProjectFolders() }
                    .keyboardShortcut("o", modifiers: [.command])
            }
            SidebarCommands()
            CommandGroup(replacing: .help) {
                Button("Project Purge on GitHub") {
                    NSWorkspace.shared.open(URL(string: "https://github.com/Davin-X/project-purge")!)
                }
            }
        }

        Settings {
            SettingsView(model: model)
        }
    }
}

/// "system" follows macOS; "light" and "dark" force one theme for every window.
@MainActor
func applyAppearance(_ value: String) {
    NSApp.appearance = switch value {
    case "light": NSAppearance(named: .aqua)
    case "dark": NSAppearance(named: .darkAqua)
    default: nil
    }
}

/// One click per theme: Light, Dark, System.
private struct ThemeButton: View {
    @AppStorage("appearance") private var appearance = "system"

    var body: some View {
        let next = appearance == "light" ? "dark" : appearance == "dark" ? "system" : "light"
        Button {
            appearance = next
            applyAppearance(next)
        } label: {
            Label("Theme: \(appearance.capitalized). Switch to \(next.capitalized)",
                  systemImage: appearance == "light" ? "sun.max" : appearance == "dark" ? "moon" : "display")
        }
        .help("Theme: \(appearance.capitalized). Click for \(next.capitalized)")
    }
}

private struct SettingsButton: View {
    var body: some View {
        if #available(macOS 14, *) {
            SettingsLink { Label("Settings", systemImage: "gearshape") }
                .help("Settings (⌘,)")
        } else {
            Button {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            } label: { Label("Settings", systemImage: "gearshape") }
            .help("Settings (⌘,)")
        }
    }
}

private struct SettingsView: View {
    @ObservedObject var model: AppModel
    @AppStorage("appearance") private var appearance = "system"

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $appearance) {
                    Label("Light", systemImage: "sun.max").tag("light")
                    Label("Dark", systemImage: "moon").tag("dark")
                    Label("System", systemImage: "display").tag("system")
                }
                .pickerStyle(.segmented)
            }

            Section {
                if model.projectFolders.isEmpty {
                    Text("No folders yet.").foregroundStyle(.secondary)
                }
                ForEach(model.projectFolders, id: \.self) { folder in
                    HStack {
                        Image(systemName: "folder.fill").foregroundStyle(Color.purgeAccent)
                            .accessibilityHidden(true)
                        Text((folder as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(folder)
                        Spacer()
                        Button {
                            model.projectFolders.removeAll { $0 == folder }
                            model.rescanForFolderChange()
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help("Stop scanning this folder")
                        .accessibilityLabel("Remove \(folder)")
                    }
                }
                Button("Add Folder…") { model.addProjectFolders() }
            } header: {
                Text("Project folders")
                Text("Build folders like node_modules are only found inside these.")
            }

            Section("Permissions") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Full Disk Access")
                        Text("Optional. Needed to measure protected data such as OrbStack.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open System Settings") { openFullDiskAccessSettings() }
                }
            }

            Section("About") {
                Label("Nothing leaves this Mac", systemImage: "lock.shield")
                Link("Project Purge on GitHub",
                     destination: URL(string: "https://github.com/Davin-X/project-purge")!)
            }
        }
        .formStyle(.grouped)
        .tint(.purgeAccent)
        .frame(width: 500, height: 500)
        .onChange(of: appearance) { applyAppearance($0) }
    }
}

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

enum MoveFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case movable = "Can be moved"
    case reviewOnly = "Review only"

    var id: Self { self }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var items: [PurgeItem] = []
    @Published var issues: [ScanIssue] = []
    @Published var limitsHit: [String] = []
    @Published var wasCancelled = false
    @Published var search = "" { didSet { deselectHidden() } }
    /// Sidebar filter; nil shows all findings.
    @Published var category: PurgeCategory? { didSet { deselectHidden() } }
    /// Age filter; unknown ages are hidden by every option except "Any age".
    @Published var ageFilter: AgeFilter = .any { didSet { deselectHidden() } }
    @Published var moveFilter = MoveFilter.all { didSet { deselectHidden() } }
    @Published var customAge = 2 { didSet { deselectHidden() } }
    @Published var customAgeUnit = AgeUnit.months { didSet { deselectHidden() } }

    /// Minimum age to show, in days; nil shows every age.
    var ageDays: Int? {
        ageFilter == .custom ? min(max(customAge, 1), 999) * customAgeUnit.days : ageFilter.days
    }
    @Published var selectedIDs = Set<FindingIdentity>()
    /// Findings the CLI may move; the rest are plan-only and cannot be selected.
    @Published var moveableIDs = Set<FindingIdentity>()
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
    @Published var projectFolders: [String] = UserDefaults.standard.stringArray(forKey: "projectFolders") ?? [] {
        didSet { UserDefaults.standard.set(projectFolders, forKey: "projectFolders") }
    }

    init() { scan() }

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
        selectedIDs.formIntersection(visibleItems.map(\.id))
    }

    /// Findings after the sidebar category, the search text, and the age filter.
    var visibleItems: [PurgeItem] {
        items.filter { item in
            (category == nil || item.category == category) &&
            (moveFilter == .all || moveableIDs.contains(item.id) == (moveFilter == .movable)) &&
            (ageDays.map { item.isOlderThan(days: $0) } ?? true) && (search.isEmpty ||
            item.name.localizedCaseInsensitiveContains(search) ||
            item.path.localizedCaseInsensitiveContains(search))
        }
    }

    private static let cacheRoots = ScanConfiguration.defaultRoots().map(\.path)

    /// Visible findings grouped by owning project, biggest group first.
    var visibleGroups: [ItemGroup] {
        let grouped = Dictionary(grouping: visibleItems) { item -> String in
            if let root = item.project?.root { return root }
            // Only the known cache locations are shared; anything else belongs to the folder holding it.
            return Self.cacheRoots.contains { item.path == $0 || item.path.hasPrefix($0 + "/") }
                ? "" : (item.path as NSString).deletingLastPathComponent
        }
        return grouped.map { root, groupItems in
            let project = groupItems.first?.project
            return ItemGroup(
                id: root.isEmpty ? "global" : root,
                title: project?.name ?? (root.isEmpty ? "Global caches" : (root as NSString).lastPathComponent),
                icon: root.isEmpty ? "globe" : "folder",
                root: root.isEmpty ? nil : root,
                items: groupItems.sorted {
                    $0.estimatedAllocatedBytes != $1.estimatedAllocatedBytes
                        ? $0.estimatedAllocatedBytes > $1.estimatedAllocatedBytes
                        : $0.path < $1.path
                },
                totalBytes: groupItems.reduce(0) { $0 + $1.estimatedAllocatedBytes }
            )
        }.sorted {
            $0.totalBytes != $1.totalBytes
                ? $0.totalBytes > $1.totalBytes
                : $0.title < $1.title
        }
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

    @Published var isCleaning = false
    @Published var detailID: FindingIdentity?
    @Published var showingIssues = false
    /// Findings on the same disk as the home folder, the one the ring shows.
    @Published var homeDiskIDs: Set<FindingIdentity> = []
    @Published var confirmingTrash = false
    /// Shown in an alert after a move; nil hides it.
    @Published var cleanupReport: String?

    /// Same path as `project-purge --clean`: rescan, re-check every selection, then move.
    func moveSelectedToTrash() {
        let paths = selectedItems.map(\.path)
        let confirmed = selectedItems.map(\.identity)
        guard !paths.isEmpty, !isCleaning, !isScanning else { return }
        let configuration = configuration()
        isCleaning = true
        Task.detached { [weak self] in
            let plan = CleanupEngine.makePlan(selections: paths, configuration: configuration, confirmed: confirmed)
            let blocking = CleanupEngine.executionIssues(for: plan)
            let result = blocking.isEmpty
                ? CleanupEngine.execute(plan: plan, configuration: configuration)
                : CleanupEngine.blocked(plan: plan, issues: blocking)
            let report = AppModel.report(result, bytes: Dictionary(
                plan.items.map { ($0.item.path, $0.inventory.estimatedAllocatedBytes) },
                uniquingKeysWith: { first, _ in first }))
            await MainActor.run {
                guard let self else { return }
                self.isCleaning = false
                self.cleanupReport = report
                self.scan()
            }
        }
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
                let total = moved.reduce(0) { $0 + (bytes[$1.path] ?? 0) }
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
            return "git -C \(quoted) status --short --ignored"
        }
        switch item.evidence {
        case "Simulator devices": return "xcrun simctl list devices"
        case "Docker data", "OrbStack data", "Colima data": return "docker system df"
        case "Lima data": return "limactl list"
        case "Rust toolchains": return "rustup toolchain list"
        default: return nil
        }
    }

    func scan() {
        guard !isScanning, !isCleaning else { return }
        isScanning = true
        detailID = nil
        showingIssues = false
        scanFound = 0
        scanPath = ""
        let flag = CancellationFlag()
        scanCancel = flag
        let configuration = ScanConfiguration(
            roots: configuration().roots, rootsAreExplicit: false,
            progress: { [weak self] progress in
                Task { @MainActor in
                    self?.scanFound = progress.findings
                    self?.scanPath = progress.currentPath
                }
            },
            isCancelled: { flag.isCancelled })
        let folderPaths = projectFolders
        Task.detached { [weak self] in
            let summary = ProjectPurgeScanner.scan(configuration)
            let blocks = CleanupEngine.moveBlocks(summary.items)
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

private extension NSColor {
    static func hex(_ value: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    static func themed(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? hex(dark) : hex(light) }
    }
}

extension Color {
    init(hex: Int) { self.init(nsColor: .hex(hex)) }

    static let purgeAccent = Color(nsColor: .themed(light: 0x0B7A6B, dark: 0x3DDBC4))
    /// Text on an accent fill.
    static let purgeOnAccent = Color(nsColor: .themed(light: 0xFFFFFF, dark: 0x04201C))
    static let purgeBackground = Color(nsColor: .themed(light: 0xF4F7F6, dark: 0x111615))
    static let purgeSurface = Color(nsColor: .themed(light: 0xFFFFFF, dark: 0x1E2726))
}

private extension View {
    func card() -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return background(Color.purgeSurface)
            .clipShape(shape)
            .overlay(shape.stroke(Color.primary.opacity(0.09), lineWidth: 1))
    }
}

/// The system's prominent style draws white text, which is unreadable on the light teal of dark mode.
private struct AccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        AccentLabel(configuration: configuration)
    }

    private struct AccentLabel: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.purgeOnAccent)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(Color.purgeAccent, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.8 : 1)
        }
    }
}

private struct MainView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                HeaderView(model: model)
                FilterBarView(model: model)
                ItemListView(items: model.visibleItems, model: model)
                ActionBarView(model: model)
            }
            .background(Color.purgeBackground)
        }
        .tint(.purgeAccent)
        .navigationTitle("Project Purge")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Spacer()
                ThemeButton()
                SettingsButton()
            }
        }
        .sheet(isPresented: $model.confirmingTrash) { TrashConfirmationView(model: model) }
        .alert("Move to Trash", isPresented: Binding(
            get: { model.cleanupReport != nil },
            set: { if !$0 { model.cleanupReport = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(model.cleanupReport ?? "")
        }
    }
}

/// A sheet, not an alert: an alert cannot scroll, and every path must be readable before it moves.
private struct TrashConfirmationView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let items = model.selectedItems.sorted { $0.estimatedAllocatedBytes > $1.estimatedAllocatedBytes }
        VStack(alignment: .leading, spacing: 12) {
            Text(items.count == 1 ? "Move 1 item to the Trash?" : "Move \(items.count) items to the Trash?")
                .font(.headline)
            List(items) { item in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text((item.path as NSString).abbreviatingWithTildeInPath)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Text(item.size).monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.callout)
            }
            .frame(height: 220)
            Text("About \(model.estimatedSelectedSize) will move to the Trash. "
                 + "You can put these items back until you empty the Trash."
                 + (items.contains { $0.name == ".venv" || $0.name == "venv" }
                    ? " Packages installed by hand in a virtual environment may need reinstalling." : ""))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Move to Trash", role: .destructive) {
                    model.confirmingTrash = false
                    model.moveSelectedToTrash()
                }
                .disabled(items.isEmpty || model.isScanning || model.isCleaning)
                // Esc cancels. Move to Trash has no shortcut, so a stray key press never moves anything.
                Button("Cancel", role: .cancel) { model.confirmingTrash = false }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 560)
    }
}

private func openFullDiskAccessSettings() {
    NSWorkspace.shared.open(URL(string:
        "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
}

/// One chip in the header; the full messages, with their long paths, open on click.
private struct WarningsView: View {
    @ObservedObject var model: AppModel

    private var title: String {
        if model.wasCancelled { return "Scan cancelled, results are partial" }
        let count = model.issues.count + model.limitsHit.count
        return count == 1 ? "1 scan note" : "\(count) scan notes"
    }

    var body: some View {
        if !model.issues.isEmpty || !model.limitsHit.isEmpty || model.wasCancelled {
            Button { model.showingIssues = true } label: {
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.orange)
                }
                .font(.caption.weight(.medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.orange.opacity(0.15)))
            }
            .buttonStyle(.plain)
            .help("Show what the scan could not read")
            .popover(isPresented: $model.showingIssues) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if model.wasCancelled {
                            Text("Scan cancelled; results are partial.")
                        }
                        ForEach(model.limitsHit, id: \.self) { limit in
                            Label(AppModel.plainLimit(limit), systemImage: "info.circle")
                        }
                        ForEach(model.issues, id: \.self) { issue in
                            Label(AppModel.plainNote(issue), systemImage: "exclamationmark.triangle.fill")
                                .textSelection(.enabled)
                                .help(issue.path)
                        }
                        if model.issues.contains(where: { $0.message.hasPrefix("Could not read directory") }) {
                            Button("Open Full Disk Access") { openFullDiskAccessSettings() }
                        }
                    }
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                }
                .frame(width: 420, height: 180)
            }
        }
    }
}

private extension View {
    /// The selected row already shows where you are, so skip the box around the whole list.
    @ViewBuilder func noFocusRing() -> some View {
        // shortcut: macOS 13 keeps the box, drop the check when the minimum is macOS 14.
        if #available(macOS 14, *) { focusEffectDisabled() } else { self }
    }
}

private struct SidebarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 2) {
                row("All findings", category: nil, number: 1)
                // Show every category so the sidebar spells out what the app covers.
                ForEach(Array(PurgeCategory.allCases.enumerated()), id: \.element) { index, category in
                    row(category.rawValue, category: category, number: index + 2)
                }
            }
            .padding(10)
            // Custom rows lose the List's arrow keys; put them back.
            .focusable()
            .noFocusRing()
            .onMoveCommand { direction in
                let all: [PurgeCategory?] = [nil] + PurgeCategory.allCases.map { $0 }
                guard let index = all.firstIndex(of: model.category) else { return }
                if direction == .up && index > 0 { model.category = all[index - 1] }
                if direction == .down && index < all.count - 1 { model.category = all[index + 1] }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Label("Nothing leaves this Mac", systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        // macOS opens the sidebar at its maximum and ignores the ideal width, so the maximum is the default.
        .navigationSplitViewColumnWidth(min: 190, ideal: 200, max: 200)
    }

    private func row(_ title: String, category: PurgeCategory?, number: Int) -> some View {
        let isSelected = model.category == category
        let count = category.map { wanted in model.items.filter { $0.category == wanted }.count }
            ?? model.items.count
        return Button { model.category = category } label: {
            HStack(spacing: 9) {
                Image(systemName: category?.icon ?? "square.stack.fill")
                    .font(.system(size: 11, weight: .semibold))
                    // White is too faint on the orange, lime and yellow tiles.
                    .foregroundStyle(category == nil ? Color.purgeOnAccent : Color.black.opacity(0.78))
                    .frame(width: 22, height: 22)
                    .background(category?.color ?? Color.purgeAccent,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .opacity(count == 0 ? 0.4 : 1)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(count == 0 && !isSelected ? Color.secondary : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                if count > 0 {
                    Text("\(count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 34)
            .background(isSelected ? Color.purgeAccent.opacity(0.15) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(number > 9 ? nil
            : KeyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The disk, with the selected findings lit up as the part that would come free.
private struct ReclaimRing: View {
    let total: UInt64
    let free: UInt64
    let selected: UInt64

    var body: some View {
        let used = total - min(free, total)
        let freed = min(selected, used)  // findings are estimates; never exceed what is used
        let usedEnd = Double(used) / Double(max(total, 1))
        let freedStart = Double(used - freed) / Double(max(total, 1))
        ZStack {
            Circle().stroke(Color.primary.opacity(0.12), lineWidth: 11)
            Circle()
                .trim(from: 0, to: freedStart)
                .stroke(Color.primary.opacity(0.42), style: StrokeStyle(lineWidth: 11, lineCap: .butt))
                .rotationEffect(.degrees(-90))
            Circle()
                .trim(from: freedStart, to: usedEnd)
                .stroke(Color.purgeAccent, style: StrokeStyle(lineWidth: 11, lineCap: .butt))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(AppModel.size(free + freed))
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                // Space comes back only after the Trash is emptied.
                Text(freed > 0 ? "free after emptying Trash" : "free")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9)
        }
        .frame(width: 96, height: 96)
        .padding(5)
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: selected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(freed > 0
            ? "About \(AppModel.size(free + freed)) free after moving the selection and emptying the Trash"
            : "\(AppModel.size(free)) free on this disk")
    }
}

private struct HeaderView: View {
    @ObservedObject var model: AppModel

    private var subtitle: String {
        let visible = model.visibleItems
        let countPart: String
        if model.isFiltered {
            countPart = "\(visible.count) of \(model.items.count) items shown"
        } else if model.items.isEmpty {
            countPart = model.isScanning ? "Scanning…" : "No developer artifacts found"
        } else {
            countPart = model.items.count == 1 ? "1 item" : "\(model.items.count) items"
        }
        let folderPart = model.projectFolders.isEmpty
            ? "Default cache locations"
            : "\(model.projectFolders.count) project folder\(model.projectFolders.count == 1 ? "" : "s")"
        return "\(countPart) · \(folderPart)"
    }

    var body: some View {
        let visible = model.visibleItems
        let total = visible.reduce(0) { $0 + $1.estimatedAllocatedBytes }
        let movable = visible.filter { model.moveableIDs.contains($0.id) }.reduce(0) { $0 + $1.estimatedAllocatedBytes }
        VStack(alignment: .leading, spacing: 16) {
        HStack(alignment: .center, spacing: 18) {
            if let disk = model.disk {
                ReclaimRing(total: disk.total, free: disk.free, selected: model.estimatedHomeDiskSelectedBytes)
            }
            VStack(alignment: .leading, spacing: 4) {
                if total > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(AppModel.size(movable))
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Color.purgeAccent)
                        Text("reclaimable (est.)")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .help("Estimated size of the findings that can be moved to the Trash")
                } else {
                    Text(model.category?.rawValue ?? "Developer storage")
                        .font(.title2.bold())
                }
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                WarningsView(model: model)
            }
            Spacer()
            let addFolderButton = Button { model.addProjectFolders() } label: {
                Label("Add Project Folder…", systemImage: "folder.badge.plus")
            }
            .help("Add a project folder to scan (⌘O)")
            if model.projectFolders.isEmpty {
                addFolderButton
                    .buttonStyle(AccentButtonStyle())
            } else {
                addFolderButton
                    .buttonStyle(.bordered)
            }
            if model.isScanning {
                HStack(spacing: 8) {
                    Spinner(size: 14)
                    Text("Scanning… \(model.scanFound) found")
                        .font(.callout.weight(.medium))
                        .monospacedDigit()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(Color.purgeAccent.opacity(0.12)))
                .help(model.scanPath.isEmpty ? "Scan in progress" : model.scanPath)
                Button("Cancel") { model.cancelScan() }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(".", modifiers: .command)
                    .help("Stop scanning (⌘.)")
            } else {
                Button {
                    model.scan()
                } label: {
                    Label("Scan Again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(model.isCleaning)
                .help("Scan again (⌘R)")
            }
        }
            StorageBarView(model: model)
        }
        .padding(18)
        .card()
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 14)
    }
}

/// Where the space is: one segment per category.
private struct StorageBarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let parts = AppModel.byCategory(model.visibleItems)
        let total = parts.reduce(0) { $0 + $1.bytes }
        // One category needs no breakdown.
        if parts.count > 1 && total > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Text("All findings by category")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                GeometryReader { geometry in
                    HStack(spacing: 2) {
                        ForEach(parts, id: \.category) { part in
                            part.category.color
                                .frame(width: max(2, (geometry.size.width - CGFloat(parts.count - 1) * 2)
                                                  * CGFloat(part.bytes) / CGFloat(total)))
                        }
                    }
                }
                .saturation(0.8)  // keeps the chart quieter than the reclaimable figure
                .frame(height: 10)
                .clipShape(Capsule())
                .accessibilityHidden(true)  // the legend says the same in text
                HStack(spacing: 16) {
                    ForEach(parts, id: \.category) { part in
                        HStack(spacing: 5) {
                            Circle().fill(part.category.color).frame(width: 8, height: 8)
                            Text(part.category.rawValue).foregroundStyle(.secondary)
                            Text(AppModel.size(part.bytes)).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(.caption)
                .lineLimit(1)
            }
        }
    }
}

/// Search and age sit together, right above the list they filter.
private struct FilterBarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Search by name or path", text: $model.search)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Search artifacts")
                if !model.search.isEmpty {
                    Button { model.search = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.purgeSurface)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
            .frame(maxWidth: 230)
            let selectable = model.selectableIDs
            let allSelected = !selectable.isEmpty && selectable.isSubset(of: model.selectedIDs)
            Button(allSelected ? "Deselect All" : "Select All") {
                model.selectedIDs = allSelected ? [] : selectable
            }
            .disabled(selectable.isEmpty || model.isScanning || model.isCleaning)
            .help("Select every item shown that can be moved to the Trash")
            Spacer()
            if model.isFiltered {
                Button("Clear Filters") { model.clearFilters() }
                    .help("Show everything again")
            }
            Picker("Show", selection: $model.moveFilter) {
                ForEach(MoveFilter.allCases) { filter in
                    Text(filter.rawValue).tag(filter)
                }
            }
            .pickerStyle(.menu)
            .fixedSize()
            .help("Review only: items the app shows but never moves to the Trash")
            Picker("Age", selection: $model.ageFilter) {
                ForEach(AgeFilter.allCases) { filter in
                    Text(filter.rawValue).tag(filter)
                }
            }
            .pickerStyle(.menu)
            .fixedSize()
            .help("Show only findings older than the selected age")
            if model.ageFilter == .custom {
                TextField("Number", value: $model.customAge, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 52)
                    .accessibilityLabel("Older than this number")
                    .help("1 to 999, then press Return")
                Picker("Unit", selection: $model.customAgeUnit) {
                    ForEach(AgeUnit.allCases) { unit in
                        Text(unit.rawValue).tag(unit)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
    }
}

/// The system spinner is too pale to see here, especially in an inactive window.
private struct Spinner: View {
    let size: CGFloat

    var body: some View {
        TimelineView(.animation) { context in
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(Color.purgeAccent, style: StrokeStyle(lineWidth: max(2, size / 8), lineCap: .round))
                .rotationEffect(.degrees(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360))
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Scanning")
    }
}

private struct ItemListView: View {
    let items: [PurgeItem]
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                if items.isEmpty && model.isScanning {
                    VStack(spacing: 14) {
                        Spinner(size: 40)
                        Text("Scanning… \(model.scanFound) found")
                            .font(.headline)
                            .monospacedDigit()
                    }
                    .padding(.top, 90)
                } else if items.isEmpty {
                    EmptyStateView(filtered: !model.items.isEmpty, model: model)
                        .padding(.top, 90)
                } else {
                    ForEach(model.visibleGroups) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                let selectable = model.selectableIDs(in: group)
                                Toggle("", isOn: Binding(
                                    get: { !selectable.isEmpty && selectable.isSubset(of: model.selectedIDs) },
                                    set: { on in
                                        if on { model.selectedIDs.formUnion(selectable) }
                                        else { model.selectedIDs.subtract(selectable) }
                                    }
                                ))
                                .toggleStyle(.checkbox)
                                .labelsHidden()
                                .accessibilityLabel("Select all in \(group.title)")
                                .help("Select everything in \(group.title) that can be moved to the Trash")
                                .disabled(selectable.isEmpty || model.isScanning || model.isCleaning)
                                Image(systemName: group.icon)
                                    .foregroundStyle(.secondary)
                                Text(group.title)
                                    .font(.headline)
                                if let root = group.root {
                                    Text((root as NSString).abbreviatingWithTildeInPath)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .help(root)
                                }
                                Spacer()
                                Text(AppModel.size(group.totalBytes))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .padding(.horizontal, 12)
                            VStack(spacing: 0) {
                                ForEach(group.items) { item in
                                    ItemRow(model: model, item: item, largestBytes: items.map(\.estimatedAllocatedBytes).max() ?? 0)
                                    if item.id != group.items.last?.id {
                                        Divider().padding(.leading, 80)
                                    }
                                }
                            }
                            .card()
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
    }
}

private struct ItemRow: View {
    @ObservedObject var model: AppModel
    let item: PurgeItem
    let largestBytes: UInt64

    private var isSelected: Bool { model.selectedIDs.contains(item.id) }

    var body: some View {
        let block = model.moveBlocks[item.id]?.replacingOccurrences(of: "plan-only", with: "review only")
        // Tells apart rows with the same folder name for VoiceOver.
        let place = ((item.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(
                get: { model.selectedIDs.contains(item.id) },
                set: { isSelected in
                    if isSelected { model.selectedIDs.insert(item.id) }
                    else { model.selectedIDs.remove(item.id) }
                }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .accessibilityLabel("Select \(item.name) in \(place)")
            .disabled(!model.moveableIDs.contains(item.id))
            .help(block ?? "Select to move to the Trash")

            Image(systemName: item.category.icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(item.category.color)
                .frame(width: 30, height: 30)
                .background(item.category.color.opacity(0.18),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.body.weight(.semibold))
                    // Outside a project the name alone says little (".npm", "Devices").
                    if item.category != .buildFolder && !item.evidence.isEmpty {
                        Text(item.evidence)
                            .font(.caption)
                            .foregroundStyle(.primary.opacity(0.7))
                            .lineLimit(1)
                    }
                    if let block {
                        Label("Review only", systemImage: "lock")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.primary.opacity(0.75))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .overlay(Capsule().stroke(Color.secondary.opacity(0.65), lineWidth: 1))
                            .help(block)
                            .accessibilityLabel("Review only. \(block)")
                    }
                }
                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(.primary.opacity(0.7))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .help(item.evidence.isEmpty ? item.path : "\(item.path)\n\(item.evidence)")

            Spacer()

            if let age = item.ageDescription {
                Text(age)
                    .font(.caption)
                    .foregroundStyle(.primary.opacity(0.7))
                    .lineLimit(1)
            }

            // The bar compares this item with the largest one shown.
            VStack(alignment: .trailing, spacing: 4) {
                Text(item.size)
                    .font(.system(size: 14, weight: .semibold))
                    .monospacedDigit()
                Capsule()
                    .fill(item.category.color)
                    .frame(width: max(3, 60 * CGFloat(item.estimatedAllocatedBytes) / CGFloat(max(largestBytes, 1))),
                           height: 3)
                    .accessibilityHidden(true)
            }
            .frame(width: 80, alignment: .trailing)

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Show \(item.name) in \(place) in Finder")
            .help("Show in Finder")

            Button { model.detailID = item.id } label: {
                Image(systemName: "info.circle")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Details for \(item.name) in \(place)")
            .help("Show item details")
            .popover(isPresented: Binding(
                get: { model.detailID == item.id },
                set: { if !$0 && model.detailID == item.id { model.detailID = nil } }
            )) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(item.name).font(.headline)
                    Text(item.path).textSelection(.enabled)
                    if !item.evidence.isEmpty { Text(item.evidence) }
                    if let block {
                        Text(block).foregroundStyle(.secondary)
                        if let command = AppModel.reviewCommand(item) {
                            Text("To see what is in it, run this in Terminal:")
                            Text(command)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                            Button("Copy Command") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(command, forType: .string)
                            }
                        }
                    }
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                    }
                }
                .padding(16)
                .frame(width: 320, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 52)
        .background(isSelected ? Color.purgeAccent.opacity(0.12) : Color.clear)
        .overlay(alignment: .leading) {
            if isSelected { Color.purgeAccent.frame(width: 3) }
        }
    }
}

private struct EmptyStateView: View {
    let filtered: Bool
    @ObservedObject var model: AppModel

    var body: some View {
        let incomplete = !filtered && (model.wasCancelled || !model.issues.isEmpty || !model.limitsHit.isEmpty)
        VStack(spacing: 12) {
            Image(systemName: filtered ? "line.3.horizontal.decrease.circle"
                  : incomplete ? "exclamationmark.triangle" : "checkmark.circle")
                .font(.system(size: 44))
                .foregroundStyle(filtered ? Color.secondary : incomplete ? Color.orange : Color.purgeAccent)
                .accessibilityHidden(true)
            Text(filtered ? "No matches" : incomplete ? "Scan incomplete" : "No findings")
                .font(.title3.bold())
            Text(filtered ? "Nothing matches the current filters."
                 : model.wasCancelled ? "The scan was cancelled before it finished."
                 : !model.limitsHit.isEmpty ? "The scan stopped at its file limit, so findings may be missing."
                 : incomplete ? "Some folders were skipped, so findings may be missing."
                 : "Project Purge did not find developer artifacts.")
                .foregroundStyle(.secondary)
            if filtered {
                Button("Clear Filters") { model.clearFilters() }
            }
            if incomplete {
                Button("Scan Again") { model.scan() }
            }
            // Build folders live in projects, which are only scanned once the user adds them.
            if model.projectFolders.isEmpty && (model.category == nil || model.category == .buildFolder) {
                Button("Add Project Folder…") { model.addProjectFolders() }
            }
        }
    }
}

private struct ActionBarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let count = model.selectedIDs.count
        HStack {
            if count == 0 {
                Label("Select items to reclaim space", systemImage: "checkmark.square")
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.estimatedSelectedSize)
                        .font(.title2.weight(.bold))
                        .monospacedDigit()
                    Text(count == 1 ? "1 item selected, estimated" : "\(count) items selected, estimated")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if model.isCleaning {
                ProgressView().controlSize(.small)
                Text("Moving to Trash…").font(.caption).foregroundStyle(.secondary)
            }
            if count > 0 {
                Button("Move \(model.estimatedSelectedSize) to Trash…") { model.confirmingTrash = true }
                    .buttonStyle(AccentButtonStyle())
                    .disabled(model.isCleaning || model.isScanning)
            }
        }
        .frame(minHeight: 40)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color.purgeSurface)
        .overlay(alignment: .top) { Color.primary.opacity(0.09).frame(height: 1) }
    }
}

extension PurgeCategory {
    var icon: String {
        switch self {
        case .buildFolder: "hammer"
        case .packageCache: "shippingbox"
        case .xcodeCache: "wrench.and.screwdriver"
        case .xcodeArchive: "archivebox"
        case .simulatorData: "iphone"
        case .deviceSupport: "ipad"
        case .containerData: "cylinder.split.1x2"
        case .appCache: "app.badge"
        case .oldExtension: "puzzlepiece.extension"
        case .agentWorktree: "arrow.triangle.branch"
        }
    }

    /// Data colours. None is teal or system blue, so they never read as something to click.
    var color: Color {
        switch self {
        case .buildFolder: Color(hex: 0xF2A23A)
        case .packageCache: Color(hex: 0x9B7BF0)
        case .xcodeCache: Color(hex: 0x6C8CF5)
        case .xcodeArchive: Color(hex: 0xA3C94A)
        case .simulatorData: Color(hex: 0xF07A8C)
        case .deviceSupport: Color(hex: 0x8E9BB0)
        case .containerData: Color(hex: 0xB8916A)
        case .appCache: Color(hex: 0xD987D0)
        case .oldExtension: Color(hex: 0xC9B23F)
        case .agentWorktree: Color(hex: 0xE5735C)
        }
    }
}
