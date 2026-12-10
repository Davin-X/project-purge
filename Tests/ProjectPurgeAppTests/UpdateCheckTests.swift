import XCTest
@testable import ProjectPurgeApp

final class UpdateCheckTests: XCTestCase {
    func testCountsCommitsTheBuildLacks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let origin = root.appendingPathComponent("origin").path
        let clone = root.appendingPathComponent("clone").path
        try FileManager.default.createDirectory(atPath: origin, withIntermediateDirectories: true)

        @discardableResult
        func git(_ arguments: String...) throws -> String {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"] + arguments
            process.standardOutput = output
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        try git("-C", origin, "init", "-q", "-b", "main")
        try git("-C", origin, "commit", "-q", "--allow-empty", "-m", "one")
        try git("clone", "-q", origin, clone)
        let built = try git("-C", clone, "rev-parse", "HEAD")
        XCTAssertEqual(UpdateCheck.run(source: clone, commit: built), .current)

        try git("-C", origin, "commit", "-q", "--allow-empty", "-m", "two")
        XCTAssertEqual(UpdateCheck.run(source: clone, commit: built), .behind(1))
        XCTAssertEqual(UpdateCheck.run(source: root.path + "/gone", commit: built), .failed)
    }
}
