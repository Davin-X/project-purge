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
                        Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                        Text((folder as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(folder)
                        Spacer()
                        Button {
                            model.projectFolders.removeAll { $0 == folder }
                            model.scan()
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
                    Button("Open System Settings") {
                        NSWorkspace.shared.open(URL(string:
                            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                    }
                }
            }

            Section("About") {
                Label("Nothing leaves this Mac", systemImage: "lock.shield")
                Link("Project Purge on GitHub",
                     destination: URL(string: "https://github.com/Davin-X/project-purge")!)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 500)
        .onChange(of: appearance) { applyAppearance($0) }
    }
}

enum AgeFilter: String, CaseIterable, Identifiable {
    case any = "Any age"
    case month1 = "Older than 1 month"
    case month3 = "Older than 3 months"
    case month6 = "Older than 6 months"

    var id: Self { self }

    var days: Int? {
        switch self {
        case .any: nil
        case .month1: 30
        case .month3: 90
        case .month6: 180
        }
    }

    func matches(_ item: PurgeItem) -> Bool {
        guard let days else { return true }
        return item.isOlderThan(days: days)
    }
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
    @Published var selectedIDs = Set<FindingIdentity>()
    /// Findings the CLI may move; the rest are plan-only and cannot be selected.
    @Published var moveableIDs = Set<FindingIdentity>()
    /// Why each of the others cannot be moved.
    @Published var moveBlocks: [FindingIdentity: String] = [:]
    @Published var disk: (total: UInt64, free: UInt64)?
    @Published var isScanning = false
    @Published var lastAction = ""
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
        scan()
    }

    var selectedItems: [PurgeItem] {
        items.filter { selectedIDs.contains($0.id) }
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
            (category == nil || item.category == category) && ageFilter.matches(item) && (search.isEmpty ||
            item.name.localizedCaseInsensitiveContains(search) ||
            item.path.localizedCaseInsensitiveContains(search))
        }
    }

    /// Visible findings grouped by owning project, biggest group first.
    var visibleGroups: [ItemGroup] {
        let grouped = Dictionary(grouping: visibleItems) { $0.project?.root ?? "" }
        return grouped.map { root, groupItems in
            let project = groupItems.first?.project
            return ItemGroup(
                id: root.isEmpty ? "global" : root,
                title: project?.name ?? "Global caches",
                icon: project == nil ? "globe" : "folder",
                root: project?.root,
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

    /// Bytes per category, largest first.
    static func byCategory(_ items: [PurgeItem]) -> [(category: PurgeCategory, bytes: UInt64)] {
        Dictionary(grouping: items, by: \.category)
            .map { (category: $0.key, bytes: $0.value.reduce(0) { $0 + $1.estimatedAllocatedBytes }) }
            .sorted { $0.bytes > $1.bytes }
    }

    static func size(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false  // "0 KB", not "Zero KB"
        return formatter.string(fromByteCount: Int64(bytes))
    }

    @Published var isCleaning = false
    @Published var confirmingTrash = false
    /// Shown in an alert after a move; nil hides it.
    @Published var cleanupReport: String?

    /// Same path as `project-purge --clean`: rescan, re-check every selection, then move.
    func moveSelectedToTrash() {
        let paths = selectedItems.map(\.path)
        guard !paths.isEmpty, !isCleaning, !isScanning else { return }
        let configuration = configuration()
        isCleaning = true
        Task.detached { [weak self] in
            let plan = CleanupEngine.makePlan(selections: paths, configuration: configuration)
            let blocking = CleanupEngine.executionIssues(for: plan)
            let result = blocking.isEmpty
                ? CleanupEngine.execute(plan: plan, configuration: configuration)
                : CleanupEngine.blocked(plan: plan, issues: blocking)
            let report = AppModel.report(result)
            await MainActor.run {
                guard let self else { return }
                self.isCleaning = false
                self.cleanupReport = report
                self.scan()
            }
        }
    }

    nonisolated static func report(_ result: CleanupResult) -> String {
        var lines: [String] = []
        if !result.issues.isEmpty {
            lines.append("Nothing was moved:")
            lines += result.issues.map { $0.path.isEmpty ? $0.message : "\($0.path): \($0.message)" }
        } else {
            lines.append("\(result.moved) moved to the Trash.")
            lines += result.results.filter { $0.outcome == .failed }.map { "\($0.path): \($0.message)" }
            if result.cancelled { lines.append("Stopped before all items were moved.") }
        }
        return lines.joined(separator: "\n")
    }

    func scan() {
        guard !isScanning, !isCleaning else { return }
        isScanning = true
        let configuration = configuration()
        let folderPaths = projectFolders
        Task.detached { [weak self] in
            let summary = ProjectPurgeScanner.scan(configuration)
            let blocks = CleanupEngine.moveBlocks(summary.items)
            let moveable = Set(summary.items.map(\.id)).subtracting(blocks.keys)
            let missing = folderPaths
                .filter { !FileManager.default.fileExists(atPath: $0) }
                .map { ScanIssue(path: $0, message: "Project folder does not exist.") }
            let issues = summary.issues + missing
            await MainActor.run {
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
                let issueNote = issues.isEmpty ? "" : " — \(issues.count) scan issue(s)"
                self?.lastAction = summary.items.isEmpty
                    ? "No developer artifacts found\(issueNote)"
                    : "\(summary.items.count) items found\(issueNote)"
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

private struct MainView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                HeaderView(model: model)
                StorageBarView(model: model)
                WarningsView(model: model)
                FilterBarView(model: model)
                ItemListView(items: model.visibleItems, model: model)
                ActionBarView(model: model)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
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
                 + "Tools rebuild these folders when needed, which can take time and network. "
                 + "You can put items back from the Trash until you empty it.")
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

private struct WarningsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if !model.issues.isEmpty || !model.limitsHit.isEmpty || model.wasCancelled {
            VStack(alignment: .leading, spacing: 3) {
                if model.wasCancelled {
                    Label("Scan cancelled; results are partial.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
                ForEach(model.limitsHit, id: \.self) { limit in
                    Label(limit, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.issues, id: \.self) { issue in
                    Label("\(issue.path): \(issue.message)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
        }
    }
}

private struct SidebarView: View {
    @ObservedObject var model: AppModel

    /// List selection needs a non-nil tag for "All findings"; map it to category == nil.
    private var selection: Binding<String?> {
        Binding(
            get: { model.category?.rawValue ?? "all" },
            set: { model.category = $0.flatMap(PurgeCategory.init(rawValue:)) }
        )
    }

    var body: some View {
        List(selection: selection) {
            row("All findings", count: model.items.count, icon: "square.stack",
                color: .accentColor, isSelected: model.category == nil)
                .tag("all")
            // Show every category so the sidebar spells out what the app covers.
            ForEach(PurgeCategory.allCases, id: \.self) { category in
                row(category.rawValue,
                    count: model.items.filter { $0.category == category }.count,
                    icon: category.icon,
                    color: category.color,
                    isSelected: model.category == category)
                    .tag(category.rawValue)
            }
        }
        .listStyle(.sidebar)
        // Breathing room under the top bar.
        .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 10) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 20) {
                if let disk = model.disk {
                    DiskRingView(total: disk.total, free: disk.free,
                                 parts: AppModel.byCategory(model.items))
                }
                Label("Nothing leaves this Mac", systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .navigationSplitViewColumnWidth(min: 190, ideal: 240, max: 600)
    }

    private func row(_ title: String, count: Int, icon: String,
                     color: Color, isSelected: Bool) -> some View {
        Label {
            Text(title).foregroundStyle(count == 0 ? .secondary : .primary)
        } icon: {
            Image(systemName: icon)
                .symbolVariant(isSelected ? .fill : .none)
                // A tinted glyph is hard to read on the selection highlight.
                .foregroundStyle(isSelected ? .primary : count == 0 ? .secondary : color)
                // Symbols differ in width; a fixed column keeps the names aligned.
                .frame(width: 22)
        }
        .font(.system(size: 14))
        .padding(.vertical, 4)
        .badge(count)
    }
}

/// How full the disk is, and which categories take the space.
private struct DiskRingView: View {
    let total: UInt64
    let free: UInt64
    let parts: [(category: PurgeCategory, bytes: UInt64)]

    private struct Slice: Identifiable {
        let id: String
        let bytes: UInt64
        let color: Color
    }

    private var slices: [Slice] {
        var left = total - free
        var result = parts.map { part -> Slice in
            let bytes = min(part.bytes, left)  // findings are estimates; never exceed what is used
            left -= bytes
            return Slice(id: part.category.rawValue, bytes: bytes, color: part.category.color)
        }
        result.append(Slice(id: "Other files", bytes: left, color: .secondary.opacity(0.6)))
        result.append(Slice(id: "Free", bytes: free, color: .secondary.opacity(0.18)))
        return result
    }

    var body: some View {
        let slices = self.slices
        VStack(spacing: 12) {
            ZStack {
                ForEach(Array(slices.enumerated()), id: \.element.id) { index, slice in
                    let start = Double(slices[..<index].reduce(0) { $0 + $1.bytes }) / Double(total)
                    Circle()
                        .trim(from: start, to: start + Double(slice.bytes) / Double(total))
                        .stroke(slice.color, lineWidth: 14)
                        .rotationEffect(.degrees(-90))  // start at the top
                }
                VStack(spacing: 0) {
                    Text(AppModel.size(free))
                        .font(.system(.title3, design: .rounded).weight(.bold))
                    Text("free").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(width: 116, height: 116)
            .accessibilityHidden(true)  // the legend says the same in text
            VStack(spacing: 5) {
                ForEach(slices) { slice in
                    HStack(spacing: 6) {
                        Circle().fill(slice.color).frame(width: 8, height: 8)
                        Text(slice.id).foregroundStyle(.secondary)
                        Spacer()
                        Text(AppModel.size(slice.bytes)).monospacedDigit()
                    }
                    .lineLimit(1)
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.caption)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct HeaderView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let visible = model.visibleItems
        let total = visible.reduce(0) { $0 + $1.estimatedAllocatedBytes }
        let movable = visible.filter { model.moveableIDs.contains($0.id) }.reduce(0) { $0 + $1.estimatedAllocatedBytes }
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 1) {
                if total > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(AppModel.size(movable))
                            .font(.system(.title, design: .rounded).weight(.bold))
                        Text("of \(AppModel.size(total)) can be moved (estimated)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(model.category?.rawValue ?? "Developer storage")
                        .font(.title2.bold())
                }
                Text(model.category == nil && model.search.isEmpty && model.ageFilter == .any
                     ? model.lastAction
                     : "\(visible.count) of \(model.items.count) items shown")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button { model.addProjectFolders() } label: {
                Label("Add Folder…", systemImage: "folder.badge.plus")
            }
            .help("Add a project folder to scan (⌘O)")
            if model.isScanning {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Scanning…").font(.callout.weight(.medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                .overlay(
                    Capsule().stroke(Color.accentColor.opacity(0.35), lineWidth: 1)
                )
                .help("Scan in progress")
            } else {
                Button {
                    model.scan()
                } label: {
                    Label("Scan Again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isCleaning)
                .help("Scan again (⌘R)")
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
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
                GeometryReader { geometry in
                    HStack(spacing: 2) {
                        ForEach(parts, id: \.category) { part in
                            part.category.color
                                .frame(width: max(2, (geometry.size.width - CGFloat(parts.count - 1) * 2)
                                                  * CGFloat(part.bytes) / CGFloat(total)))
                        }
                    }
                }
                .frame(height: 6)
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
            .padding(.horizontal, 24)
            .padding(.bottom, 10)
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
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
            .frame(maxWidth: 230)
            Spacer()
            Picker("Age", selection: $model.ageFilter) {
                ForEach(AgeFilter.allCases) { filter in
                    Text(filter.rawValue).tag(filter)
                }
            }
            .pickerStyle(.menu)
            .fixedSize()
            .help("Show only findings older than the selected age")
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }
}

private struct ItemListView: View {
    let items: [PurgeItem]
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                if items.isEmpty && model.isScanning {
                    ProgressView("Scanning…")
                        .padding(.top, 90)
                } else if items.isEmpty {
                    EmptyStateView(filtered: !model.items.isEmpty, model: model)
                        .padding(.top, 90)
                } else {
                    ForEach(model.visibleGroups) { group in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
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
                            .padding(.horizontal, 4)
                            ForEach(group.items) { item in
                                ItemRow(model: model, item: item)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
    }
}

private struct ItemRow: View {
    @ObservedObject var model: AppModel
    let item: PurgeItem

    private var isSelected: Bool { model.selectedIDs.contains(item.id) }

    var body: some View {
        let block = model.moveBlocks[item.id]?.replacingOccurrences(of: "plan-only", with: "review only")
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
            .accessibilityLabel("Select \(item.name)")
            .disabled(!model.moveableIDs.contains(item.id))
            .help(block ?? "Select to move to the Trash")

            Image(systemName: item.category.icon)
                .foregroundStyle(item.category.color)
                .frame(width: 22)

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
                        Text("Review only")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.18)))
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

            Text(item.size)
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .frame(width: 80, alignment: .trailing)

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.borderless)
            .help("Show in Finder")
            .accessibilityLabel("Show in Finder")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(isSelected ? Color.accentColor.opacity(0.18) : Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
    }
}

private struct EmptyStateView: View {
    let filtered: Bool
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: filtered ? "line.3.horizontal.decrease.circle" : "checkmark.circle")
                .font(.system(size: 44))
                .foregroundStyle(filtered ? Color.secondary : Color.green)
                .accessibilityHidden(true)
            Text(filtered ? "No matches" : "No findings")
                .font(.title3.bold())
            Text(filtered ? "Nothing matches the current filters."
                          : "Project Purge did not find developer artifacts.")
                .foregroundStyle(.secondary)
            if filtered {
                Button("Clear Filters") {
                    model.search = ""
                    model.category = nil
                    model.ageFilter = .any
                }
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
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.selectedIDs.count == 1 ? "1 item selected, estimated" : "\(model.selectedIDs.count) items selected, estimated")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(model.estimatedSelectedSize)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
            }
            Spacer()
            if model.isCleaning {
                ProgressView().controlSize(.small)
                Text("Moving to Trash…").font(.caption).foregroundStyle(.secondary)
            }
            Button("Move to Trash…", role: .destructive) { model.confirmingTrash = true }
                .disabled(model.selectedIDs.isEmpty || model.isCleaning || model.isScanning)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
        .overlay(
            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.6))
                .frame(height: 1),
            alignment: .top
        )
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
        }
    }

    var color: Color {
        switch self {
        case .buildFolder: .green
        case .packageCache: .purple
        case .xcodeCache: .blue
        case .xcodeArchive: .orange
        case .simulatorData: .pink
        case .deviceSupport: .indigo
        case .containerData: .brown
        }
    }
}
