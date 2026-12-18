import Foundation
import ProjectPurgeCore

extension PurgeItem {
    var rowTitle: String {
        switch category {
        case .oldExtension:
            let suffixes = ["-darwin-arm64", "-darwin-x64", "-universal"]
            let short = suffixes.first(where: name.hasSuffix).map { String(name.dropLast($0.count)) } ?? name
            if let range = short.range(of: #"-[0-9]+\.[0-9]+\.[0-9]+"#, options: [.regularExpression, .backwards]) {
                return String(short[..<range.lowerBound]) + "  " + short[range.lowerBound...].dropFirst()
            }
            return short
        case .packageCache, .appCache, .xcodeCache, .containerData, .deviceSupport, .simulatorData:
            return evidence.isEmpty ? name : evidence
        default: return name
        }
    }

    var recoveryHint: String {
        switch name {
        case "node_modules": "Reinstall dependencies with the project’s package manager."
        case "Pods": "Run pod install in the project to reinstall dependencies."
        case "venv", ".venv": "Recreate the environment and reinstall its packages. Local changes may be lost."
        default:
            switch category {
            case .buildFolder: "Check for local work before moving. Generated output usually returns on the next build."
            case .packageCache, .appCache: "Tools may need to download cached files again."
            case .xcodeCache: "Xcode rebuilds derived data on the next build."
            default: "Inspect the contents in Finder before making changes."
            }
        }
    }
}
