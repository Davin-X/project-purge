import Foundation
import SQLite3

/// One project's saved Claude Code or Codex conversations. Review only.
public struct AgentSessionGroup: Identifiable, Codable, Sendable {
    public let agent: String
    public let name: String
    /// Nil when the agent's own records do not say which project it was.
    public let projectPath: String?
    /// The project folder is not there now: deleted, renamed, or on an unmounted disk.
    public let projectMissing: Bool
    /// The largest session file or folder, to show in Finder.
    public let revealPath: String
    public let sessionCount: Int
    public let sizeBytes: UInt64
    public let lastUsed: Date?

    public var id: String { agent + "\n" + (projectPath ?? name) }

    public var size: String {
        ByteCountFormatter.string(fromByteCount: Int64(sizeBytes), countStyle: .file)
    }

    public var summary: String {
        let used = lastUsed.map {
            "last used " + RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date())
        } ?? "age unknown"
        return "\(agent) · \(sessionCount) session\(sessionCount == 1 ? "" : "s") · \(used)"
            + (projectMissing ? " · project folder not found" : "")
    }
}

public struct AgentSessionsResult: Codable, Sendable {
    public let groups: [AgentSessionGroup]
    public let issues: [ScanIssue]

    public var size: String {
        ByteCountFormatter.string(fromByteCount: Int64(groups.reduce(0) { $0 + $1.sizeBytes }), countStyle: .file)
    }
}

public enum AgentSessions {
    private struct Entry {
        let agent: String
        let session: String
        let project: String?
        let fallbackName: String
        let url: URL
        let bytes: UInt64
        let modified: Date?
    }

    public static func scan(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> AgentSessionsResult {
        var issues: [ScanIssue] = []
        var seenHardLinks = Set<FileKey>()

        func entry(_ agent: String, _ session: String, _ project: String?, _ fallback: String, _ url: URL) -> Entry {
            let limit = ScanConfiguration.defaultMaxEntries
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            return Entry(
                agent: agent, session: session, project: project, fallbackName: fallback, url: url,
                bytes: MeasurementEngine.measure(url, maxEntries: limit, seenHardLinks: &seenHardLinks,
                                                 issues: &issues).allocatedBytes,
                modified: values?.isDirectory == true
                    ? FileAge.newestModification(in: url, maxEntries: limit, isCancelled: nil)
                    : values?.contentModificationDate
            )
        }

        var entries: [Entry] = []
        for folder in children(of: home.appendingPathComponent(".claude/projects"), issues: &issues)
            where isRealDirectory(folder) {
            // `<session ID>.jsonl` and the folder `<session ID>`, not `memory` notes or marker files.
            let sessions = children(of: folder, issues: &issues).compactMap { url -> (String, URL)? in
                let name = url.lastPathComponent
                return sessionID(name.hasSuffix(".jsonl") ? name.dropLast(6) : name[...]).map { ($0, url) }
            }
            let project = sessions.lazy.filter { $0.1.pathExtension == "jsonl" }
                .compactMap { workingDirectory(in: $0.1) }.first
            entries += sessions.map { entry("Claude", $0.0, project, folder.lastPathComponent, $0.1) }
        }

        let codex = home.appendingPathComponent(".codex")
        let projects = codexProjects(in: codex)
        for root in ["sessions", "archived_sessions"] {
            var pending = [codex.appendingPathComponent(root)]
            while let folder = pending.popLast() {
                for url in children(of: folder, issues: &issues) {
                    if isRealDirectory(url) { pending.append(url); continue }
                    // rollout-<date>-<session ID>.jsonl, or .jsonl.zst once Codex compresses it.
                    let name = url.lastPathComponent
                    guard name.hasPrefix("rollout-"), let end = name.range(of: ".jsonl")?.lowerBound,
                          let id = sessionID(name[..<end].suffix(36)) else { continue }
                    let project = projects[id] ?? (url.pathExtension == "jsonl" ? workingDirectory(in: url) : nil)
                    entries.append(entry("Codex", id, project, "Unknown project", url))
                }
            }
        }

        let groups = Dictionary(grouping: entries) { [$0.agent, $0.project ?? $0.fallbackName] }.values.map { group in
            let first = group[0]
            return AgentSessionGroup(
                agent: first.agent,
                name: first.project.map { URL(fileURLWithPath: $0).lastPathComponent } ?? first.fallbackName,
                projectPath: first.project,
                projectMissing: first.project.map { !FileManager.default.fileExists(atPath: $0) } ?? false,
                revealPath: (group.max { $0.bytes < $1.bytes } ?? first).url.path,
                sessionCount: Set(group.map(\.session)).count,
                sizeBytes: group.reduce(0) { $0 + $1.bytes },
                lastUsed: group.compactMap(\.modified).max()
            )
        }
        return AgentSessionsResult(
            groups: groups.sorted { $0.sizeBytes != $1.sizeBytes ? $0.sizeBytes > $1.sizeBytes : $0.id < $1.id },
            issues: issues
        )
    }

    private static func sessionID(_ text: Substring) -> String? {
        UUID(uuidString: String(text))?.uuidString
    }

    private static func isRealDirectory(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink != true
    }

    /// A missing folder means the agent is not used here, which is not an issue.
    private static func children(of folder: URL, issues: inout [ScanIssue]) -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            issues.append(ScanIssue(path: folder.path,
                                    message: "Could not read directory: \(error.localizedDescription)"))
            return []
        }
    }

    /// The first `cwd` in a transcript: top level for Claude, inside `payload` for Codex.
    private static func workingDirectory(in transcript: URL) -> String? {
        guard let file = try? FileHandle(forReadingFrom: transcript) else { return nil }
        defer { try? file.close() }
        // shortcut: reads the first 256 KB only, raise it if a longer preamble hides the folder.
        guard let head = try? file.read(upToCount: 262_144) else { return nil }
        for line in head.split(separator: UInt8(ascii: "\n")) {
            guard let record = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            let cwd = record["cwd"] ?? (record["payload"] as? [String: Any])?["cwd"]
            if let cwd = cwd as? String, cwd.hasPrefix("/") { return cwd }
        }
        return nil
    }

    /// Session ID to project folder, from Codex's own index. Compressed transcripts
    /// cannot be read without a zstd library, and most of them are compressed.
    private static func codexProjects(in codex: URL) -> [String: String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: codex, includingPropertiesForKeys: nil)) ?? []
        // Codex bumps the number when the format changes, so the highest one is current.
        func version(_ url: URL) -> Int? {
            let name = url.lastPathComponent
            guard name.hasPrefix("state_"), name.hasSuffix(".sqlite") else { return nil }
            return Int(name.dropFirst(6).dropLast(7))
        }
        guard let index = files.filter({ version($0) != nil }).max(by: { version($0)! < version($1)! })
        else { return [:] }

        // shortcut: `immutable` never locks or writes beside Codex's live database, but skips
        // changes Codex has not merged yet. Those sessions fall back to their transcript.
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(index.absoluteString + "?immutable=1", &database,
                              SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { return [:] }
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        guard sqlite3_prepare_v2(database, "SELECT id, cwd FROM threads", -1, &query, nil) == SQLITE_OK
        else { return [:] }
        var projects: [String: String] = [:]
        while sqlite3_step(query) == SQLITE_ROW {
            guard let id = sqlite3_column_text(query, 0), let cwd = sqlite3_column_text(query, 1),
                  let key = sessionID(Substring(String(cString: id))) else { continue }
            let path = String(cString: cwd)
            if path.hasPrefix("/") { projects[key] = path }
        }
        return projects
    }
}
