import AppKit

/// Asks GitHub for the latest release, only when the user chooses the menu item.
enum UpdateCheck: Equatable {
    case current
    case available(String)
    case failed

    private static let api = URL(string: "https://api.github.com/repos/Davin-X/project-purge/releases/latest")!
    /// Fixed address, so nothing in the response decides what gets opened.
    private static let downloadPage = URL(string: "https://github.com/Davin-X/project-purge/releases/latest")!

    /// Compares a release response with the running version.
    static func evaluate(_ data: Data, installed: String) -> UpdateCheck {
        struct Release: Decodable { let tag_name: String }
        guard let tag = try? JSONDecoder().decode(Release.self, from: data).tag_name else { return .failed }
        let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return latest.compare(installed, options: .numeric) == .orderedDescending ? .available(latest) : .current
    }

    @MainActor
    static func showAlert() async {
        let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        var result = UpdateCheck.failed
        let request = URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        if let (data, response) = try? await URLSession.shared.data(for: request),
           (response as? HTTPURLResponse)?.statusCode == 200 {
            result = evaluate(data, installed: installed)
        }

        let alert = NSAlert()
        switch result {
        case .current:
            alert.messageText = "Project Purge is up to date"
            alert.informativeText = "You have version \(installed)."
        case .available(let latest):
            alert.messageText = "Version \(latest) is available"
            alert.informativeText = "You have version \(installed). Download the new installer, quit Project Purge, then drag the new copy to Applications."
            alert.addButton(withTitle: "Download")
            alert.addButton(withTitle: "Later")
        case .failed:
            alert.messageText = "Could not check for updates"
            alert.informativeText = "Check your internet connection and try again."
        }
        if alert.runModal() == .alertFirstButtonReturn, case .available = result {
            NSWorkspace.shared.open(downloadPage)
        }
    }
}
