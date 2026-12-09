import Foundation
import Dispatch
import Darwin
import ProjectPurgeCore

final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
let json = arguments.contains("--json")

func usage() -> Never {
    fputs("""
    Usage:
      project-purge [--scan] [--root PATH]... [--max-depth N] [--max-entries N] [--json]
      project-purge [--version-shelf|--archived] [--json]

    Project Purge is a read-only reporter.
    --clean, --archive, and --restore are disabled and will not touch files.

    """, stderr)
    exit(64)
}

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

var command: String?
var roots: [URL] = []
var maxDepth = ScanConfiguration.defaultMaxDepth
var maxEntries = ScanConfiguration.defaultMaxEntries

var index = 0
while index < arguments.count {
    let argument = arguments[index]
    switch argument {
    case "--json":
        break
    case "--scan", "--version-shelf", "--archived":
        if let existing = command, existing != argument { usage() }
        command = argument
    case "--root":
        index += 1
        guard index < arguments.count else { usage() }
        roots.append(URL(fileURLWithPath: arguments[index], isDirectory: true))
    case "--max-depth":
        index += 1
        guard index < arguments.count, let value = Int(arguments[index]), value >= 0 else { usage() }
        maxDepth = value
    case "--max-entries":
        index += 1
        guard index < arguments.count, let value = Int(arguments[index]), value > 0 else { usage() }
        maxEntries = value
    default:
        usage()
    }
    index += 1
}

func reportIssues(_ issues: [ScanIssue]) {
    guard !json, !issues.isEmpty else { return }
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

let cancellation = CancellationFlag()
signal(SIGINT, SIG_IGN)
let signalSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
let signalHandler: @Sendable () -> Void = { cancellation.cancel() }
signalSource.setEventHandler(handler: signalHandler)
signalSource.resume()

let progressHandler: (@Sendable (ScanProgress) -> Void)?
if json || isatty(STDERR_FILENO) == 0 {
    progressHandler = nil
} else {
    progressHandler = { progress in
        fputs("\rScanning: \(progress.directoriesVisited) dirs, \(progress.entriesVisited) entries, \(progress.findings) findings", stderr)
    }
}
let cancelledHandler: @Sendable () -> Bool = { cancellation.isCancelled }

let configuration = ScanConfiguration(
    roots: roots.isEmpty ? ScanConfiguration.defaultRoots() : roots,
    rootsAreExplicit: !roots.isEmpty,
    maxDepth: maxDepth,
    maxEntries: maxEntries,
    progress: progressHandler,
    isCancelled: cancelledHandler
)

let summary = ProjectPurgeScanner.scan(configuration)

if !json && isatty(STDERR_FILENO) != 0 {
    fputs("\r\u{1B}[K", stderr)
}

if json {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(summary)
    print(String(decoding: data, as: UTF8.self))
} else {
    print("Project Purge")
    print("=============")
    print("Roots: \(summary.scan.roots.joined(separator: ", "))")
    if summary.items.isEmpty {
        print("\nNo developer artifacts found.")
    } else {
        print("")
        for item in summary.items {
            print("\(item.category.rawValue.padding(toLength: 14, withPad: " ", startingAt: 0)) \(item.size.padding(toLength: 9, withPad: " ", startingAt: 0)) \(item.path)")
            if !item.evidence.isEmpty {
                print("  \(item.evidence)")
            }
            if let project = item.project {
                print("  project: \(project.name)")
            }
        }
        print("\nTotal detected (estimate): \(summary.size)")
        if !summary.groups.isEmpty {
            print("\nProjects:")
            for group in summary.groups {
                print("  \(group.name) \(group.itemCount == 1 ? "\(group.itemCount) item" : "\(group.itemCount) items")  \(ByteCountFormatter.string(fromByteCount: Int64(group.estimatedAllocatedBytes), countStyle: .file))  \(group.root)")
            }
        }
    }
    if !summary.scan.limitsHit.isEmpty {
        print("\nLimits reached:")
        for limit in summary.scan.limitsHit {
            print("  \(limit)")
        }
    }
    if summary.scan.cancelled {
        print("\nScan cancelled; showing partial results.")
    }
    print("\nSizes are estimated allocated bytes. Hard links are counted once; APFS clones are not detectable.")
}

reportIssues(summary.issues)
exit(summary.scan.cancelled ? 130 : (summary.issues.isEmpty && summary.scan.limitsHit.isEmpty ? 0 : 1))
