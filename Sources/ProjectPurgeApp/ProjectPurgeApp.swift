import SwiftUI
import AppKit
import ProjectPurgeCore

@main
struct ProjectPurgeApp: App {
    @StateObject private var model = AppModel()
    @AppStorage("menuBar") private var menuBar = false
    @NSApplicationDelegateAdaptor private var quitGuard: QuitGuard

    init() {
        // Unbundled SwiftPM executables start without a Dock icon or focus; make it a normal app.
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async { NSApplication.shared.activate(ignoringOtherApps: true) }
    }

    private func tidyTitleBar(_ window: NSWindow) {
        guard window.title == "Project Purge" else { return }
        // Top bar across the whole window; without this the sidebar runs up under it.
        if window.styleMask.contains(.fullSizeContentView) { window.styleMask.remove(.fullSizeContentView) }
        // The toolbar's sidebar divider no longer lines up with the sidebar, so drop it.
        if let toolbar = window.toolbar,
           let divider = toolbar.items.firstIndex(where: { $0 is NSTrackingSeparatorToolbarItem }) {
            toolbar.removeItem(at: divider)
        }
        // Navigational items lead the toolbar, so the sidebar button stays beside the window controls.
        if let toggle = window.toolbar?.items.first(where: { $0.itemIdentifier == .toggleSidebar || $0.itemIdentifier.rawValue.hasSuffix(".toggleSidebar") }),
           !toggle.isNavigational {
            toggle.isNavigational = true
        }
    }

    var body: some Scene {
        // One window: every window would share the same scan and selection.
        Window("Project Purge", id: "main") {
            MainView(model: model)
                .frame(minWidth: 980, minHeight: 680)
                .onAppear {
                    model.updates.start()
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
                Button("Check for Updates…") { Task { await model.updates.manualCheck() } }
            }
            CommandGroup(replacing: .newItem) {
                Button("Scan Again") { model.scan() }
                    .keyboardShortcut("r", modifiers: [.command])
                Button("Refresh Projects Only") { model.scan(projectsOnly: true) }
                    .disabled(model.isScanning || model.isCleaning || model.projectFolders.isEmpty)
                Button("Add Project Folder…") { model.addProjectFolders() }
                    .keyboardShortcut("o", modifiers: [.command])
            }
            CommandGroup(after: .pasteboard) {
                // .searchable has no ⌘F on macOS 13, and searchFocused needs macOS 15.
                Button("Find…") {
                    (NSApp.keyWindow?.toolbar?.items.first { $0 is NSSearchToolbarItem } as? NSSearchToolbarItem)?
                        .beginSearchInteraction()
                }
                .keyboardShortcut("f", modifiers: .command)
            }
            SidebarCommands()
            CommandGroup(replacing: .help) {
                Button("Project Purge on GitHub") {
                    NSWorkspace.shared.open(URL(string: "https://github.com/Davin-X/project-purge")!)
                }
            }
        }

        MenuBarExtra("Project Purge", systemImage: "externaldrive", isInserted: $menuBar) {
            CompanionMenu(model: model)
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

            Preferences(model: model)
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
                Label("Scans and cleanup stay on this Mac. Update checks contact GitHub.",
                      systemImage: "lock.shield")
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

    static let purgeAccent = Color(nsColor: .themed(light: 0x087F68, dark: 0x45D6B5))
    /// Text on an accent fill.
    static let purgeOnAccent = Color(nsColor: .themed(light: 0xFFFFFF, dark: 0x04201C))
    /// The Overview card: dark enough for white text in both appearances.
    static let purgeHero = Color(nsColor: .themed(light: 0x0A6B59, dark: 0x0D5648))
    static let purgeBackground = Color(nsColor: .themed(light: 0xF5F5F7, dark: 0x141416))
    static let purgeSurface = Color(nsColor: .themed(light: 0xFFFFFF, dark: 0x1E1E21))
}

extension View {
    func card() -> some View { modifier(Card()) }
}

private struct Card: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        content.background(Color.purgeSurface)
            .clipShape(shape)
            .overlay(shape.stroke(Color.primary.opacity(contrast == .increased ? 0.3 : 0.08), lineWidth: 1))
    }
}

/// The system's prominent style draws white text, which is unreadable on the light teal of dark mode.
struct AccentButtonStyle: ButtonStyle {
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

struct MainView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                // Swapped, not covered: the list's keys must not act on findings that are out of sight.
                if let tool = model.tool {
                    ToolScreen(tool: tool, model: model).id(tool)
                } else {
                    HeaderView(model: model)
                    FilterBarView(model: model)
                    ItemListView(items: model.visibleItems, model: model)
                    ActionBarView(model: model)
                }
            }
            .background(Color.purgeBackground)
        }
        .tint(.purgeAccent)
        .navigationTitle("Project Purge")
        .searchable(text: model.tool == nil || model.tool == .overview ? $model.search : $model.toolSearch, placement: .toolbar, prompt: "Search by name or path")
        .sheet(isPresented: $model.confirmingTrash) { TrashConfirmationView(model: model) }
        .sheet(isPresented: $model.showingResults) { ResultsView(model: model) }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in
            model.checkReminder()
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
            if model.activityUnknown && items.contains(where: { $0.category == .buildFolder }) {
                Label("Could not check project activity. Make sure no tools are using these folders.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else if items.contains(where: { model.active.contains($0.id) }) {
                Label("A process is working in a selected project. Moving it may interrupt work.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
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
struct WarningsView: View {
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

struct SidebarView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var scheme
    private var label: Color { Color(hex: scheme == .dark ? 0xF0F1F3 : 0x202428) }
    private var muted: Color { Color(hex: scheme == .dark ? 0xB7BAC0 : 0x54595F) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                toolRow(.overview)
                row("All findings", category: nil)
                ForEach(PurgeCategory.sidebarSections, id: \.title) { section in
                    sectionTitle(section.title)
                    ForEach(section.categories, id: \.self) { category in
                        row(category.displayTitle, category: category)
                    }
                }
                UpdateIndicator(updates: model.updates)
                sectionTitle("Tools")
                ForEach(Tool.sidebarTools) { toolRow($0) }
            }
            .padding(10)
            // Custom rows lose the List's arrow keys; put them back.
            .focusable()
            .noFocusRing()
            .onMoveCommand { direction in
                if direction == .up { model.moveSidebar(by: -1) }
                if direction == .down { model.moveSidebar(by: 1) }
            }
        }
        // macOS opens the sidebar at its maximum and ignores the ideal width, so the maximum is the default.
        .navigationSplitViewColumnWidth(min: 232, ideal: 248, max: 252)
    }

    private func toolRow(_ tool: Tool) -> some View {
        let isSelected = model.tool == tool
        return Button { model.open(tool) } label: {
            HStack(spacing: 9) {
                Image(systemName: tool.icon)
                    .foregroundStyle(isSelected ? Color.purgeAccent : muted)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(tool.rawValue).foregroundStyle(label)
                Spacer()
            }
            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(isSelected ? Color.purgeAccent.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.callout.weight(.semibold))
            .foregroundStyle(muted)
            .padding(.leading, 10)
            .padding(.top, 12)
            .padding(.bottom, 3)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ title: String, category: PurgeCategory?) -> some View {
        let number = PurgeCategory.sidebarOrder.firstIndex(of: category)! + 1
        let isSelected = model.tool == nil && model.category == category
        let count = category.map { model.counts[$0]?.0 ?? 0 }
            ?? model.items.count
        return Button { model.category = category } label: {
            HStack(spacing: 9) {
                Image(systemName: category?.icon ?? "square.stack.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(isSelected ? Color.purgeAccent : muted)
                    .frame(width: 20)
                    .opacity(count == 0 ? 0.5 : 1)
                    .accessibilityHidden(true)
                let name = Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(count == 0 && !isSelected ? muted : label)
                    .fixedSize()
                if count > 0 {
                    let bytes = category.flatMap { model.counts[$0]?.1 }
                    let value = Text(bytes.map(AppModel.size) ?? String(count))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(isSelected ? Color.purgeAccent : muted)
                        .fixedSize()
                        .help("\(count) items")
                        .accessibilityLabel(bytes.map { "\(count) items, \(AppModel.size($0))" } ?? "\(count) items")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 0) {
                            name
                            Spacer(minLength: 6)
                            value
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            name
                            value
                        }
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    name
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 32)
            .background(isSelected ? Color.purgeAccent.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(number > 9 ? nil
            : KeyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct HeaderView: View {
    @ObservedObject var model: AppModel

    private var subtitle: String {
        let visible = model.visibleItems
        let countPart: String
        if model.isScanning && model.items.isEmpty {
            countPart = "Scanning…"
        } else if model.isFiltered {
            countPart = "\(visible.count) of \(model.items.count) items shown"
        } else if model.items.isEmpty {
            if model.totalsMayBeLow { countPart = "Scan incomplete" }
            else { countPart = "No developer artifacts found" }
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
        let movable = visible.filter { model.moveableIDs.contains($0.id) }.reduce(0) { $0 + $1.estimatedAllocatedBytes }
        let partial = model.totalsMayBeLow ? " (partial)" : ""
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(model.category?.displayTitle ?? "Storage overview")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                ScanControls(model: model)
            }
            HStack(alignment: .bottom, spacing: 24) {
                if !visible.isEmpty {
                    Metric(value: AppModel.size(movable), label: "Reclaimable (est.)\(partial)", accent: true)
                        .help("Estimated size of the findings that can be moved to the Trash")
                }
                if !visible.isEmpty {
                    let total = visible.reduce(UInt64(0)) { $0 + $1.estimatedAllocatedBytes }
                    if total > movable && movable > 0 {
                        Metric(value: AppModel.size(total - movable), label: "Review only\(partial)")
                    }
                    if total > movable {
                        Metric(value: AppModel.size(total), label: "Total detected\(partial)")
                    }
                }
                Spacer(minLength: 0)
                if let disk = model.disk {
                    // Space comes back only after the Trash is emptied.
                    let freed = min(model.estimatedHomeDiskSelectedBytes, disk.total - min(disk.free, disk.total))
                    Metric(value: AppModel.size(disk.free + freed),
                           label: freed > 0 ? "After emptying Trash" : "Available space")
                }
            }
            if model.reusedCaches {
                Text("Projects refreshed. Global cache sizes may be from the previous scan.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if model.reminderDue { Label("Time for a new scan", systemImage: "clock") }
            ScanProgress(model: model)
            StorageBarView(model: model)
            HStack(spacing: 8) {
                Text(subtitle)
                Spacer()
                WarningsView(model: model)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .card()
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

}

struct ScanControls: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            let addFolderButton = Button { model.addProjectFolders() } label: {
                Label("Add Folder…", systemImage: "folder.badge.plus")
            }
            .help("Add a project folder to scan (⌘O)")
            // One accent button at a time: Overview has its review button.
            if model.projectFolders.isEmpty && (model.tool != .overview || model.moveableIDs.isEmpty) {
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
                    Label("Scan", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(model.isCleaning)
                .help("Scan again (⌘R)")
            }
        }
    }
}

struct ScanProgress: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if model.isScanning {
            HStack {
                Text(model.scanStart, style: .timer).fixedSize()
                Text("\(model.visited) folders")
                Text(model.scanPath).lineLimit(1).truncationMode(.middle)
            }.font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// One headline number and what it means.
struct Metric: View {
    let value: String
    let label: String
    var accent = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: accent ? 28 : 20, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(accent ? Color.purgeAccent : Color.primary)
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .default, value: value)
            Text(label)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Where the space is: one segment per category.
private struct StorageBarView: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let parts = AppModel.byCategory(model.visibleItems)
        let total = parts.reduce(0) { $0 + $1.bytes }
        // One category needs no breakdown.
        // Top three categories by size, the rest folded into Other; the sidebar lists every category.
        let rest = parts.dropFirst(3).reduce(0) { $0 + $1.bytes }
        let slices = parts.prefix(3).map { (title: $0.category.displayTitle, color: $0.category.color, bytes: $0.bytes) }
            + (rest > 0 ? [(title: "Other", color: Color.secondary, bytes: rest)] : [])
        if parts.count > 1 && total > 0 {
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { geometry in
                    HStack(spacing: 2) {
                        ForEach(slices, id: \.title) { slice in
                            slice.color
                                .frame(width: max(2, (geometry.size.width - CGFloat(slices.count - 1) * 2)
                                                  * CGFloat(slice.bytes) / CGFloat(total)))
                        }
                    }
                }
                .saturation(0.7)  // keeps the chart quieter than the reclaimable figure
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: total)
                .frame(height: 6)
                .clipShape(Capsule())
                .accessibilityHidden(true)  // the legend says the same in text
                HStack(spacing: 16) {
                    ForEach(slices, id: \.title) { slice in
                        HStack(spacing: 5) {
                            Circle().fill(slice.color).frame(width: 8, height: 8)
                            Text(slice.title).foregroundStyle(.secondary)
                            Text(AppModel.size(slice.bytes)).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(.callout)
                .lineLimit(1)
            }
        }
    }
}

private struct ClearFiltersButton: View {
    @ObservedObject var model: AppModel
    @StateObject private var hover = HoverState()

    var body: some View {
        Button { model.clearFilters() } label: {
            HStack(spacing: 4) {
                Image(systemName: "xmark").imageScale(.small).accessibilityHidden(true)
                Text("Clear filters")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(hover.active ? Color.purgeAccent : Color.secondary)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.active = $0 }
        .help("Show everything again")
    }
}

/// Search and age sit together, right above the list they filter.
struct FilterBarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { actions; Spacer(); filters }
            VStack(alignment: .leading, spacing: 8) { actions; filters }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.bottom, 14)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            let selectable = model.selectableIDs
            let allSelected = !selectable.isEmpty && selectable.isSubset(of: model.selectedIDs)
            Button(allSelected ? "Deselect All" : "Select All") {
                model.selectedIDs = allSelected ? [] : selectable
            }
            .disabled(selectable.isEmpty || model.isScanning || model.isCleaning)
            .help("Select every item shown that can be moved to the Trash")
            let suggested = selectable.intersection(model.recommended)
            Button("Select Recommended") { model.selectedIDs = suggested }
                .disabled(suggested.isEmpty || model.isScanning || model.isCleaning)
                .help("Replace selection with inactive dependencies and retired extensions in this view")
        }
    }

    private var filters: some View {
        HStack(spacing: 12) {
            if model.isFiltered {
                ClearFiltersButton(model: model)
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
    }
}

/// The system spinner is too pale to see here, especially in an inactive window.
struct Spinner: View {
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

/// A column title that sorts its list.
struct SortHeading: View {
    let title: String
    let active: Bool
    let ascending: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(title)
                if active {
                    Image(systemName: ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
            }
            .font(.callout.weight(active ? .semibold : .medium))
            .foregroundStyle(active ? Color.primary : Color.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sort by \(title)")
        .accessibilityValue(active ? (ascending ? "ascending" : "descending") : "")
        .help(active ? "Reverse the order" : "Sort by \(title.lowercased())")
    }
}

private struct ItemListView: View {
    let items: [PurgeItem]
    @ObservedObject var model: AppModel
    @StateObject private var keys = KeyMonitor()

    var body: some View {
        let groups = model.visibleGroups
        let showsAge = items.contains { $0.lastModified != nil }
        VStack(spacing: 0) {
            if !items.isEmpty {
                HStack(spacing: 12) {
                    heading("Name", .name)
                    Spacer()
                    if showsAge {
                        heading("Modified", .modified).frame(width: 150, alignment: .trailing)
                    } else {
                        Text("Status").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                            .frame(width: 124, alignment: .trailing)
                    }
                    heading("Size", .size).frame(width: 80, alignment: .trailing)
                    Color.clear.frame(width: 56, height: 1)  // the two row buttons
                }
                .padding(.leading, 94)
                .padding(.trailing, 22)
                .padding(.bottom, 6)
            }
            ScrollViewReader { proxy in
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
                            ForEach(groups) { group in
                                groupView(group, showsAge: showsAge)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                }
                .onChange(of: model.cursor) { id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }
        // Clicks do not focus a .focusable() view on macOS 13, so read the keys directly.
        .onAppear {
            keys.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [model] in
                model.handleListKey($0) ? nil : $0
            }
        }
        .onDisappear {
            if let monitor = keys.monitor { NSEvent.removeMonitor(monitor) }
            keys.monitor = nil
        }
        .onChange(of: model.category) { _ in model.cursor = nil }  // back in the sidebar
    }

    private func heading(_ title: String, _ key: SortKey) -> some View {
        SortHeading(title: title, active: model.sortKey == key, ascending: model.sortAscending) { model.sort(by: key) }
    }

    private func groupView(_ group: ItemGroup, showsAge: Bool) -> some View {
        let collapsed = model.collapsedGroups.contains(group.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    if collapsed { model.collapsedGroups.remove(group.id) } else { model.collapsedGroups.insert(group.id) }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                        .frame(width: 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("\(collapsed ? "Expand" : "Collapse") \(group.title)")
                let selectable = model.selectableIDs(in: group)
                // One binding per item, so a partly selected group shows the mixed dash.
                Toggle(sources: group.items.map(\.id).filter(selectable.contains).map { id in Binding(
                    get: { model.selectedIDs.contains(id) },
                    set: { on in
                        if on { model.selectedIDs.insert(id) } else { model.selectedIDs.remove(id) }
                    }
                ) }, isOn: \.self) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel("Select all in \(group.title)")
                .help("Select everything in \(group.title) that can be moved to the Trash")
                .disabled(selectable.isEmpty || model.isScanning || model.isCleaning)
                Image(systemName: group.icon)
                    .foregroundStyle(.secondary)
                Text(group.title)
                    .font(.body.weight(.semibold))
                Text("· \(group.items.count)").font(.callout).foregroundStyle(.secondary)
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
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 12)
            if !collapsed {
                VStack(spacing: 0) {
                    ForEach(group.items) { item in
                        ItemRow(model: model, item: item, showsAge: showsAge, isCursor: model.cursor == item.id)
                            .id(item.id)
                            .contentShape(Rectangle())
                            .simultaneousGesture(TapGesture().onEnded {
                                model.cursor = item.id
                                model.listWindow = NSApp.keyWindow
                            })
                        if item.id != group.items.last?.id {
                            Divider().padding(.leading, 74)
                        }
                    }
                }
                .card()
            }
        }
    }
}

private struct ItemRow: View {
    @ObservedObject var model: AppModel
    let item: PurgeItem
    let showsAge: Bool
    var isCursor = false
    @StateObject private var hover = HoverState()

    private var isSelected: Bool { model.selectedIDs.contains(item.id) }

    @ViewBuilder private func status(block: String?, compact: Bool) -> some View {
        if let block {
            badge("Review only", "lock.fill", .secondary, compact).help(block)
        } else if model.active.contains(item.id) {
            badge("Active project", "bolt.fill", .orange, compact)
        } else if model.recommended.contains(item.id) {
            badge("Recommended", "checkmark.circle.fill", .purgeAccent, compact)
        } else if !compact {
            Text("Movable").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func badge(_ title: String, _ icon: String, _ color: Color, _ compact: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            if !compact { Text(title) }
        }
        .font(.callout.weight(.medium))
        .foregroundStyle(color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .help(title)
    }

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
            .disabled(model.isCleaning || model.isScanning || !model.moveableIDs.contains(item.id))
            .help(block ?? "Select to move to the Trash")

            Image(systemName: item.category.icon)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.rowTitle)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if showsAge { status(block: block, compact: true) }
                }
                Text(item.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .help(item.evidence.isEmpty ? item.path : "\(item.path)\n\(item.evidence)")
            .frame(maxWidth: .infinity, alignment: .leading)

            if showsAge {
                Text(item.ageDescription ?? "—")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: 150, alignment: .trailing)
            } else {
                status(block: block, compact: false)
                    .frame(width: 124, alignment: .trailing)
            }

            Text(item.size)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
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
            .opacity(hover.active ? 1 : 0.65)  // dimmed, not hidden, so keyboard users still see what has focus

            Button { model.detailID = item.id } label: {
                Image(systemName: "info.circle")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Details for \(item.name) in \(place)")
            .help("Show item details")
            .opacity(hover.active || model.detailID == item.id ? 1 : 0.65)
            .popover(isPresented: Binding(
                get: { model.detailID == item.id },
                set: { if !$0 && model.detailID == item.id { model.detailID = nil } }
            )) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(item.name).font(.headline)
                    Text(item.path).textSelection(.enabled)
                    if !item.evidence.isEmpty { Text(item.evidence) }
                    Text(item.recoveryHint).foregroundStyle(.secondary)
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
        .frame(minHeight: 58)
        .background(isSelected ? Color.purgeAccent.opacity(0.08) : hover.active ? Color.primary.opacity(0.03) : Color.clear)
        .overlay(alignment: .leading) {
            if isSelected { Color.purgeAccent.frame(width: 3) }
        }
        .overlay {
            if isCursor { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.purgeAccent, lineWidth: 2).padding(2) }
        }
        .onHover { hover.active = $0 }
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.path, forType: .string)
            }
            Button("Show Details") { model.detailID = item.id }
            Button("Protect This Folder") { model.protect(item.path) }.disabled(model.isCleaning)
            if item.category == .buildFolder {
                Button("Protect This Project") {
                    model.protect(item.project?.root ?? (item.path as NSString).deletingLastPathComponent)
                }.disabled(model.isCleaning)
            }
        }
    }
}

struct EmptyStateView: View {
    let filtered: Bool
    @ObservedObject var model: AppModel

    var body: some View {
        let incomplete = !filtered && model.totalsMayBeLow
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
                ClearFiltersButton(model: model)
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
                Text("\(count == 1 ? "1 item" : "\(count) items") selected · \(model.estimatedSelectedSize) (est.)")
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
            }
            Spacer()
            if model.isCleaning {
                ProgressView().controlSize(.small)
                Text("Moving to Trash…").font(.caption).foregroundStyle(.secondary)
            }
            if count > 0 {
                Button("Deselect All") { model.selectedIDs.removeAll() }
                    .disabled(model.isCleaning || model.isScanning)
                    .buttonStyle(.bordered)
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .help("Deselect all (⇧⌘A)")
                Button("Move to Trash…") { model.confirmingTrash = true }
                    .buttonStyle(AccentButtonStyle())
                    .disabled(model.isCleaning || model.isScanning)
            }
        }
        .frame(minHeight: 28)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Color.primary.opacity(0.09).frame(height: 1) }
    }
}

extension PurgeCategory {
    var displayTitle: String {
        switch self {
        case .buildFolder: "Build folders"
        case .packageCache: "Package caches"
        case .agentWorktree: "Agent worktrees"
        case .oldExtension: "Old extensions"
        case .xcodeCache: "Xcode caches"
        case .xcodeArchive: "Xcode archives"
        case .appCache: "App caches"
        default: rawValue
        }
    }

    static let sidebarSections: [(title: String, categories: [PurgeCategory])] = [
        ("Development", [.buildFolder, .packageCache, .agentWorktree, .oldExtension]),
        ("System", [.xcodeCache, .xcodeArchive, .simulatorData, .deviceSupport, .containerData, .appCache]),
    ]
    /// Sidebar rows top to bottom, "All findings" first: the ⌘1–⌘9 and arrow-key order.
    static let sidebarOrder: [PurgeCategory?] = [nil] + sidebarSections.flatMap(\.categories)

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
