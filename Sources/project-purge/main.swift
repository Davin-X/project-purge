import Foundation
import ProjectPurgeCore

let arguments = Array(CommandLine.arguments.dropFirst())
let json = arguments.contains("--json")

// Batch 0: Project Purge is a read-only reporter. No command may move,
// trash, delete, archive, or restore a user file.
let disabledCommands: Set<String> = ["--clean", "--archive", "--restore"]
if let disabled = arguments.first(where: { disabledCommands.contains($0) }) {
    fputs("""
    \(disabled) is disabled: Project Purge is a read-only reporter.
    It does not move, trash, delete, archive, or restore files.
    Run --scan to report findings.

    """, stderr)
    exit(64)
}

let command = arguments.first { $0 != "--json" }

func reportIssues(_ issues: [ScanIssue]) {
    guard !json else { return }
    fputs("\nScan issues:", stderr)
    for issue in issues {
        fputs("\n  \(issue.path): \(issue.message)", stderr)
    }
    fputs("\n", stderr)
}

if command == "--version-shelf" {
    let result = VersionShelf.scan()
    if json {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(result)
        print(String(decoding: data, as: UTF8.self))
    } else {
        print("Version Shelf candidates (read-only)")
        print("===================================")
        if result.candidates.isEmpty {
            print("No older app copies or versioned installers found.")
        } else {
            for candidate in result.candidates {
                print("\(candidate.version.padding(toLength: 10, withPad: " ", startingAt: 0)) \(candidate.size.padding(toLength: 8, withPad: " ", startingAt: 0)) \(candidate.path)")
                print("  \(candidate.reason)")
            }
        }
        print("\nInformational only. Nothing can be archived or restored in this build.")
    }
    reportIssues(result.issues)
    exit(result.issues.isEmpty ? 0 : 1)
}

if command == "--archived" {
    let entries = VersionShelf.archivedEntries()
    if json {
        let data = try JSONEncoder().encode(entries)
        print(String(decoding: data, as: UTF8.self))
    } else if entries.isEmpty {
        print("Version Shelf is empty.")
    } else {
        for entry in entries {
            print("\(entry.id.uuidString)  \(entry.name) \(entry.version)")
            print("  archived at: \(entry.archivedPath)")
            print("  original:    \(entry.originalPath)")
        }
        print("\nRead-only listing. Restore is disabled in this build.")
    }
    exit(0)
}

if command == "--scan" || command == nil {
    let summary = ProjectPurgeScanner.scan()
    if json {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(summary)
        print(String(decoding: data, as: UTF8.self))
    } else {
        print("Project Purge")
        print("==========")
        if summary.items.isEmpty {
            print("No developer artifacts found.")
        } else {
            for item in summary.items {
                print("\(item.category.rawValue.padding(toLength: 14, withPad: " ", startingAt: 0)) \(item.size.padding(toLength: 8, withPad: " ", startingAt: 0)) \(item.path)")
            }
            print("\nTotal detected (estimate): \(summary.size)")
        }
    }
    reportIssues(summary.issues)
    exit(summary.issues.isEmpty ? 0 : 1)
}

fputs("""
Usage: project-purge [--scan] [--json]
       project-purge [--version-shelf|--archived] [--json]

Project Purge is a read-only reporter.
--clean, --archive, and --restore are disabled and will not touch files.

""", stderr)
exit(64)
