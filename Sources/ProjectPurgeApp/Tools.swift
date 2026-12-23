import Charts
import SwiftUI
import ProjectPurgeCore

final class HoverState: ObservableObject { @Published var active = false }
final class KeyMonitor: ObservableObject { var monitor: Any? }

enum Tool: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case history = "Cleanup History"
    case trends = "Storage Trends"
    case sessions = "Agent Sessions"
    case shelf = "Version Shelf"
    case protected = "Protected Folders"
    /// Overview sits above the categories, not among the tools.
    static let sidebarTools = allCases.filter { $0 != .overview }
    var id: Self { self }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .history: "clock.arrow.circlepath"
        case .trends: "chart.bar"
        case .sessions: "text.bubble"
        case .shelf: "square.stack.3d.up"
        case .protected: "lock"
        }
    }
    var purpose: String {
        switch self {
        case .overview: ""  // has its own header
        case .history: "Your last 20 cleanups. Restore works while an item is still in the Trash."
        case .trends: "How much developer data your scans found over time, including review-only items."
        case .sessions: "Saved Claude and Codex conversations by project. Review only: nothing here is moved or deleted."
        case .shelf: "Older copies of apps and installers. Review only: remove them yourself in Finder."
        case .protected: "Folders that Project Purge never moves."
        }
    }
}

enum SessionFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case claude = "Claude"
    case codex = "Codex"
    case missing = "Folder not found"
    var id: Self { self }
}

extension AppModel {
    func open(_ target: Tool) {
        if target == .history || target == .trends {
            // Open the window even when unreadable: the Clear button is in it.
            do { journal = try Journal.load() } catch { journal = Journal(); showError(error) }
        }
        if tool != target { toolSearch = ""; cursor = nil }
        tool = target
        if target == .sessions { loadSessions() }
        guard target == .shelf, !loadingShelf else { return }
        loadingShelf = true
        Task {
            shelf = await Task.detached { VersionShelf.scan() }.value
            loadingShelf = false
        }
    }

    func loadSessions() {
        guard !loadingSessions else { return }
        loadingSessions = true
        Task {
            sessions = await Task.detached { AgentSessions.scan() }.value
            loadingSessions = false
        }
    }

    /// Arrow keys: Overview, the categories, then the tools.
    func moveSidebar(by step: Int) {
        let categories = PurgeCategory.sidebarOrder, tools = Tool.sidebarTools
        let current = tool == .overview ? -1 : tool.map { categories.count + tools.firstIndex(of: $0)! } ?? categories.firstIndex(of: category)!
        let next = current + step
        if next == -1 { open(.overview) }
        else if categories.indices.contains(next) { category = categories[next] }
        else if tools.indices.contains(next - categories.count) { open(tools[next - categories.count]) }
    }

    func matchesToolSearch(_ texts: String?...) -> Bool {
        toolSearch.isEmpty || texts.contains { $0?.localizedCaseInsensitiveContains(toolSearch) == true }
    }

    func sortSessions(by key: SortKey) {
        if sessionSort == key { sessionAscending.toggle() } else { sessionSort = key; sessionAscending = key == .name }
    }

    var visibleSessions: [AgentSessionGroup] {
        (sessions?.groups ?? []).filter { group in
            switch sessionFilter {
            case .all: true
            case .claude, .codex: group.agent == sessionFilter.rawValue
            case .missing: group.projectMissing
            }
        }
        .filter { matchesToolSearch($0.name, $0.projectPath) }
        .sorted { a, b in
            let order: ComparisonResult = switch sessionSort {
            case .name: a.name.localizedStandardCompare(b.name)
            case .size: NSNumber(value: a.sizeBytes).compare(NSNumber(value: b.sizeBytes))
            case .modified: (a.lastUsed ?? .distantPast).compare(b.lastUsed ?? .distantPast)
            }
            return order == .orderedSame ? a.id < b.id : (order == .orderedAscending) == sessionAscending
        }
    }

    func protect(_ path: String) {
        let canonical = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        changeProtection(canonical, protected: true)
    }

    func changeProtection(_ path: String, protected: Bool) {
        do {
            protectedPaths = try Protection.set(path, protected: protected)
            selectedIDs.removeAll()
            rescanForFolderChange()
        } catch { showError(error) }
    }

    func restore(_ record: TrashRecord, event: UUID) {
        do {
            journal = try Journal.update { latest in
                guard let i = latest.events.firstIndex(where: { $0.id == event }),
                      let j = latest.events[i].records.firstIndex(where: { $0.id == record.id }) else {
                    throw CocoaError(.fileReadNoSuchFile)
                }
                try latest.events[i].records[j].restore()
                latest.events[i].records[j].restored = true
            }
            scan()
        } catch { showError(error) }
    }

    func showError(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.runModal()
    }

    func checkReminder() {
        let days = UserDefaults.standard.integer(forKey: "reminderDays")
        let elapsed = -(journal.scans.first?.date.timeIntervalSinceNow ?? 0)
        let due = days > 0 && elapsed >= Double(days) * 86400
        if due && !reminderDue { NSApp.requestUserAttention(.informationalRequest) }
        reminderDue = due
    }
}

struct Preferences: View {
    @ObservedObject var model: AppModel
    @AppStorage("menuBar") var menuBar = false
    @AppStorage("reminderDays") var days = 0

    var body: some View {
        Section("Scanning") {
            Toggle("Show in menu bar", isOn: $menuBar)
            Picker("Remind me while the app is open", selection: $days) {
                Text("Never").tag(0)
                Text("Daily").tag(1)
                Text("Weekly").tag(7)
                Text("Monthly").tag(30)
            }.onChange(of: days) { _ in model.checkReminder() }
        }
        UpdatePreferences(updates: model.updates)
        Section("Protected folders") { ProtectedList(model: model) }
    }
}

struct CompanionMenu: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) var openWindow
    var body: some View {
        Text(model.isScanning ? "Scanning…" : "\(model.moveableIDs.count) movable items")
        if model.reminderDue { Text("Time for a new scan") }
        Button("Open Project Purge") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Scan Again") { model.scan() }.disabled(model.isScanning || model.isCleaning)
        Button("Quit") { NSApp.terminate(nil) }.disabled(model.isCleaning)
    }
}

struct ProtectedList: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Text("Protected folders remain visible. The app and CLI refuse to move them or their contents. You can also place an empty .projectpurgeignore file in a folder.")
            .font(.callout).foregroundStyle(.secondary)
        ForEach(model.protectedPaths, id: \.self) { path in
            HStack {
                Text(path).textSelection(.enabled)
                Spacer()
                Button("Unprotect") { model.changeProtection(path, protected: false) }
            }
        }.disabled(model.isCleaning)
        Button("Protect Folder…") {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            if panel.runModal() == .OK, let path = panel.url?.path { model.protect(path) }
        }.disabled(model.isCleaning)
        .onAppear {
            do { model.protectedPaths = try Protection.paths() }
            catch { model.showError(error) }
        }
    }
}

/// A tool as a full screen: the same header card as the findings, then its content.
struct ToolScreen: View {
    let tool: Tool
    @ObservedObject var model: AppModel

    var body: some View {
        if tool == .overview { Overview(model: model) } else { screen }
    }

    @ViewBuilder private var screen: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(tool.rawValue).font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                actions
            }
            if tool != .history && tool != .protected { metrics }
            Text(tool.purpose)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .card()
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
        if tool == .sessions, model.sessions?.groups.isEmpty == false { sessionControls }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
        }
    }

    @ViewBuilder private var actions: some View {
        switch tool {
        case .history, .trends:
            Button("Clear Local History…") {
                let alert = NSAlert()
                alert.messageText = "Clear cleanup history and storage trends?"
                alert.informativeText = "Files stay in Trash. Restore links will be removed."
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Clear")
                if alert.runModal() == .alertSecondButtonReturn {
                    do { model.journal = try Journal.clear() }
                    catch { model.showError(error) }
                }
            }
        case .sessions, .shelf:
            Button { model.open(tool) } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                .disabled(tool == .sessions ? model.loadingSessions : model.loadingShelf)
        case .overview, .protected: EmptyView()
        }
    }

    @ViewBuilder private var metrics: some View {
        HStack(alignment: .bottom, spacing: 24) {
            switch tool {
            case .sessions:
                if let groups = model.sessions?.groups, !groups.isEmpty {
                    Metric(value: size(groups), label: "\(groups.reduce(0) { $0 + $1.sessionCount }) sessions", accent: true)
                    ForEach(["Claude", "Codex"], id: \.self) { agent in
                        Metric(value: size(groups.filter { $0.agent == agent }), label: agent)
                    }
                    let missing = groups.filter(\.projectMissing)
                    if !missing.isEmpty { Metric(value: size(missing), label: "Project folder not found") }
                }
            case .shelf:
                if let found = model.shelf?.candidates, !found.isEmpty {
                    Metric(value: AppModel.size(found.reduce(0) { $0 + $1.sizeBytes }),
                           label: found.count == 1 ? "1 older version" : "\(found.count) older versions", accent: true)
                }
            case .trends:
                if let latest = model.journal.scans.first {
                    Metric(value: AppModel.size(latest.total),
                           label: "Detected \(latest.date.formatted(date: .abbreviated, time: .shortened))", accent: true)
                    ForEach([0, 7, 30], id: \.self) { days in
                        if let prior = model.journal.baseline(days: days) {
                            Metric(value: Trends.delta(latest.total, prior.total),
                                   label: days == 0 ? "Since previous scan"
                                       : "Since \(prior.date.formatted(date: .abbreviated, time: .omitted))")
                        }
                    }
                }
            case .overview, .history, .protected: EmptyView()
            }
        }
    }

    private func size(_ groups: [AgentSessionGroup]) -> String {
        AppModel.size(groups.reduce(0) { $0 + $1.sizeBytes })
    }

    private var sessionControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Show", selection: $model.sessionFilter) {
                ForEach(SessionFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            HStack(spacing: 12) {
                heading("Project", .name)
                Spacer()
                heading("Last used", .modified).frame(width: 120, alignment: .trailing)
                heading("Size", .size).frame(width: 80, alignment: .trailing)
                Color.clear.frame(width: 22, height: 1)  // the row button
            }
            .padding(.leading, 48)
            .padding(.trailing, 14)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }

    private func heading(_ title: String, _ key: SortKey) -> some View {
        SortHeading(title: title, active: model.sessionSort == key, ascending: model.sessionAscending) {
            model.sortSessions(by: key)
        }
    }

    @ViewBuilder private var content: some View {
        switch tool {
        case .overview: EmptyView()
        case .protected:
            VStack(alignment: .leading, spacing: 12) { ProtectedList(model: model) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .card()
        case .trends: Trends(model: model)
        case .history:
            if let problem = model.historyProblem { Text(problem).foregroundStyle(.orange) }
            let events = model.journal.events.filter { event in
                model.toolSearch.isEmpty || event.records.contains { model.matchesToolSearch($0.original) }
            }
            if model.journal.events.isEmpty {
                ToolMessage(icon: tool.icon, title: "No cleanup history yet", text: "Items you move to the Trash are listed here.")
            } else if events.isEmpty { noMatches }
            ForEach(events) { event in
                EventCard(event: event, records: event.records.filter { model.matchesToolSearch($0.original) }, model: model)
            }
        case .sessions:
            if let sessions = model.sessions {
                let groups = model.visibleSessions
                if sessions.groups.isEmpty {
                    ToolMessage(icon: tool.icon, title: "No sessions found", text: "Claude and Codex have no saved conversations on this Mac.")
                } else if groups.isEmpty { noMatches }
                else {
                    rows(groups) { group in
                        ToolRow(icon: tool.icon, title: group.name,
                                badge: group.projectMissing ? "Folder not found" : nil,
                                detail: "\(group.agent) · \(group.sessionCount) session\(group.sessionCount == 1 ? "" : "s")"
                                    + (group.projectPath.map { " · " + ($0 as NSString).abbreviatingWithTildeInPath } ?? ""),
                                path: group.projectPath, reveal: group.revealPath,
                                revealLabel: "Show largest \(group.agent) session for \(group.name) in Finder",
                                age: group.lastUsed.map { $0.formatted(.relative(presentation: .named)) } ?? "—",
                                size: group.size)
                    }
                }
                notes(sessions.issues)
            } else { loading("Checking Claude and Codex sessions…") }
        case .shelf:
            if let shelf = model.shelf {
                let found = shelf.candidates.filter { model.matchesToolSearch($0.name, $0.path) }
                if shelf.candidates.isEmpty {
                    ToolMessage(icon: "checkmark.circle", title: "No older versions found", text: "Your apps and installers have no older copies.")
                } else if found.isEmpty { noMatches }
                else {
                    rows(found) { item in
                        ToolRow(icon: item.kind == .application ? "macwindow" : "shippingbox", title: item.name, badge: nil,
                                detail: item.reason + " · " + (item.path as NSString).abbreviatingWithTildeInPath,
                                path: item.path, reveal: item.path, revealLabel: "Show \(item.name) in Finder",
                                age: nil, size: item.size)
                    }
                }
                notes(shelf.issues)
            } else { loading("Checking apps and downloads…") }
        }
    }

    private var noMatches: some View {
        ToolMessage(icon: "line.3.horizontal.decrease.circle", title: "No matches", text: "Nothing matches the current search or filter.")
    }

    private func loading(_ text: String) -> some View {
        VStack(spacing: 14) {
            Spinner(size: 40)
            Text(text).font(.headline)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 90)
    }

    private func notes(_ issues: [ScanIssue]) -> some View {
        ForEach(issues.indices, id: \.self) { i in
            Label(AppModel.plainNote(issues[i]), systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
        }
    }

    private func rows<Item: Identifiable>(_ items: [Item], @ViewBuilder row: @escaping (Item) -> ToolRow) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(items) { item in
                row(item)
                if item.id != items.last?.id { Divider().padding(.leading, 48) }
            }
        }
        .card()
    }
}

struct ToolMessage: View {
    let icon: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(title).font(.title3.bold())
            Text(text).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 90)
    }
}

struct ToolRow: View {
    let icon: String
    let title: String
    let badge: String?
    let detail: String
    /// Nil when unknown, so there is no path to copy.
    let path: String?
    let reveal: String
    let revealLabel: String
    let age: String?
    let size: String
    @StateObject private var hover = HoverState()

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    if let badge {
                        Label(badge, systemImage: "questionmark.folder")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.orange)
                            .fixedSize()
                    }
                }
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .help(path ?? detail)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let age {
                Text(age).font(.callout).foregroundStyle(.secondary).lineLimit(1).frame(width: 120, alignment: .trailing)
            }
            Text(size).font(.system(size: 13, weight: .semibold)).monospacedDigit().frame(width: 80, alignment: .trailing)
            Button(action: show) { Image(systemName: "folder") }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .accessibilityLabel(revealLabel)
                .help(revealLabel)
                .opacity(hover.active ? 1 : 0.65)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 58)
        .background(hover.active ? Color.primary.opacity(0.03) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hover.active = $0 }
        .contextMenu {
            Button(revealLabel, action: show)
            if let path {
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
                }
            }
        }
    }

    private func show() { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: reveal)]) }
}

/// One cleanup and its restore buttons.
struct EventCard: View {
    let event: CleanupEvent
    let records: [TrashRecord]
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(event.date.formatted(date: .abbreviated, time: .shortened)).font(.body.weight(.semibold)).padding(.horizontal, 12)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(event.issues.indices, id: \.self) { i in
                    Text(event.issues[i]).foregroundStyle(.secondary).padding(14)
                }
                ForEach(records) { record in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text((record.original as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(record.original)
                            Text(record.failure ?? (record.restored ? "Restored" : "Moved to Trash · " + AppModel.size(record.bytes)))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if record.available {
                            Button("Restore") { model.restore(record, event: event.id) }
                                .disabled(model.isCleaning || model.isScanning)
                                .accessibilityLabel("Restore \(record.original)")
                        } else if !record.restored && record.failure == nil {
                            Text("Unavailable in Trash").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    if record.id != records.last?.id { Divider().padding(.leading, 14) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }
}

/// A sheet: a finished cleanup must be seen whichever screen is open.
struct ResultsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Cleanup Results").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(model.cleanupReport ?? "").textSelection(.enabled)
                    if model.sharedBytes > 0 { ShareCardOffer(bytes: model.sharedBytes, copied: $model.cardCopied) }
                    if let problem = model.historyProblem { Text(problem).foregroundStyle(.orange) }
                    if let event = model.journal.events.first { EventCard(event: event, records: event.records, model: model) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("Done") { model.showingResults = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620, height: 465)
        .background(Color.purgeBackground)
    }
}

struct Trends: View {
    @ObservedObject var model: AppModel

    static func delta(_ current: UInt64, _ previous: UInt64) -> String {
        current >= previous ? "+" + AppModel.size(current - previous) : "−" + AppModel.size(previous - current)
    }

    var body: some View {
        let journal = model.journal
        if let latest = journal.scans.first {
            if latest.partial {
                Text("Some folders could not be scanned. Only scans missing the same folders are compared.")
                    .foregroundStyle(.orange)
            }
            if let prior = journal.baseline(days: 0) {
                section("Detected size") { ScanChart(scans: journal.comparable, height: 180) }
                let growing = latest.sizes.keys.filter { latest.sizes[$0]! > prior.sizes[$0, default: 0] }
                    .sorted { latest.sizes[$0]! - prior.sizes[$0, default: 0] > latest.sizes[$1]! - prior.sizes[$1, default: 0] }
                    .filter { model.matchesToolSearch($0) }
                section("Largest increases since previous scan") {
                    if growing.isEmpty {
                        Text(model.toolSearch.isEmpty ? "No increases detected." : "No matches.").foregroundStyle(.secondary)
                    }
                    ForEach(growing.prefix(10), id: \.self) { path in
                        HStack(spacing: 12) {
                            Text((path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle).help(path)
                            Spacer()
                            Text(Self.delta(latest.sizes[path]!, prior.sizes[path, default: 0])).monospacedDigit().fontWeight(.semibold)
                        }
                    }
                }
            } else { Text("Complete another scan of the same folders to compare usage.").foregroundStyle(.secondary) }
        } else {
            ToolMessage(icon: Tool.trends.icon, title: "No scans yet", text: "Finish a scan to see storage trends.")
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.body.weight(.semibold))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .card()
    }
}

struct ScanChart: View {
    let scans: [Snapshot]
    let height: CGFloat

    var body: some View {
        let dates = scans.map(\.date)
        let showTimes = (dates.max() ?? .now).timeIntervalSince(dates.min() ?? .now) < 2 * 86_400
        Chart(scans, id: \.date) { scan in
            AreaMark(x: .value("Scan", scan.date), y: .value("Size", scan.total))
                .foregroundStyle(LinearGradient(colors: [.purgeAccent.opacity(0.28), .purgeAccent.opacity(0)], startPoint: .top, endPoint: .bottom))
                .accessibilityHidden(true)
            LineMark(x: .value("Scan", scan.date), y: .value("Size", scan.total))
            PointMark(x: .value("Scan", scan.date), y: .value("Size", scan.total))
                .accessibilityLabel(scan.date.formatted())
                .accessibilityValue(AppModel.size(scan.total))
        }
        .foregroundStyle(Color.purgeAccent)
        .chartYScale(domain: .automatic(includesZero: true))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: showTimes ? .dateTime.hour().minute() : .dateTime.day().month(), collisionResolution: .greedy(minimumSpacing: 8))
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { mark in
                AxisGridLine()
                AxisValueLabel { if let bytes = mark.as(Double.self) { Text(AppModel.size(UInt64(max(bytes, 0)))) } }
            }
        }
        .frame(height: height)
    }
}
