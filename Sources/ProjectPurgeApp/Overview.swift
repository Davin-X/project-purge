import SwiftUI
import ProjectPurgeCore

extension AppModel {
    /// Opens the findings with only this filter, so the list matches the number that was clicked.
    func showFindings(_ category: PurgeCategory?, _ filter: MoveFilter = .all) {
        clearFilters()
        self.category = category
        moveFilter = filter
    }

    /// Selects, never cleans: the user still reviews and confirms.
    func reviewRecommended() {
        showFindings(nil, .recommended)
        selectedIDs = selectableIDs
    }

    /// Opens the findings with only this item. The path, because names repeat across projects.
    func showFinding(_ item: PurgeItem) {
        showFindings(item.category)
        search = item.path + "/"  // the slash keeps out siblings such as foo-1.2.10 for foo-1.2.1
    }

    /// The disk split for the bar; the estimate can never exceed what is in use.
    static func diskParts(_ disk: (total: UInt64, free: UInt64), reclaimable: UInt64) -> (other: UInt64, reclaimable: UInt64, free: UInt64) {
        let free = min(disk.free, disk.total)
        let freed = min(reclaimable, disk.total - free)
        return (disk.total - free - freed, freed, free)
    }

    static func bytes(_ items: [PurgeItem]) -> UInt64 { items.reduce(0) { $0 + $1.estimatedAllocatedBytes } }
    static func bytes(_ folders: [ReviewFolder]) -> UInt64 { folders.reduce(0) { $0 + $1.bytes } }
    /// Review-only findings, largest first, with a shared cache folder split into what is inside it.
    var reviewOnlyFolders: [ReviewFolder] {
        items.filter { !moveableIDs.contains($0.id) }.flatMap { item in
            item.contents?.map { name, bytes in
                ReviewFolder(path: item.path + "/" + name, title: name, note: Self.knownCaches[name] ?? item.detail, category: item.category, bytes: bytes)
            } ?? [ReviewFolder(path: item.path, title: Overview.title(item), note: item.detail, category: item.category, bytes: item.estimatedAllocatedBytes)]
        }
        .filter { $0.bytes > 0 }
        .sorted { ($1.bytes, $0.path) < ($0.bytes, $1.path) }
    }
    private static let knownCaches = ["uv": "Python packages", "torch": "PyTorch files", "huggingface": "Hugging Face models",
                                      "codex-runtimes": "Codex runtimes", "puppeteer": "Puppeteer browsers"]
    var cleanable: [PurgeItem] { items.filter { moveableIDs.contains($0.id) } }
    /// Only these add to the free space shown, which is the home disk's.
    var cleanableHomeBytes: UInt64 { Self.bytes(cleanable.filter { homeDiskIDs.contains($0.id) }) }
}

struct ReviewFolder: Equatable {
    let path: String
    let title: String
    let note: String
    let category: PurgeCategory
    let bytes: UInt64
}

struct Overview: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("Overview").font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    ScanControls(model: model)
                }
                ScanProgress(model: model)
                WarningsView(model: model)
                HStack(spacing: 12) {
                    if !model.items.isEmpty {
                        CleanCard(model: model)
                    } else {
                        Group {
                            if model.isScanning {
                                VStack(spacing: 14) {
                                    Spinner(size: 40)
                                    Text("Looking for developer data…").font(.headline)
                                }
                            } else {
                                EmptyStateView(filtered: false, model: model)
                            }
                        }
                        .padding(.vertical, 50)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .card()
                    }
                    if let disk = model.disk { storage(disk) }
                }
                .fixedSize(horizontal: false, vertical: true)  // both cards as tall as the taller one
                if !model.items.isEmpty { categories }
                reviewOnly
                HStack(alignment: .top, spacing: 12) {
                    if model.journal.baseline(days: 1) != nil {
                        section("Detected over time") { ScanChart(scans: model.journal.comparable, height: 130) }
                    }
                    worthALook
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
    }

    private func storage(_ disk: (total: UInt64, free: UInt64)) -> some View {
        let parts = AppModel.diskParts(disk, reclaimable: model.cleanableHomeBytes)
        let used = Double(parts.other) / Double(max(disk.total, 1))
        let reclaimable = Double(parts.reclaimable) / Double(max(disk.total, 1))
        return VStack(spacing: 14) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.08), lineWidth: 14)
                Circle().trim(from: 0, to: used).stroke(Color.primary.opacity(0.45), lineWidth: 14)
                Circle().trim(from: used, to: used + reclaimable).stroke(Color.purgeAccent, lineWidth: 14)
            }
            .rotationEffect(.degrees(-90))
            .overlay {
                VStack(spacing: 0) {
                    Text(AppModel.size(parts.free)).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("free").foregroundStyle(.secondary)
                }
            }
            .frame(width: 136, height: 136)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: used)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: reclaimable)
            Text("\(AppModel.size(disk.total - parts.free)) used of \(AppModel.size(disk.total))")
                .font(.callout).monospacedDigit().foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(16)
        .frame(width: 220)
        .frame(maxHeight: .infinity)
        .card()
        .accessibilityElement(children: .combine)
    }

    private var categories: some View {
        let parts = AppModel.byCategory(model.items)
        // Adaptive columns leave a gap at the end when there are fewer tiles than columns.
        let columns = parts.count <= 3 ? Array(repeating: GridItem(.flexible(), spacing: 12), count: parts.count)
            : [GridItem(.adaptive(minimum: 230), spacing: 12)]
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("What’s using space").font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(AppModel.size(AppModel.bytes(model.items))) detected").font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(parts, id: \.category) { part in
                    CategoryTile(category: part.category, items: model.items.filter { $0.category == part.category }, bytes: part.bytes, model: model)
                }
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder private var reviewOnly: some View {
        let folders = model.reviewOnlyFolders
        if !folders.isEmpty {
            section("Biggest review-only folders", detail: AppModel.size(AppModel.bytes(folders))) {
                ReviewMap(folders: folders, model: model)
                Text("Project Purge won’t move these. Check what’s inside before you remove anything yourself.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var worthALook: some View {
        let journal = model.journal
        let cleanup = journal.events.first { Self.moved($0) > 0 }
        let groups = model.sessions?.groups ?? []
        let prior = journal.baseline(days: 0)
        if prior != nil || cleanup != nil || !groups.isEmpty {
            section("Worth a look") {
                VStack(spacing: 0) {
                    if let prior, let latest = journal.scans.first {
                        link("Since previous scan", Self.change(latest.total, prior.total), .trends)
                    }
                    if !groups.isEmpty {
                        link("Agent sessions", AppModel.size(groups.reduce(0) { $0 + $1.sizeBytes }), .sessions)
                    }
                    if let cleanup {
                        link("Cleanup on \(cleanup.date.formatted(.dateTime.day().month()))", AppModel.size(Self.moved(cleanup)), .history)
                    }
                }
            }
        }
    }

    private func link(_ title: String, _ value: String, _ tool: Tool) -> some View {
        Button { model.open(tool) } label: {
            HStack(spacing: 10) {
                Image(systemName: tool.icon).foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
                Text(title)
                Spacer()
                Text(value).monospacedDigit().fontWeight(.semibold)
                Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .lineLimit(1)
            .frame(minHeight: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(tool.rawValue)")
    }

    private func section<Content: View>(_ title: String, detail: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let detail { Text(detail).font(.callout).monospacedDigit().foregroundStyle(.secondary) }
            }
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(16)
        .card()
    }

    /// Many projects have a node_modules, so name the project too.
    static func title(_ item: PurgeItem) -> String {
        // A shared folder reads better as its path than as a list of what may be in it.
        if item.contents != nil { return item.detail }
        return item.category == .buildFolder
            ? URL(fileURLWithPath: item.path).deletingLastPathComponent().lastPathComponent + "/" + item.name : item.rowTitle
    }

    static func moved(_ event: CleanupEvent) -> UInt64 {
        event.records.filter { $0.failure == nil && !$0.restored }.reduce(0) { $0 + $1.bytes }
    }

    /// Files such as logs change between any two scans; under 1 MB is not worth a look.
    static func change(_ current: UInt64, _ previous: UInt64) -> String {
        max(current, previous) - min(current, previous) < 1_000_000 ? "No change" : Trends.delta(current, previous)
    }
}

/// The one strong card: what can go, and what happens if it does.
private struct CleanCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let cleanable = model.cleanable
        let bytes = AppModel.bytes(cleanable)
        let recommended = AppModel.bytes(cleanable.filter { model.recommended.contains($0.id) })
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    if bytes > 0 {
                        Text("Can be cleaned" + (model.totalsMayBeLow ? ", at least" : "")).font(.body.weight(.semibold))
                        Text(AppModel.size(bytes)).font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.6)
                    } else {
                        Text(model.isScanning ? "Checking what can be cleaned" : "Nothing to clean right now").font(.title2.weight(.semibold))
                        Text("Everything found so far is review only.")
                    }
                }
                Spacer(minLength: 0)
                Button(recommended > 0 ? "Review Recommended (\(AppModel.size(recommended)))" : bytes > 0 ? "Review and Clean" : "Show Findings") {
                    if recommended > 0 { model.reviewRecommended() } else { model.showFindings(nil, bytes > 0 ? .movable : .all) }
                }
                .buttonStyle(LightButtonStyle())
                .fixedSize()
                .disabled(model.isScanning || model.isCleaning)
                .help(recommended > 0 ? "Open the findings with inactive dependencies and retired extensions selected" : "Open the findings; nothing is selected")
            }
            if bytes > 0 {
                if let disk = model.disk {
                    let parts = AppModel.diskParts(disk, reclaimable: model.cleanableHomeBytes)
                    Text("\(AppModel.size(parts.free)) free now, about \(AppModel.size(parts.free + parts.reclaimable)) once Trash is emptied")
                        .monospacedDigit()
                }
                let largest = cleanable.sorted { $0.estimatedAllocatedBytes > $1.estimatedAllocatedBytes }.prefix(3)
                let hints = Set(largest.map(\.recoveryHint))
                VStack(spacing: 2) {
                    ForEach(largest) { CleanRow(item: $0, showsHint: hints.count > 1, model: model) }
                }
                .padding(.horizontal, -8)  // hover reaches past the text, which lines up with the title
                if hints.count == 1, let hint = hints.first { Text(hint).font(.callout).opacity(0.85) }
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.purgeHero, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct LightButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.purgeHero)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.white.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(isEnabled ? 1 : 0.5)
    }
}

private struct CleanRow: View {
    let item: PurgeItem
    let showsHint: Bool
    @ObservedObject var model: AppModel
    @StateObject private var hover = HoverState()

    var body: some View {
        Button { model.showFinding(item) } label: {
            HStack(spacing: 10) {
                Image(systemName: item.category.icon).frame(width: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Overview.title(item)).fontWeight(.medium)
                    if showsHint { Text(item.recoveryHint).font(.callout).opacity(0.85) }
                }
                Spacer(minLength: 8)
                Text(item.size).monospacedDigit().fontWeight(.semibold)
                Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
            }
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(minHeight: showsHint ? 42 : 34)
            .background(.white.opacity(hover.active ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.active = $0 }
        .help("\(item.path)\n\(item.recoveryHint)")
    }
}

/// The biggest review-only folders as blocks, each as large as its share of the space.
struct ReviewMap: View {
    let folders: [ReviewFolder]
    @ObservedObject var model: AppModel

    var body: some View {
        let shown = Array(folders.prefix(5))
        let rest = AppModel.bytes(folders) - AppModel.bytes(shown)
        let sizes = shown.map(\.bytes) + (rest > 0 ? [rest] : [])
        GeometryReader { geometry in
            // Half a gap beyond each edge, so the outer blocks line up with the card's text.
            let blocks = Self.blocks(sizes, in: CGRect(origin: .zero, size: geometry.size).insetBy(dx: -3, dy: -3)).map { $0.insetBy(dx: 3, dy: 3) }
            ZStack(alignment: .topLeading) {
                ForEach(Array(shown.enumerated()), id: \.element.path) { index, folder in
                    ReviewBlock(title: folder.title, note: folder.note, bytes: folder.bytes, icon: folder.category.icon,
                                color: folder.category.color, frame: blocks[index], help: "Show in Finder\n\(folder.path)") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder.path)])
                    }
                    .accessibilityHint("Shows it in Finder")
                }
                if rest > 0 {
                    ReviewBlock(title: "\(folders.count - shown.count) more", note: "See all", bytes: rest, icon: "ellipsis",
                                color: .secondary, frame: blocks[shown.count], help: "Show all review-only findings") {
                        model.showFindings(nil, .reviewOnly)
                    }
                    .accessibilityHint("Shows all review-only findings")
                }
            }
        }
        .frame(height: 240)
    }

    /// Halves the list by size again and again, always across the longer side, so blocks stay close to square.
    static func blocks(_ sizes: [UInt64], in frame: CGRect) -> [CGRect] {
        // Drawn at 8% or more of the total, so the smallest still has room for its name; the size in it is exact.
        let least = sizes.reduce(0) { $0 + Double($1) } * 0.08
        func split(_ sizes: ArraySlice<Double>, _ frame: CGRect) -> [CGRect] {
            guard sizes.count > 1 else { return sizes.isEmpty ? [] : [frame] }
            let total = sizes.reduce(0, +)
            var cut = sizes.startIndex + 1, first = sizes[sizes.startIndex]
            while cut < sizes.endIndex - 1, first + sizes[cut] / 2 < total / 2 { first += sizes[cut]; cut += 1 }
            let wide = frame.width >= frame.height
            let (a, b) = frame.divided(atDistance: (wide ? frame.width : frame.height) * first / total, from: wide ? .minXEdge : .minYEdge)
            return split(sizes[..<cut], a) + split(sizes[cut...], b)
        }
        return split(sizes.map { max(Double($0), least) }[...], frame)
    }
}

private struct ReviewBlock: View {
    let title: String
    let note: String
    let bytes: UInt64
    let icon: String
    let color: Color
    let frame: CGRect
    let help: String
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        let large = frame.width > 220 && frame.height > 150, tall = frame.height > 100
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Image(systemName: icon).foregroundStyle(color).frame(height: 18).accessibilityHidden(true)
                Spacer(minLength: 0)
                Text(AppModel.size(bytes)).font(.system(size: large ? 28 : 17, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1)
                Text(title).fontWeight(.medium).truncationMode(.middle)
                if tall { Text(note).font(.callout).opacity(0.75).truncationMode(.middle) }
            }
            .lineLimit(tall ? 2 : 1)
            .minimumScaleFactor(0.75)
            .multilineTextAlignment(.leading)
            .padding(large ? 14 : 10)
            .frame(width: frame.width, height: frame.height, alignment: .leading)
            .background(color.opacity(hover.active ? 0.36 : 0.24), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.active = $0 }
        .help(help)
        .offset(x: frame.minX, y: frame.minY)
    }
}

/// One category; a click opens its findings.
private struct CategoryTile: View {
    let category: PurgeCategory
    let items: [PurgeItem]
    let bytes: UInt64
    @ObservedObject var model: AppModel
    @StateObject private var hover = HoverState()

    var body: some View {
        let movable = AppModel.bytes(items.filter { model.moveableIDs.contains($0.id) })
        let largest = items.max { $0.estimatedAllocatedBytes < $1.estimatedAllocatedBytes }
        Button { model.showFindings(category) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: category.icon).foregroundStyle(category.color).frame(width: 20, height: 18).accessibilityHidden(true)
                    Text(category.displayTitle).fontWeight(.medium)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                Text(AppModel.size(bytes)).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        category.color.frame(width: geometry.size.width * CGFloat(movable) / CGFloat(max(bytes, 1)))
                        Color.primary.opacity(0.1)
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 4)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if movable > 0 {
                        Text("\(AppModel.size(movable)) can be cleaned")
                    } else {
                        Label("Review only", systemImage: "lock.fill").imageScale(.small)
                    }
                    if let largest { Text("Largest: \(Overview.title(largest))").truncationMode(.middle) }
                }
                .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .padding(14)
            .background(Color.primary.opacity(hover.active ? 0.04 : 0))
            .card()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.active = $0 }
        .help("Show \(category.displayTitle) in findings" + (largest.map { "\nLargest: \($0.path), \($0.size)" } ?? ""))
    }
}
