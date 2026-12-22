import Foundation

public struct DetectorMatch: Sendable {
    public let category: PurgeCategory
    public let evidence: String

    public init(category: PurgeCategory, evidence: String) {
        self.category = category
        self.evidence = evidence
    }
}

/// Pure name-based rule. No filesystem access.
public struct DefaultDetector: Sendable {
    public init() {}

    public func match(directoryName name: String) -> DetectorMatch? {
        if name.hasSuffix(".xcarchive") {
            return DetectorMatch(category: .xcodeArchive, evidence: "matched archive `\(name)`")
        }
        switch name {
        case ".vite", ".svelte-kit", ".webpack", ".dart_tool", "__pycache__", ".pytest_cache",
             ".mypy_cache", ".ruff_cache", ".terraform", ".angular":
            return DetectorMatch(category: .buildFolder, evidence: "Possible generated data, review before removing")
        case "node_modules", "Pods", "target", "build", "dist",
             ".next", ".turbo", ".parcel-cache", ".nuxt",
             ".build", ".gradle", ".venv", "venv":
            return DetectorMatch(category: .buildFolder, evidence: "matched folder name `\(name)`")
        case "DerivedData":
            return DetectorMatch(category: .xcodeCache, evidence: "matched folder name `\(name)`")
        default:
            return nil
        }
    }
}

/// Some folder names are ordinary or hold things you cannot rebuild, so they
/// only count as disposable when a matching project file sits beside them.
// shortcut: fixed marker list, other layouts (e.g. Xcode `build/`) stay plan-only until added.
enum ProjectMarkers {
    private static let gradle = [
        "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts",
    ]
    private static let python = [
        "requirements.txt", "pyproject.toml", "setup.py", "setup.cfg", "Pipfile",
    ]
    private static let general = gradle + [
        "package.json", "Cargo.toml", "pom.xml", "build.sbt", "pyproject.toml",
        "setup.py", "setup.cfg", "pubspec.yaml", "CMakeLists.txt",
    ]
    private static let markers: [String: [String]] = [
        "build": general, "dist": general, "target": general,
        ".build": ["Package.swift"], ".gradle": gradle,
        ".venv": python, "venv": python,
        "node_modules": ["package.json"], "Pods": ["Podfile"],
    ]

    static func outputBlock(_ path: String) -> String? {
        let folder = URL(fileURLWithPath: path)
        let evidence: [String]
        switch folder.lastPathComponent {
        case "target": evidence = [".rustc_info.json", "maven-status", "streams"]
        case "build": evidence = ["CMakeCache.txt", "build.ninja", "intermediates", "classes"]
        case "dist": evidence = [".vite/manifest.json", "manifest.webmanifest"]
        case ".vite", ".svelte-kit", ".webpack", ".dart_tool", "__pycache__", ".pytest_cache",
             ".mypy_cache", ".ruff_cache", ".terraform", ".angular":
            return "Additional project data is review only"
        default: return nil
        }
        guard evidence.contains(where: { name in
            let marker = folder.appendingPathComponent(name)
            return marker.resolvingSymlinksInPath().path == marker.path &&
                FileManager.default.fileExists(atPath: marker.path)
        }) else { return "No recognized generated output inside this folder, plan-only" }
        return nil
    }

    static func isMissing(for path: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard let files = markers[url.lastPathComponent] else { return false }
        let parent = url.deletingLastPathComponent()
        // The home folder is not a project: `~/.gradle` holds credentials and settings.
        if parent.resolvingSymlinksInPath().path == home.resolvingSymlinksInPath().path { return true }
        return !files.contains {
            FileManager.default.fileExists(atPath: parent.appendingPathComponent($0).path)
        }
    }
}

/// Maps a configured root to the single finding bucket it represents, if any.
public enum RootProviders {
    private struct Provider {
        let pathSuffix: String
        let category: PurgeCategory
        let evidence: String
        /// False for roots that hold toolchain binaries or credentials, not
        /// disposable caches. Those stay plan-only.
        let isMoveable: Bool

        init(pathSuffix: String, category: PurgeCategory, evidence: String,
             isMoveable: Bool = true) {
            self.pathSuffix = pathSuffix
            self.category = category
            self.evidence = evidence
            self.isMoveable = isMoveable
        }
    }

    // Longest suffixes first so a nested cache path is not shadowed.
    private static let providers: [Provider] = [
        .init(pathSuffix: "/.cache/huggingface", category: .appCache, evidence: "Hugging Face models", isMoveable: false),
        .init(pathSuffix: "/.ollama/models", category: .appCache, evidence: "Ollama models", isMoveable: false),
        .init(pathSuffix: "/.kube/cache", category: .appCache, evidence: "Kubernetes cache", isMoveable: false),
        .init(pathSuffix: "/Library/Caches/com.apple.dt.Xcode", category: .xcodeCache, evidence: "Xcode application cache", isMoveable: false),
        .init(pathSuffix: "/Library/Group Containers/HUAQ24HBR6.dev.orbstack",
              category: .containerData, evidence: "OrbStack data"),
        .init(pathSuffix: "/Library/Developer/Xcode/visionOS DeviceSupport",
              category: .deviceSupport, evidence: "visionOS device support"),
        .init(pathSuffix: "/Library/Developer/Xcode/watchOS DeviceSupport",
              category: .deviceSupport, evidence: "watchOS device support"),
        .init(pathSuffix: "/Library/Developer/Xcode/tvOS DeviceSupport",
              category: .deviceSupport, evidence: "tvOS device support"),
        .init(pathSuffix: "/Library/Caches/ms-playwright",
              category: .packageCache, evidence: "Playwright browsers"),
        .init(pathSuffix: "/Library/Caches/CocoaPods",
              category: .packageCache, evidence: "CocoaPods cache"),
        .init(pathSuffix: "/Library/Caches/Homebrew",
              category: .packageCache, evidence: "Homebrew downloads"),
        .init(pathSuffix: "/Library/Caches/go-build",
              category: .packageCache, evidence: "Go build cache"),
        .init(pathSuffix: "/Library/Caches/pip",
              category: .packageCache, evidence: "pip cache"),
        .init(pathSuffix: "/Library/Android/sdk",
              category: .packageCache, evidence: "Android SDK",
              isMoveable: false),
        .init(pathSuffix: "/.gradle/wrapper/dists",
              category: .packageCache, evidence: "Gradle downloads"),
        .init(pathSuffix: "/.bun/install/cache",
              category: .packageCache, evidence: "Bun cache"),
        .init(pathSuffix: "/.android/avd",
              category: .simulatorData, evidence: "Android emulators"),
        .init(pathSuffix: "/.pub-cache",
              category: .packageCache, evidence: "Dart and Flutter packages",
              isMoveable: false),
        .init(pathSuffix: "/.rustup",
              category: .packageCache, evidence: "Rust toolchains",
              isMoveable: false),
        .init(pathSuffix: "/.colima",
              category: .containerData, evidence: "Colima data"),
        .init(pathSuffix: "/.lima",
              category: .containerData, evidence: "Lima data"),
        .init(pathSuffix: "/Library/Developer/CoreSimulator/Devices",
              category: .simulatorData, evidence: "Simulator devices"),
        .init(pathSuffix: "/Library/Developer/Xcode/iOS DeviceSupport",
              category: .deviceSupport, evidence: "iOS device support"),
        .init(pathSuffix: "/Library/Developer/Xcode/DerivedData",
              category: .xcodeCache, evidence: "Xcode DerivedData"),
        .init(pathSuffix: "/Library/Containers/com.docker.docker",
              category: .containerData, evidence: "Docker data"),
        .init(pathSuffix: "/Library/Group Containers/group.com.docker",
              category: .containerData, evidence: "Docker data"),
        .init(pathSuffix: "/Library/Caches/org.swift.swiftpm",
              category: .packageCache, evidence: "SwiftPM cache"),
        .init(pathSuffix: "/Library/Caches/Yarn",
              category: .packageCache, evidence: "Yarn cache"),
        .init(pathSuffix: "/Library/pnpm/store",
              category: .packageCache, evidence: "pnpm store"),
        .init(pathSuffix: "/.yarn/berry/cache",
              category: .packageCache, evidence: "Yarn Berry cache"),
        .init(pathSuffix: "/go/pkg/mod/cache",
              category: .packageCache, evidence: "Go module cache"),
        .init(pathSuffix: "/.gradle/caches",
              category: .packageCache, evidence: "Gradle cache"),
        .init(pathSuffix: "/.m2/repository",
              category: .packageCache, evidence: "Maven repository",
              isMoveable: false),
        .init(pathSuffix: "/Library/Caches/com.anthropic.claudefordesktop",
              category: .appCache, evidence: "Claude app cache"),
        .init(pathSuffix: "/Library/Caches/claude-cli-nodejs",
              category: .appCache, evidence: "Claude Code cache"),
        .init(pathSuffix: "/Library/Caches/ai.opencode.desktop",
              category: .appCache, evidence: "OpenCode cache"),
        .init(pathSuffix: "/Library/Caches/com.openai.codex",
              category: .appCache, evidence: "Codex app cache"),
        .init(pathSuffix: "/Library/Caches/Codex",
              category: .appCache, evidence: "Codex cache"),
        .init(pathSuffix: "/Library/Logs",
              category: .appCache, evidence: "App logs", isMoveable: false),
        .init(pathSuffix: "/.nuget/packages",
              category: .packageCache, evidence: "NuGet packages"),
        .init(pathSuffix: "/.npm",
              category: .packageCache, evidence: "npm cache"),
        .init(pathSuffix: "/.cargo",
              category: .packageCache, evidence: "Cargo home",
              isMoveable: false),
        .init(pathSuffix: "/.cache",
              category: .packageCache, evidence: "User cache folder",
              isMoveable: false),
    ]

    private static func provider(for url: URL) -> Provider? {
        let path = url.standardizedFileURL.path
        return providers.first { path.hasSuffix($0.pathSuffix) }
    }

    public static func match(for url: URL) -> DetectorMatch? {
        guard let provider = provider(for: url) else { return nil }
        if provider.pathSuffix == "/.cache",
           FileManager.default.fileExists(atPath: url.appendingPathComponent("huggingface/hub").path) {
            return DetectorMatch(category: provider.category, evidence: "User cache including Hugging Face models")
        }
        return DetectorMatch(category: provider.category, evidence: provider.evidence)
    }

    /// False only for a configured provider root that must not be trashed
    /// (for example `~/.cargo`, which also holds `bin/` and credentials).
    public static func isMoveable(_ url: URL) -> Bool {
        provider(for: url)?.isMoveable ?? true
    }
}
