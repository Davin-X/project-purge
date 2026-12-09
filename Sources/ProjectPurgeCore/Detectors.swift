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
public protocol ArtifactDetector: Sendable {
    func match(directoryName: String) -> DetectorMatch?
}

public struct DefaultDetector: ArtifactDetector, Sendable {
    public init() {}

    public func match(directoryName name: String) -> DetectorMatch? {
        if name.hasSuffix(".xcarchive") {
            return DetectorMatch(category: .xcodeArchive, evidence: "matched archive `\(name)`")
        }
        switch name {
        case "node_modules", "Pods", "target", "build", "dist",
             ".next", ".turbo", ".parcel-cache", ".nuxt":
            return DetectorMatch(category: .buildFolder, evidence: "matched folder name `\(name)`")
        case "DerivedData":
            return DetectorMatch(category: .xcodeCache, evidence: "matched folder name `\(name)`")
        default:
            return nil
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
        .init(pathSuffix: "/Library/Developer/CoreSimulator/Devices",
              category: .simulatorData, evidence: "configured simulator data root"),
        .init(pathSuffix: "/Library/Developer/Xcode/iOS DeviceSupport",
              category: .deviceSupport, evidence: "configured device support root"),
        .init(pathSuffix: "/Library/Developer/Xcode/DerivedData",
              category: .xcodeCache, evidence: "configured Xcode cache root"),
        .init(pathSuffix: "/Library/Containers/com.docker.docker",
              category: .containerData, evidence: "configured Docker data root"),
        .init(pathSuffix: "/Library/Group Containers/group.com.docker",
              category: .containerData, evidence: "configured Docker data root"),
        .init(pathSuffix: "/Library/Caches/org.swift.swiftpm",
              category: .packageCache, evidence: "configured package cache root"),
        .init(pathSuffix: "/Library/Caches/Yarn",
              category: .packageCache, evidence: "configured package cache root"),
        .init(pathSuffix: "/Library/pnpm/store",
              category: .packageCache, evidence: "configured package cache root"),
        .init(pathSuffix: "/.yarn/berry/cache",
              category: .packageCache, evidence: "configured package cache root"),
        .init(pathSuffix: "/go/pkg/mod/cache",
              category: .packageCache, evidence: "configured package cache root"),
        .init(pathSuffix: "/.gradle/caches",
              category: .packageCache, evidence: "configured package cache root"),
        .init(pathSuffix: "/.m2/repository",
              category: .packageCache, evidence: "configured Maven repository (plan-only)",
              isMoveable: false),
        .init(pathSuffix: "/.npm",
              category: .packageCache, evidence: "configured package cache root"),
        .init(pathSuffix: "/.cargo",
              category: .packageCache, evidence: "configured Cargo home (plan-only)",
              isMoveable: false),
        .init(pathSuffix: "/.cache",
              category: .packageCache, evidence: "configured cache root"),
    ]

    private static func provider(for url: URL) -> Provider? {
        let path = url.standardizedFileURL.path
        return providers.first { path.hasSuffix($0.pathSuffix) }
    }

    public static func match(for url: URL) -> DetectorMatch? {
        provider(for: url).map {
            DetectorMatch(category: $0.category, evidence: $0.evidence)
        }
    }

    /// False only for a configured provider root that must not be trashed
    /// (for example `~/.cargo`, which also holds `bin/` and credentials).
    public static func isMoveable(_ url: URL) -> Bool {
        provider(for: url)?.isMoveable ?? true
    }
}
