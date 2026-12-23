import Foundation
import Dispatch
import Darwin
import ProjectPurgeCore

let arguments = Array(CommandLine.arguments.dropFirst())
let json = arguments.contains("--json")

func usage() -> Never {
    fputs("""
    Usage:
      project-purge [--scan] [--root PATH]... [--max-depth N] [--max-entries N] [--older-than DAYS] [--json]
      project-purge --plan  --select PATH... [--root PATH]... [--json]
      project-purge --clean --select PATH... --yes [--root PATH]... [--json]
      project-purge --sessions [--json]
      project-purge --version-shelf [--json]

    --clean moves selected build folders, caches and old extensions to the Trash.

    """, stderr)
    exit(64)
}

var command: String?
var roots: [URL] = []
var maxDepth = ScanConfiguration.defaultMaxDepth
var maxEntries = ScanConfiguration.defaultMaxEntries
var olderThan: Int?
var selections: [String] = []
var assumeYes = false

var index = 0
while index < arguments.count {
    let argument = arguments[index]
    switch argument {
    case "--json":
        break
    case "--scan", "--plan", "--clean", "--sessions", "--version-shelf":
        if let existing = command, existing != argument { usage() }
        command = argument
    case "--root":
        index += 1
        guard index < arguments.count else { usage() }
        roots.append(URL(fileURLWithPath: arguments[index], isDirectory: true))
    case "--select":
        index += 1
        guard index < arguments.count else { usage() }
        selections.append(arguments[index])
    case "--yes":
        assumeYes = true
    case "--max-depth":
        index += 1
        guard index < arguments.count, let value = Int(arguments[index]), value >= 0 else { usage() }
        maxDepth = value
    case "--max-entries":
        index += 1
        guard index < arguments.count, let value = Int(arguments[index]), value > 0 else { usage() }
        maxEntries = value
    case "--older-than":
        index += 1
        guard index < arguments.count, let value = Int(arguments[index]), value >= 0 else { usage() }
        olderThan = value
    default:
        usage()
    }
    index += 1
}

let selecting = command == "--plan" || command == "--clean"
if selecting && selections.isEmpty { usage() }
if !selecting && !selections.isEmpty { usage() }
if olderThan != nil && command != nil && command != "--scan" { usage() }
if assumeYes && command != "--clean" { usage() }
if command == "--clean" && !assumeYes {
    fputs("--clean requires --yes; nothing was moved.\n", stderr)
    exit(64)
}

func reportIssues(_ issues: [ScanIssue]) {
    guard !json, !issues.isEmpty else { return }
    fputs("\nScan issues:", stderr)
    for issue in issues {
        fputs("\n  \(issue.path): \(issue.message)", stderr)
    }
    fputs("\n", stderr)
}

func printJSON<T: Encodable>(_ value: T) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    guard let data = try? encoder.encode(value) else { return }
    print(String(decoding: data, as: UTF8.self))
}

func planText(_ plan: CleanupPlan) -> String {
    var lines = ["Cleanup plan (read-only)", "========================"]
    if plan.items.isEmpty {
        lines.append("No findings selected.")
    }
    // One git check per repository, not one per listed finding.
    let blocks = CleanupEngine.moveBlocks(plan.items.map(\.item))
    for entry in plan.items {
        lines.append("\(entry.item.category.rawValue.padding(toLength: 14, withPad: " ", startingAt: 0)) \(entry.item.size.padding(toLength: 9, withPad: " ", startingAt: 0)) \(entry.item.path)")
        let bytes = ByteCountFormatter.string(
            fromByteCount: Int64(entry.inventory.estimatedAllocatedBytes), countStyle: .file
        )
        let device = entry.item.identity.device.map(String.init) ?? "?"
        let inode = entry.item.identity.inode.map(String.init) ?? "?"
        lines.append("  inventory: \(entry.inventory.fileCount) files, \(bytes); identity dev \(device), inode \(inode)")
        if let reason = blocks[entry.item.id] {
            lines.append("  plan-only: this path will not be moved (\(reason))")
        }
    }
    lines.append("")
    lines.append("Nothing has been moved.")
    return lines.joined(separator: "\n")
}

func resultText(_ result: CleanupResult) -> String {
    var lines = ["Cleanup result", "=============="]
    if result.results.isEmpty {
        lines.append("Nothing was moved.")
    }
    for entry in result.results {
        switch entry.outcome {
        case .moved:
            let destination = entry.trashedPath.map { " -> \($0)" } ?? ""
            lines.append("Moved  \(entry.path)\(destination)")
        case .failed:
            lines.append("Failed \(entry.path): \(entry.message)")
        }
    }
    if result.cancelled {
        lines.append("Cancelled; remaining items were not moved.")
    }
    lines.append("")
    lines.append("Moved \(result.moved), failed \(result.failures).")
    return lines.joined(separator: "\n")
}

if command == "--sessions" {
    let result = AgentSessions.scan()
    if json {
        printJSON(result)
    } else {
        print("Claude and Codex sessions (read-only)")
        print("=====================================")
        if result.groups.isEmpty { print("No Claude or Codex sessions found.") }
        for group in result.groups {
            print("\(group.size.padding(toLength: max(9, group.size.count), withPad: " ", startingAt: 0)) \(group.projectPath ?? group.name)")
            print("  \(group.summary)")
        }
        print("\nTotal: \(result.size). Review only; nothing can be moved or deleted here.")
    }
    reportIssues(result.issues)
    exit(result.issues.isEmpty ? 0 : 1)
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
                print("\(candidate.version.padding(toLength: max(10, candidate.version.count), withPad: " ", startingAt: 0)) \(candidate.size.padding(toLength: 8, withPad: " ", startingAt: 0)) \(candidate.path)")
                print("  \(candidate.reason)")
            }
        }
        print("\nInformational only. Nothing can be archived or restored in this build.")
    }
    reportIssues(result.issues)
    exit(result.issues.isEmpty ? 0 : 1)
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

if command == "--plan" || command == "--clean" {
    let plan = CleanupEngine.makePlan(selections: selections, configuration: configuration)

    if !json && isatty(STDERR_FILENO) != 0 {
        fputs("\r\u{1B}[K", stderr)
    }

    let blocking = command == "--clean"
        ? CleanupEngine.executionIssues(for: plan)
        : plan.issues

    func refuse(_ blocking: [ScanIssue]) {
        if !blocking.isEmpty {
            if json && command == "--clean" {
                printJSON(CleanupEngine.blocked(plan: plan, issues: blocking))
            } else {
                let refused = CleanupPlan(
                    schemaVersion: plan.schemaVersion, items: plan.items,
                    issues: blocking, cancelled: plan.cancelled
                )
                if json {
                    printJSON(refused)
                } else {
                    print(planText(refused))
                }
            }
            reportIssues(blocking)
            exit(plan.cancelled ? 130 : 1)
        }
    }
    refuse(blocking)

    if command == "--plan" {
        if json { printJSON(plan) } else { print(planText(plan)) }
        reportIssues(plan.issues)
        exit(0)
    }

    // Keep stdout a single JSON document; show the plan on stderr when asking.
    if isatty(STDIN_FILENO) != 0 && isatty(STDERR_FILENO) != 0 {
        fputs(planText(plan), stderr)
        fputs("\nType 'yes' to move \(plan.items.count) item(s) to the Trash: ", stderr)
        // Let Ctrl-C end the process while waiting; nothing has moved yet.
        signal(SIGINT, SIG_DFL)
        let answer = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines)
        signal(SIGINT, SIG_IGN)
        guard answer == "yes" else {
            fputs("\nCancelled; nothing was moved.\n", stderr)
            exit(64)
        }
    } else if !json {
        print(planText(plan))
    }

    // Checked after the prompt: a project can become busy while it waits.
    // This tool and the shell that started it do not count as using the project.
    let items = plan.items.map(\.item)
    let activity = Activity.assess(items, blocked: [:], cancelled: cancellation,
                                   ignoring: [getpid(), getppid()])
    refuse(activity.changes(in: items, acknowledged: [], unknown: false).map {
        ScanIssue(path: $0.path, message: activity.unknown
            ? "Activity could not be checked."
            : "A program is working in this project. Close it and try again.")
    })

    let result = CleanupEngine.execute(plan: plan, configuration: configuration)
    if json {
        printJSON(result)
    } else {
        print(resultText(result))
    }
    exit(result.cancelled ? 130 : (result.failures == 0 ? 0 : 1))
}

var summary = ProjectPurgeScanner.scan(configuration)
if let olderThan {
    summary = PurgeScanSummary(
        items: summary.items.filter { $0.isOlderThan(days: olderThan) },
        issues: summary.issues,
        scan: summary.scan
    )
}

if !json && isatty(STDERR_FILENO) != 0 {
    fputs("\r\u{1B}[K", stderr)
}

if json {
    printJSON(summary)
} else {
    print("Project Purge")
    print("=============")
    print("Roots: \(summary.scan.roots.joined(separator: ", "))")
    if let olderThan {
        print("Age filter: at least \(olderThan) days old; unknown ages are hidden.")
    }
    if summary.items.isEmpty {
        if let olderThan {
            print("\nNo findings are at least \(olderThan) days old.")
        } else {
            print("\nNo developer artifacts found.")
        }
    } else {
        print("")
        for item in summary.items {
            print("\(item.category.rawValue.padding(toLength: 14, withPad: " ", startingAt: 0)) \(item.size.padding(toLength: 9, withPad: " ", startingAt: 0)) \(item.path)")
            if !item.evidence.isEmpty {
                print("  \(item.evidence)")
            }
            if let age = item.ageDescription {
                print("  \(age)")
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
