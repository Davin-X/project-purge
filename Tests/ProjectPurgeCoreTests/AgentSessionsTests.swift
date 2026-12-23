import Foundation
import SQLite3
import XCTest
@testable import ProjectPurgeCore

final class AgentSessionsTests: XCTestCase {
    func testGroupsSessionsByProjectAndLeavesNotesOut() throws {
        let home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("project-purge-sessions-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        func write(_ path: String, _ text: String) throws {
            let url = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let ids = (0..<4).map { _ in UUID().uuidString.lowercased() }

        // Claude: a transcript and its folder are one session; memory is not a session.
        try write(".claude/projects/-gone-app/\(ids[0]).jsonl", "{\"type\":\"x\"}\n{\"cwd\":\"/gone/app\"}\n")
        try write(".claude/projects/-gone-app/\(ids[0])/subagents/a.jsonl", "{}")
        try write(".claude/projects/-gone-app/memory/MEMORY.md", String(repeating: "x", count: 100_000))
        try write(".claude/projects/-only-notes/\(ids[0]).desktop-released.json", "{}")
        try write(".claude/projects/-only-notes/memory/MEMORY.md", "x")

        // Codex: compressed sessions need the index; newer ones say it themselves.
        try write(".codex/sessions/2026/01/02/rollout-2026-01-02T00-00-00-\(ids[1]).jsonl.zst", "z")
        try write(".codex/sessions/2026/02/03/rollout-2026-02-03T00-00-00-\(ids[2]).jsonl",
                  "{\"type\":\"session_meta\",\"payload\":{\"cwd\":\"\(home.path)\"}}\n")
        try write(".codex/archived_sessions/rollout-2026-01-01T00-00-00-\(ids[3]).jsonl.zst", "z")
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(home.appendingPathComponent(".codex/state_10.sqlite").path, &database), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(database, """
            CREATE TABLE threads (id TEXT, cwd TEXT);
            INSERT INTO threads VALUES ('\(ids[1])', '\(home.path)');
            """, nil, nil, nil), SQLITE_OK)
        sqlite3_close(database)
        try write(".codex/state_9.sqlite", "an older format")

        let result = AgentSessions.scan(home: home)
        XCTAssertTrue(result.issues.isEmpty)
        XCTAssertEqual(result.groups.count, 3)

        let claude = try XCTUnwrap(result.groups.first { $0.agent == "Claude" })
        XCTAssertEqual(claude.projectPath, "/gone/app")
        XCTAssertTrue(claude.projectMissing)
        XCTAssertEqual(claude.sessionCount, 1)
        XCTAssertLessThan(claude.sizeBytes, 100_000)
        XCTAssertNotNil(claude.lastUsed)

        let codex = try XCTUnwrap(result.groups.first { $0.projectPath == home.path })
        XCTAssertEqual(codex.sessionCount, 2)
        XCTAssertFalse(codex.projectMissing)
        XCTAssertEqual(result.groups.first { $0.name == "Unknown project" }?.sessionCount, 1)
    }

    func testNoAgentsIsNotAnIssue() {
        let result = AgentSessions.scan(home: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)"))
        XCTAssertTrue(result.groups.isEmpty)
        XCTAssertTrue(result.issues.isEmpty)
    }
}
