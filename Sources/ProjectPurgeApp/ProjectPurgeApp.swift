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

    var body: some Scene {
        // One window: every window would share the same scan and selection.
        Window("Project Purge", id: "main") {
            MainView(model: model)
                .frame(minWidth: 980, minHeight: 680)
                .onAppear { applyAppearance(UserDefaults.standard.string(forKey: "appearance") ?? "system") }
        }
        .windowStyle(.titleBar)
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

private struct SettingsView: View {
    @ObservedObject var model: AppModel
    @AppStorage("appearance") private var appearance = "system"

    var body: some View {
        Form {
            Picker("Appearance:", selection: $appearance) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .pickerStyle(.radioGroup)

            LabeledContent("Project folders:") {
                VStack(alignment: .leading, spacing: 6) {
                    if model.projectFolders.isEmpty {
                        Text("None. Add one to find build folders.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.projectFolders, id: \.self) { folder in
                        HStack {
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
                }
            }
        }
        .padding(20)
        .frame(width: 460)
        .onChange(of: appearance) { applyAppearance($0) }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var items: [PurgeItem] = []
    @Published var issues: [ScanIssue] = []
    @Published var limitsHit: [String] = []
    @Published var wasCancelled = false
    @Published var search = ""
    /// Sidebar filter; nil shows all findings.
    @Published var category: PurgeCategory?
    @Published var selectedIDs = Set<FindingIdentity>()
    /// Findings the CLI may move; the rest are plan-only and cannot be selected.
    @Published var moveableIDs = Set<FindingIdentity>()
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

    /// Findings after the sidebar category and the search text.
    var visibleItems: [PurgeItem] {
        items.filter { item in
            (category == nil || item.category == category) && (search.isEmpty ||
            item.name.localizedCaseInsensitiveContains(search) ||
            item.path.localizedCaseInsensitiveContains(search))
        }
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
                self.selectedIDs.removeAll()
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
        guard !isScanning else { return }
        isScanning = true
        let configuration = configuration()
        Task.detached { [weak self] in
            let summary = ProjectPurgeScanner.scan(configuration)
            let moveable = Set(summary.items.filter(CleanupEngine.isMoveable).map(\.id))
            await MainActor.run {
                self?.moveableIDs = moveable
                self?.items = summary.items
                self?.issues = summary.issues
                self?.limitsHit = summary.scan.limitsHit
                self?.wasCancelled = summary.scan.cancelled
                // Keep only selections whose finding identity survived the rescan.
                self?.selectedIDs.formIntersection(moveable)
                self?.isScanning = false
                let issueNote = summary.issues.isEmpty ? "" : " — \(summary.issues.count) scan issue(s)"
                self?.lastAction = summary.items.isEmpty
                    ? "No developer artifacts found\(issueNote)"
                    : "\(summary.items.count) items found\(issueNote)"
            }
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
                StatusStripView(model: model)
                WarningsView(model: model)
                ItemListView(items: model.visibleItems, model: model)
                ActionBarView(model: model)
            }
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: "Search artifacts")
        .navigationTitle("Project Purge")
        .alert(trashTitle, isPresented: $model.confirmingTrash) {
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
            Button("Move to Trash", role: .destructive) { model.moveSelectedToTrash() }
        } message: {
            Text(trashMessage)
        }
        .alert("Move to Trash", isPresented: Binding(
            get: { model.cleanupReport != nil },
            set: { if !$0 { model.cleanupReport = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(model.cleanupReport ?? "")
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var trashTitle: String {
        let n = model.selectedIDs.count
        return n == 1 ? "Move 1 item to the Trash?" : "Move \(n) items to the Trash?"
    }

    private var trashMessage: String {
        let names = model.selectedItems.prefix(5).map { "• \($0.name)  \($0.detail)" }
        let more = model.selectedItems.count > 5 ? ["• and \(model.selectedItems.count - 5) more"] : []
        return (names + more + ["",
            "About \(model.estimatedSelectedSize) will move to the Trash. "
            + "Tools rebuild these folders when needed, which can take time and network. "
            + "You can put items back from the Trash until you empty it."
        ]).joined(separator: "\n")
    }
}

private struct WarningsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if !model.issues.isEmpty || !model.limitsHit.isEmpty || model.wasCancelled {
            VStack(alignment: .leading, spacing: 4) {
                if model.wasCancelled {
                    Text("Scan cancelled; results are partial.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.limitsHit, id: \.self) { limit in
                    Text(limit)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.issues, id: \.self) { issue in
                    Text("\(issue.path): \(issue.message)")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.bottom, 10)
        }
    }
}

private struct SidebarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CATEGORIES")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.top, 18)

            SidebarItem(title: "All findings", count: model.items.count,
                        icon: "square.stack", color: .primary,
                        isSelected: model.category == nil) { model.category = nil }

            ForEach(PurgeCategory.allCases, id: \.self) { category in
                let count = model.items.filter { $0.category == category }.count
                SidebarItem(title: category.rawValue,
                            count: count,
                            icon: category.icon,
                            color: category.color,
                            isSelected: model.category == category) { model.category = category }
            }

            Spacer()

            HStack(spacing: 8) {
                Circle().fill(model.isScanning ? .orange : .green).frame(width: 7, height: 7)
                Text(model.isScanning ? "Scanning…" : "Local scan, nothing leaves this Mac")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 16)
        }
        .frame(minWidth: 220)
    }


}

private struct SidebarItem: View {
    let title: String
    let count: Int
    let icon: String
    let color: Color
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack {
                Image(systemName: icon)
                    .foregroundStyle(color)
                    .frame(width: 22)
                Text(title)
                Spacer()
                Text(count == 0 ? "—" : "\(count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(isSelected ? Color.accentColor.opacity(0.2) : .clear,
                        in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .font(.system(size: 13))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct HeaderView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.category?.rawValue ?? "Developer storage")
                    .font(.system(size: 24, weight: .bold))
                Text(model.category == nil && model.search.isEmpty
                     ? model.lastAction
                     : "\(model.visibleItems.count) of \(model.items.count) items shown")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                model.scan()
            } label: {
                if model.isScanning {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Scan Again", systemImage: "arrow.clockwise")
                }
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }
}

private struct StatusStripView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack {
            let visible = model.visibleItems
            SummaryPill(title: "Found", value: visible.count.description)
            SummaryPill(title: "Total (est.)",
                        value: AppModel.size(visible.reduce(0) { $0 + $1.estimatedAllocatedBytes }))
            SummaryPill(title: "Selected (est.)", value: model.estimatedSelectedSize)
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 14)
    }
}

private struct SummaryPill: View {
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            Text(title).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold)
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct ItemListView: View {
    let items: [PurgeItem]
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                if items.isEmpty && !model.isScanning {
                    EmptyStateView(filtered: !model.items.isEmpty, model: model)
                        .padding(.top, 90)
                } else {
                    ForEach(items) { item in
                        ItemRow(model: model, item: item)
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

    var body: some View {
        HStack(spacing: 14) {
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
            .help(model.moveableIDs.contains(item.id) ? "Select to move to the Trash" : "Plan-only: Project Purge will not move this")

            ZStack {
                RoundedRectangle(cornerRadius: 9)
                    .fill(item.category.color.opacity(0.12))
                Image(systemName: item.category.icon)
                    .foregroundStyle(item.category.color)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(size: 14, weight: .semibold))
                    if !model.moveableIDs.contains(item.id) {
                        Text("Plan-only")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .overlay(Capsule().stroke(Color.secondary.opacity(0.5)))
                    }
                }
                Text(item.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.path)
                if !item.evidence.isEmpty {
                    Text(item.evidence)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let project = item.project {
                    Text("project: \(project.name)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            Text(item.size)
                .font(.system(size: 13, weight: .semibold, design: .rounded))

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.borderless)
            .help("Show in Finder")
            .accessibilityLabel("Show in Finder")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.055), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }


}

private struct EmptyStateView: View {
    let filtered: Bool
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(.green.opacity(0.12)).frame(width: 72, height: 72)
                Image(systemName: "checkmark")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(.green)
            }
            Text(filtered ? "Nothing here" : "No findings")
                .font(.title3.bold())
            Text(filtered ? "No findings match this category or search."
                          : "Project Purge did not find developer artifacts.")
                .foregroundStyle(.secondary)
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
                    .font(.system(size: 16, weight: .bold))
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
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .overlay(Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1), alignment: .top)
    }
}

extension PurgeCategory {
    var icon: String {
        switch self {
        case .buildFolder: "hammer"
        case .packageCache: "shippingbox"
        case .xcodeCache: "xmark.rectangle"
        case .xcodeArchive: "archivebox"
        case .simulatorData: "iphone"
        case .deviceSupport: "cable.connector"
        case .containerData: "externaldrive"
        }
    }

    var color: Color {
        switch self {
        case .buildFolder: .mint
        case .packageCache: .purple
        case .xcodeCache: .blue
        case .xcodeArchive: .orange
        case .simulatorData: .teal
        case .deviceSupport: .indigo
        case .containerData: .brown
        }
    }
}
