import Foundation
import ProjectPurgeCore

struct Activity {
    var active = Set<FindingIdentity>()
    var unknown = false

    func changes(in items: [PurgeItem], acknowledged: Set<FindingIdentity>, unknown wasUnknown: Bool) -> [ScanIssue] {
        items.compactMap { item in
            guard item.category == .buildFolder else { return nil }
            if unknown && !wasUnknown {
                return ScanIssue(path: item.path, message: "Activity could no longer be checked. Review the new scan.")
            }
            if active.contains(item.id) && !acknowledged.contains(item.id) {
                return ScanIssue(path: item.path, message: "This project became active. Review the new scan.")
            }
            return nil
        }
    }
    var recommended = Set<FindingIdentity>()

    static func assess(_ items: [PurgeItem], blocked: [FindingIdentity: String], cancelled: CancellationFlag) -> Self {
        guard !cancelled.isCancelled else { return Self() }
        return assess(items, blocked: blocked, cancelled: cancelled, paths: workingDirectories())
    }

    static func assess(_ items: [PurgeItem], blocked: [FindingIdentity: String],
                       cancelled: CancellationFlag, paths: [String]?) -> Self {
        var result = Self(unknown: paths == nil)
        for item in items where blocked[item.id] == nil {
            if cancelled.isCancelled { break }
            if item.category == .oldExtension { result.recommended.insert(item.id) }
            guard item.category == .buildFolder, let paths else { continue }
            let root = item.project?.root ?? (item.path as NSString).deletingLastPathComponent
            if paths.contains(where: { $0 == root || $0.hasPrefix(root + "/") }) {
                result.active.insert(item.id)
            } else if item.isOlderThan(days: 90), ["node_modules", "Pods"].contains(item.name) {
                let manifest = item.name == "Pods" ? "Podfile.lock" : "package.json"
                let holder = URL(fileURLWithPath: item.path).deletingLastPathComponent()
                if FileManager.default.fileExists(atPath: holder.appendingPathComponent(manifest).path) {
                    result.recommended.insert(item.id)
                }
            }
        }
        return result
    }

    // Best effort. Read only working directories, never arguments or environment variables.
    private static func workingDirectories() -> [String]? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-nP", "-b", "-d", "cwd", "-Fn"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let paths = String(decoding: data, as: UTF8.self).split(separator: "\n")
            .filter { $0.hasPrefix("n/") }.map { String($0.dropFirst()) }
        return paths.isEmpty ? nil : paths
    }
}

extension PurgeItem {
    var rowTitle: String {
        switch category {
        case .oldExtension:
            let suffixes = ["-darwin-arm64", "-darwin-x64", "-universal"]
            let short = suffixes.first(where: name.hasSuffix).map { String(name.dropLast($0.count)) } ?? name
            if let range = short.range(of: #"-[0-9]+\.[0-9]+\.[0-9]+"#, options: [.regularExpression, .backwards]) {
                return String(short[..<range.lowerBound]) + "  " + short[range.lowerBound...].dropFirst()
            }
            return short
        case .packageCache, .appCache, .xcodeCache, .containerData, .deviceSupport, .simulatorData:
            return evidence.isEmpty ? name : evidence
        default: return name
        }
    }

    var recoveryHint: String {
        switch name {
        case "node_modules": "Reinstall dependencies with the project’s package manager."
        case "Pods": "Run pod install in the project to reinstall dependencies."
        case "venv", ".venv": "Recreate the environment and reinstall its packages. Local changes may be lost."
        default:
            switch category {
            case .buildFolder: "Check for local work before moving. Generated output usually returns on the next build."
            case .packageCache, .appCache: "Tools may need to download cached files again."
            case .xcodeCache: "Xcode rebuilds derived data on the next build."
            default: "Inspect the contents in Finder before making changes."
            }
        }
    }
}
