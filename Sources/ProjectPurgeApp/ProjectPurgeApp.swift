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
        WindowGroup {
            MainView(model: model)
                .frame(minWidth: 980, minHeight: 680)
        }
        .windowStyle(.titleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Scan Projects") { model.scan() }
                    .keyboardShortcut("r", modifiers: [.command])
            }
        }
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

    init() { scan() }

    var selectedItems: [PurgeItem] {
        items.filter { selectedIDs.contains($0.id) }
    }

    var estimatedSelectedBytes: UInt64 {
        selectedItems.reduce(0) { $0 + $1.estimatedAllocatedBytes }
    }

    var estimatedSelectedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(estimatedSelectedBytes), countStyle: .file)
    }

    var totalEstimatedSize: String {
        let bytes = items.reduce(0) { $0 + $1.estimatedAllocatedBytes }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        Task.detached { [weak self] in
            let summary = ProjectPurgeScanner.scan()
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

    private var filteredItems: [PurgeItem] {
        model.items.filter { item in
            (model.category == nil || item.category == model.category) && (model.search.isEmpty ||
            item.name.localizedCaseInsensitiveContains(model.search) ||
            item.path.localizedCaseInsensitiveContains(model.search))
        }
    }

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                HeaderView(model: model)
                StatusStripView(model: model)
                WarningsView(model: model)
                ItemListView(items: filteredItems, model: model)
                ActionBarView(model: model)
            }
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: "Search artifacts")
        .navigationTitle("Project Purge")
        .background(Color(nsColor: .windowBackgroundColor))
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
            Text("PROJECT PURGE")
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
                            icon: icon(for: category),
                            color: color(for: category),
                            isSelected: model.category == category) { model.category = category }
            }

            Spacer()

            HStack(spacing: 8) {
                Circle().fill(.green).frame(width: 7, height: 7)
                Text("Local scan")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 16)
        }
        .frame(minWidth: 220)
    }

    private func icon(for category: PurgeCategory) -> String {
        switch category {
        case .buildFolder: "hammer"
        case .packageCache: "shippingbox"
        case .xcodeCache: "xmark.rectangle"
        case .xcodeArchive: "archivebox"
        case .simulatorData: "iphone"
        case .deviceSupport: "cable.connector"
        case .containerData: "externaldrive"
        }
    }

    private func color(for category: PurgeCategory) -> Color {
        switch category {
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
                Text(model.lastAction)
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
                    Label("Scan again", systemImage: "arrow.clockwise")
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
            SummaryPill(title: "Found", value: model.items.count.description, color: .blue)
            SummaryPill(title: "Total (est.)", value: model.totalEstimatedSize, color: .blue)
            SummaryPill(title: "Selected (est.)", value: model.estimatedSelectedSize, color: .mint)
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 14)
    }
}

private struct SummaryPill: View {
    let title: String
    let value: String
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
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
                    EmptyStateView()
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
            .disabled(!model.moveableIDs.contains(item.id))
            .help(model.moveableIDs.contains(item.id) ? "Select to include in a plan" : "Plan-only: the CLI will not move this")

            ZStack {
                RoundedRectangle(cornerRadius: 9)
                    .fill(categoryColor.opacity(0.12))
                Image(systemName: categoryIcon)
                    .foregroundStyle(categoryColor)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.name)
                    .font(.system(size: 14, weight: .semibold))
                Text(item.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !item.evidence.isEmpty {
                    Text(item.evidence)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let project = item.project {
                    Text("project: \(project.name)")
                        .font(.system(size: 11))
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

    private var categoryColor: Color {
        switch item.category {
        case .buildFolder: .mint
        case .packageCache: .purple
        case .xcodeCache: .blue
        case .xcodeArchive: .orange
        case .simulatorData: .teal
        case .deviceSupport: .indigo
        case .containerData: .brown
        }
    }

    private var categoryIcon: String {
        switch item.category {
        case .buildFolder: "hammer"
        case .packageCache: "shippingbox"
        case .xcodeCache: "xmark.rectangle"
        case .xcodeArchive: "archivebox"
        case .simulatorData: "iphone"
        case .deviceSupport: "cable.connector"
        case .containerData: "externaldrive"
        }
    }
}

private struct EmptyStateView: View {
    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(.green.opacity(0.12)).frame(width: 72, height: 72)
                Image(systemName: "checkmark")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(.green)
            }
            Text("No findings")
                .font(.title3.bold())
            Text("Project Purge did not find developer artifacts.")
                .foregroundStyle(.secondary)
        }
    }
}

private struct ActionBarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(model.selectedIDs.count) items selected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(model.estimatedSelectedSize)
                    .font(.system(size: 16, weight: .bold))
            }
            Spacer()
            Label("Read-only in this build — use the CLI to plan/clean", systemImage: "lock")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .overlay(Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1), alignment: .top)
    }
}
