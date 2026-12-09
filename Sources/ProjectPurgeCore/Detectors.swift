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

/// Maps a configured root to a cache bucket category, if it is one.
public enum CacheProviders {
    public static func category(for url: URL) -> PurgeCategory? {
        let path = url.standardizedFileURL.path
        if path.hasSuffix("/DerivedData") { return .xcodeCache }
        if path.hasSuffix("/.npm") || path.hasSuffix("/.cache")
            || path.hasSuffix("/.cargo") || path.hasSuffix("/go/pkg/mod/cache") {
            return .packageCache
        }
        return nil
    }
}
