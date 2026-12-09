import SwiftUI
import AppKit
import ProjectPurgeCore

@main
struct ProjectPurgeApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(model)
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
    @Published var selectedIDs = Set<FindingIdentity>()
    @Published var isScanning = false
    @Published var lastAction = ""

    init() { scan() }

    var selectedItems: [PurgeItem] {
        items.filter { selectedIDs.contains($0.id) }
    }

    var reclaimableBytes: UInt64 {
        selectedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    var reclaimableSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(reclaimableBytes), countStyle: .file)
    }

    func scan() {
        isScanning = true
        Task.detached { [weak self] in
            let summary = ProjectPurgeScanner.scan()
            await MainActor.run {
                self?.items = summary.items
                self?.selectedIDs = []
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
    @EnvironmentObject var model: AppModel
    @State private var search = ""

    private var filteredItems: [PurgeItem] {
        model.items.filter { item in
            search.isEmpty ||
            item.name.localizedCaseInsensitiveContains(search) ||
            item.path.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationSplitView {
            SidebarView()
        } detail: {
            VStack(spacing: 0) {
                HeaderView(search: $search)
                StatusStripView()
                ItemListView(items: filteredItems)
                ActionBarView()
            }
        }
        .searchable(text: $search, placement: .toolbar)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct SidebarView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PROJECT PURGE")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.top, 18)

            Label("All findings", systemImage: "square.stack")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)

            ForEach(PurgeCategory.allCases, id: \.self) { category in
                let count = model.items.filter { $0.category == category }.count
                SidebarItem(title: category.rawValue,
                            count: count,
                            icon: icon(for: category),
                            color: color(for: category))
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

    var body: some View {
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
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .font(.system(size: 13))
    }
}

private struct HeaderView: View {
    @EnvironmentObject var model: AppModel
    @Binding var search: String

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Developer storage")
                    .font(.system(size: 24, weight: .bold))
                Text(model.lastAction)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            TextField("Search artifacts", text: $search)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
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
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack {
            SummaryPill(title: "Found", value: model.items.count.description, color: .blue)
            SummaryPill(title: "Selected", value: model.reclaimableSize, color: .mint)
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
    @EnvironmentObject var model: AppModel
    let items: [PurgeItem]

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                if items.isEmpty && !model.isScanning {
                    EmptyStateView()
                        .padding(.top, 90)
                } else {
                    ForEach(items) { item in
                        ItemRow(item: item)
                            .environmentObject(model)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
    }
}

private struct ItemRow: View {
    @EnvironmentObject var model: AppModel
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
            Text("Nothing to purge")
                .font(.title3.bold())
            Text("Project Purge did not find recoverable developer artifacts.")
                .foregroundStyle(.secondary)
        }
    }
}

private struct ActionBarView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(model.selectedIDs.count) items selected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(model.reclaimableSize)
                    .font(.system(size: 16, weight: .bold))
            }
            Spacer()
            Label("Read-only — no files are changed", systemImage: "lock")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .overlay(Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1), alignment: .top)
    }
}
