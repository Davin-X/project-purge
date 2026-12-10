import AppKit

/// The app is built from a local clone, so "is there an update" means
/// "does GitHub's main have commits this build lacks". Uses the user's own git login.
enum UpdateCheck: Equatable {
    case current
    case behind(Int)
    case failed

    /// `source` and `commit` are written into Info.plist by scripts/build-app.sh.
    static func run(source: String, commit: String) -> UpdateCheck {
        guard git(["fetch", "--quiet", "origin", "main"], in: source) != nil,
              let output = git(["rev-list", "--count", "\(commit)..FETCH_HEAD"], in: source),
              let count = Int(output) else { return .failed }
        return count == 0 ? .current : .behind(count)
    }

    private static func git(_ arguments: [String], in folder: String) -> String? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        // Give up on a stalled connection or a password prompt instead of waiting forever.
        process.arguments = ["-C", folder, "-c", "http.lowSpeedLimit=1000", "-c", "http.lowSpeedTime=20"] + arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["GIT_TERMINAL_PROMPT": "0"]) { _, new in new }
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @MainActor
    static func showAlert() async {
        let source = Bundle.main.object(forInfoDictionaryKey: "SourceFolder") as? String ?? ""
        let commit = Bundle.main.object(forInfoDictionaryKey: "SourceCommit") as? String ?? ""
        let result = source.isEmpty || commit.isEmpty
            ? .failed
            : await Task.detached { run(source: source, commit: commit) }.value
        let command = "cd '\(source.replacingOccurrences(of: "'", with: "'\\''"))' && ./scripts/update-app.sh"

        let alert = NSAlert()
        switch result {
        case .current:
            alert.messageText = "Project Purge is up to date"
        case .behind(let count):
            alert.messageText = "An update is available"
            alert.informativeText = "\(count) new \(count == 1 ? "change" : "changes"). Quit Project Purge, then run this in Terminal:\n\n\(command)"
            alert.addButton(withTitle: "Copy Command")
            alert.addButton(withTitle: "Later")
        case .failed:
            alert.messageText = "Could not check for updates"
            alert.informativeText = "Check your internet connection and that the folder the app was built from is still there. A copy built with scripts/build-app.sh is needed."
        }
        if alert.runModal() == .alertFirstButtonReturn, case .behind = result {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
        }
    }
}
