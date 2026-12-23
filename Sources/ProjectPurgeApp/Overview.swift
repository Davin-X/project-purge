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

    /// The disk split for the bar; the estimate can never exceed what is in use.
    static func diskParts(_ disk: (total: UInt64, free: UInt64), reclaimable: UInt64) -> (other: UInt64, reclaimable: UInt64, free: UInt64) {
        let free = min(disk.free, disk.total)
        let freed = min(reclaimable, disk.total - free)
        return (disk.total - free - freed, freed, free)
    }
}

/// Which categories the pointer is on; "Other" stands for several.
private final class Highlight: ObservableObject {
    @Published var categories = Set<PurgeCategory>()

    func isDimmed(_ own: Set<PurgeCategory>) -> Bool { !categories.isEmpty && categories.isDisjoint(with: own) }
    func hover(_ own: Set<PurgeCategory>, _ inside: Bool) {
        // The next block can report "entered" before this one reports "left".
        if inside { categories = own } else if categories == own { categories = [] }
    }
}

struct StorageBlock: Identifiable {
    let title: String
    let icon: String
    let color: Color
    let bytes: UInt64
    let categories: Set<PurgeCategory>
    var id: String { title }

    /// At most six blocks, none under half a percent: smaller ones cannot be seen or clicked, and the list has them.
    static func blocks(_ parts: [(category: PurgeCategory, bytes: UInt64)]) -> [StorageBlock] {
        let total = parts.reduce(0) { $0 + $1.bytes }
        let shown = parts.count > 6 ? 5 : parts.count
        let rest = parts.dropFirst(shown)
        return (parts.prefix(shown).map {
            StorageBlock(title: $0.category.displayTitle, icon: $0.category.icon, color: $0.category.color, bytes: $0.bytes, categories: [$0.category])
        } + (rest.isEmpty ? [] : [StorageBlock(title: "Other", icon: "ellipsis.circle", color: Color(hex: 0x9AA0A6), bytes: rest.reduce(0) { $0 + $1.bytes },
                                               categories: Set(rest.map(\.category)))]))
            .filter { $0.bytes > 0 && $0.bytes >= total / 200 }
    }

    /// Areas in proportion to sizes: halve the sizes, cut the longer side, repeat.
    static func tiles(_ sizes: [UInt64], in rect: CGRect) -> [CGRect] {
        guard sizes.count > 1 else { return sizes.map { _ in rect } }
        let total = sizes.reduce(0, +)
        var head: UInt64 = 0, count = 0
        repeat { head += sizes[count]; count += 1 } while head < total - head && count < sizes.count - 1
        let share = total == 0 ? 0.5 : CGFloat(head) / CGFloat(total)
        let wide = rect.width >= rect.height
        let cut = rect.divided(atDistance: (wide ? rect.width : rect.height) * share, from: wide ? .minXEdge : .minYEdge)
        return tiles(Array(sizes[..<count]), in: cut.slice) + tiles(Array(sizes[count...]), in: cut.remainder)
    }
}

struct Overview: View {
    @ObservedObject var model: AppModel
    @StateObject private var highlight = Highlight()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                summary
                if !model.items.isEmpty {
                    storage
                } else if model.isScanning {
                    VStack(spacing: 14) {
                        Spinner(size: 40)
                        Text("Looking for developer data…").font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 70)
                } else {
                    EmptyStateView(filtered: false, model: model).frame(maxWidth: .infinity).padding(.vertical, 50)
                }
                HStack(alignment: .top, spacing: 12) {
                    if model.journal.baseline(days: 0) != nil {
                        section("Detected over time") { ScanChart(scans: model.journal.comparable, height: 130) }
                    }
                    worthALook
                }
                .fixedSize(horizontal: false, vertical: true)  // both cards as tall as the taller one
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
    }

    private var summary: some View {
        let movable = model.items.filter { model.moveableIDs.contains($0.id) }
        let recommended = bytes(movable.filter { model.recommended.contains($0.id) })
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Overview").font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                ScanControls(model: model)
            }
            if let disk = model.disk {
                let parts = AppModel.diskParts(disk, reclaimable: bytes(movable.filter { model.homeDiskIDs.contains($0.id) }))
                GeometryReader { geometry in
                    let unit = (geometry.size.width - 4) / CGFloat(max(disk.total, 1))
                    HStack(spacing: 2) {
                        Color.primary.opacity(0.35).frame(width: unit * CGFloat(parts.other))
                        Color.purgeAccent.frame(width: unit * CGFloat(parts.reclaimable))
                        Color.primary.opacity(0.1)
                    }
                }
                .frame(height: 10)
                .clipShape(Capsule())
                .accessibilityHidden(true)  // the figures below say the same in text
            }
            HStack(alignment: .bottom, spacing: 24) {
                if !model.items.isEmpty {
                    Metric(value: AppModel.size(bytes(movable)),
                           label: "Reclaimable (est.)" + (model.totalsMayBeLow ? " (partial)" : ""), accent: true)
                }
                if let disk = model.disk {
                    let used = disk.total - min(disk.free, disk.total)
                    Metric(value: AppModel.size(disk.free), label: "Available space")
                    Metric(value: AppModel.size(used), label: "Used of \(AppModel.size(disk.total))")
                }
                Spacer(minLength: 0)
                if recommended > 0 {
                    Button("Review Recommended · \(AppModel.size(recommended))") { model.reviewRecommended() }
                        .buttonStyle(AccentButtonStyle())
                        .fixedSize()
                        .disabled(model.isScanning || model.isCleaning)
                        .help("Open the findings with inactive dependencies and retired extensions selected")
                }
            }
            ScanProgress(model: model)
            WarningsView(model: model)
        }
        .padding(16)
        .card()
    }

    private var storage: some View {
        let parts = AppModel.byCategory(model.items)
        let total = parts.reduce(0) { $0 + $1.bytes }
        let lit = parts.filter { highlight.categories.contains($0.category) }
        let litBytes = lit.reduce(0) { $0 + $1.bytes }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Where the space is").font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(lit.isEmpty ? "\(AppModel.size(total)) detected"
                     : "\(lit.count == 1 ? lit[0].category.displayTitle : "Other") · \(AppModel.size(litBytes)) · \(Self.percent(litBytes, of: total))")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            blocks(StorageBlock.blocks(parts), total: total)
            list("Can be cleaned", .movable, model.items.filter { model.moveableIDs.contains($0.id) }, total: total, largest: parts[0].bytes)
            list("Review only", .reviewOnly, model.items.filter { !model.moveableIDs.contains($0.id) }, total: total, largest: parts[0].bytes)
        }
        .padding(16)
        .card()
    }

    private func blocks(_ blocks: [StorageBlock], total: UInt64) -> some View {
        let gap: CGFloat = 4
        return GeometryReader { geometry in
            let tiles = StorageBlock.tiles(blocks.map(\.bytes), in: CGRect(x: 0, y: 0, width: geometry.size.width + gap,
                                                                                     height: geometry.size.height + gap))
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(blocks, tiles)), id: \.0.id) { block, tile in
                    Button { model.showFindings(block.categories.count == 1 ? block.categories.first : nil) } label: {
                        let lit = !highlight.categories.isDisjoint(with: block.categories)
                        VStack(alignment: .leading, spacing: 2) {
                            if tile.width > 84 && tile.height > 50 {
                                if tile.height > 110 {
                                    Image(systemName: block.icon).font(.title3).foregroundStyle(block.color)
                                    Spacer(minLength: 0)
                                }
                                Text(block.title).font(.callout).foregroundStyle(.primary.opacity(0.8))
                                Text(AppModel.size(block.bytes)).monospacedDigit()
                                    .font(tile.height > 110 ? .title3.weight(.semibold) : .body.weight(.semibold))
                            }
                        }
                        .lineLimit(1)
                        .padding(10)
                        .frame(width: max(tile.width - gap, 1), height: max(tile.height - gap, 1), alignment: .topLeading)
                        .background(block.color.opacity(lit ? 0.42 : 0.24), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(block.color.opacity(lit ? 1 : 0.45)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .opacity(highlight.isDimmed(block.categories) ? 0.45 : 1)
                    .onHover { highlight.hover(block.categories, $0) }
                    .help("\(block.title): \(AppModel.size(block.bytes))")
                    .accessibilityLabel("\(block.title), \(AppModel.size(block.bytes)), \(Self.percent(block.bytes, of: total))")
                    .offset(x: tile.minX, y: tile.minY)
                }
            }
        }
        .frame(height: 210)
    }

    @ViewBuilder private func list(_ title: String, _ filter: MoveFilter, _ items: [PurgeItem], total: UInt64, largest: UInt64) -> some View {
        let parts = AppModel.byCategory(items)
        if !parts.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(title).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(AppModel.size(parts.reduce(0) { $0 + $1.bytes })).monospacedDigit()
                }
                .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.bottom, 4)
                ForEach(parts, id: \.category) { part in
                    CategoryRow(category: part.category, filter: filter, items: items.filter { $0.category == part.category },
                                bytes: part.bytes, total: total, largest: largest, model: model, highlight: highlight)
                }
            }
            .padding(.horizontal, -8)  // row highlights reach past the text, which lines up with the title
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
                        link("Since previous scan", Trends.delta(latest.total, prior.total), .trends)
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

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(16)
        .card()
    }

    private func bytes(_ items: [PurgeItem]) -> UInt64 { items.reduce(0) { $0 + $1.estimatedAllocatedBytes } }

    static func moved(_ event: CleanupEvent) -> UInt64 {
        event.records.filter { $0.failure == nil && !$0.restored }.reduce(0) { $0 + $1.bytes }
    }

    static func percent(_ bytes: UInt64, of total: UInt64) -> String {
        guard total > 0, bytes > 0 else { return "0%" }
        let share = Double(bytes) / Double(total) * 100
        return share < 1 ? "<1%" : "\(Int(share.rounded()))%"
    }
}

/// One category; a click unfolds its largest items.
private struct CategoryRow: View {
    let category: PurgeCategory
    let filter: MoveFilter
    let items: [PurgeItem]
    let bytes: UInt64
    let total: UInt64
    /// Bars compare categories; the percentage is the share of everything.
    let largest: UInt64
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: AppModel
    @ObservedObject var highlight: Highlight

    var body: some View {
        let key = filter.rawValue + category.rawValue
        let expanded = model.expandedCategories.contains(key)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { model.expandedCategories.formSymmetricDifference([key]) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0)).frame(width: 12)
                    Image(systemName: category.icon).foregroundStyle(category.color).frame(width: 20)
                    Text(category.displayTitle).frame(width: 130, alignment: .leading)
                    GeometryReader { geometry in
                        Capsule().fill(category.color)
                            .frame(width: max(3, geometry.size.width * CGFloat(bytes) / CGFloat(max(largest, 1))))
                    }
                    .frame(height: 6)
                    Text(AppModel.size(bytes)).fontWeight(.semibold).frame(width: 80, alignment: .trailing)
                    Text(Overview.percent(bytes, of: total)).foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                }
                .monospacedDigit()
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(highlight.categories.contains(category) ? Color.primary.opacity(0.05) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(category.displayTitle), \(filter.rawValue), \(AppModel.size(bytes)), \(Overview.percent(bytes, of: total))")
            .accessibilityValue(expanded ? "expanded" : "collapsed")
            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(items.sorted { $0.estimatedAllocatedBytes > $1.estimatedAllocatedBytes }.prefix(5)) { item in
                        HStack(spacing: 10) {
                            Text(item.rowTitle).layoutPriority(1)
                            Text((item.path as NSString).abbreviatingWithTildeInPath)
                                .foregroundStyle(.secondary).truncationMode(.middle).help(item.path)
                            Spacer(minLength: 0)
                            Text(item.size).monospacedDigit()
                        }
                        .font(.callout)
                        .lineLimit(1)
                        .frame(height: 26)
                    }
                    Button(items.count == 1 ? "Show in findings" : "Show all \(items.count) in findings") {
                        model.showFindings(category, filter)
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                    .frame(height: 28)
                    .accessibilityLabel("Show \(category.displayTitle) in findings")
                }
                .padding(.leading, 60)
                .padding(.trailing, 58)
                .padding(.bottom, 6)
            }
        }
        .opacity(highlight.isDimmed([category]) ? 0.45 : 1)
        .onHover { highlight.hover([category], $0) }
    }
}
