import Combine
import SwiftUI

enum UpdateCheck: Equatable, Sendable {
    case current
    case available(String)
    case failed

    private static let api = URL(string: "https://api.github.com/repos/Davin-X/project-purge/releases/latest")!
    static let downloadPage = URL(string: "https://github.com/Davin-X/project-purge/releases/latest")!

    static func evaluate(_ data: Data, installed: String) -> UpdateCheck {
        struct Release: Decodable {
            let tag_name: String
            let draft: Bool?
            let prerelease: Bool?
        }
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              release.draft != true, release.prerelease != true else { return .failed }
        let tag = release.tag_name
        let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard latest.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil else { return .failed }
        return latest.compare(installed, options: .numeric) == .orderedDescending ? .available(latest) : .current
    }

    static func fetch(installed: String) async -> UpdateCheck {
        let request = URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return .failed }
        return evaluate(data, installed: installed)
    }
}

@MainActor
final class UpdateMonitor: ObservableObject {
    private let defaults: UserDefaults
    private let installed: String
    private let fetch: @Sendable (String) async -> UpdateCheck
    private static let day: TimeInterval = 86_400
    private var timer: AnyCancellable?
    private var request: Task<UpdateCheck, Never>?
    private var showingManualCheck = false
    @Published private(set) var available: String?
    @Published var automatic: Bool {
        didSet {
            defaults.set(automatic, forKey: "automaticUpdates")
            if !automatic {
                defaults.removeObject(forKey: "remindAt")
                if !showingManualCheck { request?.cancel() }
            }
            start()
        }
    }

    init(defaults: UserDefaults = .standard,
         installed: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
         fetch: @escaping @Sendable (String) async -> UpdateCheck = UpdateCheck.fetch) {
        self.defaults = defaults
        self.installed = installed
        self.fetch = fetch
        automatic = defaults.object(forKey: "automaticUpdates") as? Bool ?? true
    }

    // Keep scheduling alive when the main window is closed and the menu bar item remains.
    func start() {
        timer = nil
        refreshBadge(now: Date())
        guard automatic || defaults.object(forKey: "remindAt") != nil else { return }
        timer = Timer.publish(every: 60, tolerance: 5, on: .main, in: .common).autoconnect()
            .sink { [weak self] now in Task { await self?.checkIfDue(now: now) } }
        Task { await checkIfDue() }
    }

    func checkIfDue(now: Date = Date()) async {
        refreshBadge(now: now)
        guard automatic, request == nil else { return }
        if let last = defaults.object(forKey: "lastUpdateAttempt") as? Date,
           last <= now, now.timeIntervalSince(last) < Self.day { return }
        _ = await check(now: now)
    }

    // Manual checks bypass the schedule and skip preference, sharing an in-flight request.
    func check(now: Date = Date()) async -> UpdateCheck {
        if let request { return await request.value }
        defaults.set(now, forKey: "lastUpdateAttempt")
        let task = Task { [fetch, installed] in await fetch(installed) }
        request = task
        let result = await task.value
        request = nil
        guard !task.isCancelled else { return .failed }
        switch result {
        case .failed: break // Keep the last successful answer while offline.
        case .current:
            defaults.removeObject(forKey: "latestUpdate")
            defaults.removeObject(forKey: "remindAt")
        case .available(let version):
            if defaults.string(forKey: "latestUpdate") != version {
                defaults.removeObject(forKey: "remindAt")
            }
            defaults.set(version, forKey: "latestUpdate")
        }
        refreshBadge(now: now)
        return result
    }

    private func refreshBadge(now: Date) {
        let reminder = defaults.object(forKey: "remindAt") as? Date
        let version = defaults.string(forKey: "latestUpdate")
        let visible = (automatic || reminder != nil) && (reminder ?? .distantPast) <= now
            && version != defaults.string(forKey: "skippedUpdate")
            && version?.compare(installed, options: .numeric) == .orderedDescending
        let next = visible ? version : nil
        if available != next { available = next }
    }

    func skip(_ version: String) {
        defaults.set(version, forKey: "skippedUpdate")
        defaults.removeObject(forKey: "remindAt")
        refreshBadge(now: Date())
    }

    func remindLater(now: Date = Date()) {
        defaults.removeObject(forKey: "skippedUpdate")
        defaults.set(now.addingTimeInterval(Self.day), forKey: "remindAt")
        start()
    }

    func manualCheck() async {
        guard !showingManualCheck else { return }
        showingManualCheck = true
        defer { showingManualCheck = false }
        let result = await check()
        show(result)
    }

    func show(_ result: UpdateCheck) {
        let alert = NSAlert()
        switch result {
        case .current:
            alert.messageText = "Project Purge is up to date"
            alert.informativeText = "You have version \(installed)."
        case .available(let latest):
            alert.messageText = "Version \(latest) is available"
            alert.informativeText = "You have version \(installed). Download opens GitHub. Install the new copy manually, or get a reminder here in 24 hours."
            alert.addButton(withTitle: "Download")
            alert.addButton(withTitle: "Remind Me Later").keyEquivalent = "\u{1b}"
            alert.addButton(withTitle: "Skip Version")
        case .failed:
            alert.messageText = "Could not check for updates"
            alert.informativeText = "Check your internet connection and try again."
        }
        let response = alert.runModal()
        guard case .available(let version) = result else { return }
        switch response {
        case .alertFirstButtonReturn: NSWorkspace.shared.open(UpdateCheck.downloadPage)
        case .alertSecondButtonReturn: remindLater()
        case .alertThirdButtonReturn: skip(version)
        default: break
        }
    }
}

struct UpdatePreferences: View {
    @ObservedObject var updates: UpdateMonitor

    var body: some View {
        Section("Updates") {
            Toggle("Automatically check for updates", isOn: $updates.automatic)
            Text("Check GitHub once a day while the app runs. Updates appear in the sidebar. Downloads and installation are manual.")
                .font(.callout).foregroundStyle(.secondary)
            Button("Check for Updates…") { Task { await updates.manualCheck() } }
        }
    }
}

struct UpdateIndicator: View {
    @ObservedObject var updates: UpdateMonitor

    var body: some View {
        if let version = updates.available {
            Button { updates.show(.available(version)) } label: {
                Label("Update available", systemImage: "arrow.down.circle.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Color.purgeAccent)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.purgeAccent.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .help("Project Purge \(version) is available")
            .accessibilityLabel("Update available, version \(version)")
        }
    }
}
