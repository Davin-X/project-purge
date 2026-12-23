import SwiftUI
import ProjectPurgeCore

final class HoverState: ObservableObject { @Published var active = false }
final class KeyMonitor: ObservableObject { var monitor: Any? }

enum Tool: String, Identifiable {
    case history = "Cleanup History"
    case trends = "Storage Trends"
    case sessions = "Agent Sessions"
    case shelf = "Version Shelf"
    case protected = "Protected Folders"
    case results = "Cleanup Results"
    var id: Self { self }
    var icon: String {
        switch self {
        case .history, .results: "clock.arrow.circlepath"
        case .trends: "chart.bar"
        case .sessions: "text.bubble"
        case .shelf: "square.stack.3d.up"
        case .protected: "lock"
        }
    }
}

extension AppModel {
    func open(_ target: Tool) {
        if target == .history || target == .trends {
            // Open the window even when unreadable: the Clear button is in it.
            do { journal = try Journal.load() } catch { journal = Journal(); showError(error) }
        }
        tool = target
        if target == .sessions, !loadingSessions {
            loadingSessions = true
            Task {
                sessions = await Task.detached { AgentSessions.scan() }.value
                loadingSessions = false
            }
        }
        guard target == .shelf, !loadingShelf else { return }
        loadingShelf = true
        Task {
            shelf = await Task.detached { VersionShelf.scan() }.value
            loadingShelf = false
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

struct ToolView: View {
    let tool: Tool
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(tool.rawValue, systemImage: tool.icon).font(.title2.bold())
            List {
                switch tool {
                case .protected: ProtectedList(model: model)
                case .trends: Trends(journal: model.journal)
                case .sessions:
                    if model.loadingSessions { ProgressView("Checking Claude and Codex sessions…") }
                    else if let sessions = model.sessions {
                        if sessions.groups.isEmpty { Text("No Claude or Codex sessions found.") }
                        else {
                            Text("\(sessions.size) of saved conversations. Review only: Project Purge does not move or delete them.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        ForEach(sessions.groups) { group in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(group.name).bold()
                                    Text(group.summary)
                                    if let path = group.projectPath { Text(path).font(.caption).textSelection(.enabled) }
                                }
                                Spacer()
                                Text(group.size)
                                Button("Reveal Largest") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: group.revealPath)]) }
                                    .accessibilityLabel("Reveal largest \(group.agent) session for \(group.name)")
                            }
                        }
                        ForEach(sessions.issues.indices, id: \.self) { i in
                            Text(AppModel.plainNote(sessions.issues[i])).foregroundStyle(.secondary)
                        }
                    }
                case .shelf:
                    if model.loadingShelf { ProgressView("Checking apps and downloads…") }
                    else if let shelf = model.shelf {
                        if shelf.candidates.isEmpty { Text("No older versions found.") }
                        ForEach(shelf.candidates) { item in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(item.name).bold()
                                    Text(item.reason)
                                    Text(item.path).font(.caption).textSelection(.enabled)
                                }
                                Spacer()
                                Text(item.size)
                                Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }
                            }
                        }
                        ForEach(shelf.issues.indices, id: \.self) { i in
                            Text(AppModel.plainNote(shelf.issues[i])).foregroundStyle(.secondary)
                        }
                    }
                case .history, .results:
                    if tool == .results {
                        Text(model.cleanupReport ?? "").textSelection(.enabled)
                        if model.sharedBytes > 0 { ShareCardOffer(bytes: model.sharedBytes, copied: $model.cardCopied) }
                    }
                    if let problem = model.historyProblem { Text(problem).foregroundStyle(.orange) }
                    if model.journal.events.isEmpty { Text("No cleanup history yet.") }
                    ForEach(model.journal.events.prefix(tool == .results ? 1 : 20)) { event in
                        Section(event.date.formatted()) {
                            ForEach(event.issues.indices, id: \.self) { i in Text(event.issues[i]) }
                            ForEach(event.records) { record in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(record.original).textSelection(.enabled)
                                        Text(record.failure ?? (record.restored ? "Restored" : "Moved to Trash · " + AppModel.size(record.bytes)))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if record.available {
                                        Button("Restore") { model.restore(record, event: event.id) }
                                            .disabled(model.isCleaning || model.isScanning)
                                    } else if !record.restored && record.failure == nil {
                                        Text("Unavailable in Trash").font(.callout).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            HStack {
                if tool == .history || tool == .trends {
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
                }
                Spacer()
                Button("Done") { model.tool = nil }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 620, height: 465)
    }
}

struct Trends: View {
    let journal: Journal
    func delta(_ current: UInt64, _ previous: UInt64) -> String {
        current >= previous ? "+" + AppModel.size(current - previous) : "−" + AppModel.size(previous - current)
    }
    var body: some View {
        if let latest = journal.scans.first {
            Text("Detected on \(latest.date.formatted()) · \(AppModel.size(latest.total))").bold()
            if latest.partial {
                Text("Some folders could not be scanned. Only scans missing the same folders are compared.")
                    .foregroundStyle(.orange)
            } else { Text("Estimates include review-only data.").font(.callout) }
            ForEach([0, 7, 30], id: \.self) { days in
                if let prior = journal.baseline(days: days) {
                    LabeledContent(days == 0 ? "Since previous complete scan" : "Since \(prior.date.formatted(date: .abbreviated, time: .omitted))",
                                   value: delta(latest.total, prior.total))
                }
            }
            if let prior = journal.baseline(days: 0) {
                let growing = latest.sizes.keys.filter { latest.sizes[$0]! > prior.sizes[$0, default: 0] }
                    .sorted { latest.sizes[$0]! - prior.sizes[$0, default: 0] > latest.sizes[$1]! - prior.sizes[$1, default: 0] }
                Section("Largest increases since previous complete scan") {
                    if growing.isEmpty { Text("No increases detected.") }
                    ForEach(growing.prefix(10), id: \.self) { path in
                        LabeledContent(path, value: delta(latest.sizes[path]!, prior.sizes[path, default: 0]))
                    }
                }
            } else { Text("Complete another scan of the same folders to compare usage.") }
        } else { Text("Finish a scan to see storage trends.") }
    }
}
