import Foundation

public struct Activity {
    public var active = Set<FindingIdentity>()
    public var unknown = false

    public func changes(in items: [PurgeItem], acknowledged: Set<FindingIdentity>, unknown wasUnknown: Bool) -> [ScanIssue] {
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
    public var recommended = Set<FindingIdentity>()

    public static func assess(_ items: [PurgeItem], blocked: [FindingIdentity: String], cancelled: CancellationFlag,
                              ignoring: Set<Int32> = []) -> Self {
        guard !cancelled.isCancelled else { return Self() }
        return assess(items, blocked: blocked, cancelled: cancelled, paths: workingDirectories(ignoring: ignoring))
    }

    public static func assess(_ items: [PurgeItem], blocked: [FindingIdentity: String],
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
    private static func workingDirectories(ignoring: Set<Int32>) -> [String]? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-nP", "-b", "-d", "cwd", "-Fn"]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let paths = Self.directories(in: String(decoding: data, as: UTF8.self), ignoring: ignoring)
        return paths.isEmpty ? nil : paths
    }

    /// Parses `lsof -Fn`: a `p<pid>` line, then that process's `n<path>` lines.
    static func directories(in output: String, ignoring: Set<Int32>) -> [String] {
        var skip = false
        return output.split(separator: "\n").compactMap { line in
            if line.hasPrefix("p") { skip = Int32(line.dropFirst()).map(ignoring.contains) ?? false }
            // lsof says /private/tmp where findings say /tmp; compare one form.
            return !skip && line.hasPrefix("n/") ? (String(line.dropFirst()) as NSString).resolvingSymlinksInPath : nil
        }
    }
}
