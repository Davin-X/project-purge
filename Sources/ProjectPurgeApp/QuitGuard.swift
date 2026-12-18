import AppKit

/// Holds a quit until the running cleanup has saved its history, then quits.
final class QuitGuard: NSObject, NSApplicationDelegate {
    @MainActor private static var cleaning = false
    @MainActor private static var quitRequested = false

    @MainActor static func cancelQuit() { quitRequested = false }

    @MainActor static func cleaningChanged(_ value: Bool) {
        cleaning = value
        if !value && quitRequested { NSApp.terminate(nil) }
    }

    @MainActor func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Self.cleaning else { return .terminateNow }
        Self.quitRequested = true
        return .terminateCancel
    }
}
