import Foundation
import ProjectPurgeCore

extension ProjectPurgeScanner {
    static func scan(customRoots: [URL]) -> PurgeScanSummary {
        scan(ScanConfiguration(roots: customRoots, rootsAreExplicit: true))
    }
}

extension CleanupEngine {
    static func moveableIDs(_ items: [PurgeItem]) -> Set<FindingIdentity> {
        Set(items.map(\.id)).subtracting(moveBlocks(items).keys)
    }

    static func isMoveable(_ item: PurgeItem) -> Bool {
        moveBlocks([item]).isEmpty
    }
}
