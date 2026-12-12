import Foundation

/// Thread-safe cancellation flag shared by the scanner and cleanup engine.
public final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

public struct ScanProgress: Sendable {
    public let directoriesVisited: Int
    public let entriesVisited: Int
    public let findings: Int
    public let currentPath: String

    public init(directoriesVisited: Int, entriesVisited: Int,
                findings: Int, currentPath: String) {
        self.directoriesVisited = directoriesVisited
        self.entriesVisited = entriesVisited
        self.findings = findings
        self.currentPath = currentPath
    }
}

public struct ScanConfiguration: Sendable {
    public static let defaultMaxDepth = 12
    public static let defaultMaxEntries = 5_000_000

    public let roots: [URL]
    /// True when the caller supplied `--root`. Missing default roots are
    /// optional; missing explicit roots are reported as issues.
    public let rootsAreExplicit: Bool
    public let maxDepth: Int
    public let maxEntries: Int
    public let progress: (@Sendable (ScanProgress) -> Void)?
    public let isCancelled: (@Sendable () -> Bool)?

    public init(roots: [URL], rootsAreExplicit: Bool,
                maxDepth: Int = ScanConfiguration.defaultMaxDepth,
                maxEntries: Int = ScanConfiguration.defaultMaxEntries,
                progress: (@Sendable (ScanProgress) -> Void)? = nil,
                isCancelled: (@Sendable () -> Bool)? = nil) {
        self.roots = roots
        self.rootsAreExplicit = rootsAreExplicit
        self.maxDepth = maxDepth
        self.maxEntries = maxEntries
        self.progress = progress
        self.isCancelled = isCancelled
    }

    /// Global developer caches. Project folders are opt-in via `--root`.
    public static func defaultRoots(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        [
            "Library/Developer/Xcode/DerivedData",
            "Library/Developer/Xcode/Archives",
            "Library/Developer/Xcode/iOS DeviceSupport",
            "Library/Developer/Xcode/watchOS DeviceSupport",
            "Library/Developer/Xcode/tvOS DeviceSupport",
            "Library/Developer/Xcode/visionOS DeviceSupport",
            "Library/Developer/CoreSimulator/Devices",
            ".ollama/models",
            ".kube/cache",
            "Library/Caches/com.apple.dt.Xcode",
            ".android/avd",
            "Library/Android/sdk",
            "Library/Containers/com.docker.docker",
            "Library/Group Containers/group.com.docker",
            "Library/Group Containers/HUAQ24HBR6.dev.orbstack",
            ".colima",
            ".lima",
            "Library/Caches/Homebrew",
            "Library/Caches/CocoaPods",
            "Library/Caches/pip",
            "Library/Caches/go-build",
            "Library/Caches/ms-playwright",
            ".bun/install/cache",
            ".gradle/wrapper/dists",
            ".pub-cache",
            ".rustup",
            "Library/pnpm/store",
            "Library/Caches/Yarn",
            "Library/Caches/org.swift.swiftpm",
            ".yarn/berry/cache",
            ".npm",
            ".cache",
            ".cargo",
            ".gradle/caches",
            ".m2/repository",
            "go/pkg/mod/cache",
            ".nuget/packages",
            "Library/Caches/com.anthropic.claudefordesktop",
            "Library/Caches/claude-cli-nodejs",
            "Library/Caches/ai.opencode.desktop",
            "Library/Caches/com.openai.codex",
            "Library/Caches/Codex",
            "Library/Logs",
            ".vscode/extensions",
            ".cursor/extensions",
        ].map { home.appendingPathComponent($0, isDirectory: true) }
    }
}
