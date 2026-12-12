import Foundation

/// Both binaries read the same local policy. A marker protects its entire subtree.
public enum Protection {
    public static let file = LocalStore.directory.appendingPathComponent("protected.json")

    public static func paths(at url: URL = file) throws -> [String] {
        do { return try JSONDecoder().decode([String].self, from: Data(contentsOf: url)) }
        catch CocoaError.fileReadNoSuchFile { return [] }
    }

    public static func set(_ path: String, protected: Bool, at url: URL = file) throws -> [String] {
        try LocalStore.locked(url) {
            var current = Set(try paths(at: url))
            if protected { current.insert(path) } else { current.remove(path) }
            let updated = current.sorted()
            try JSONEncoder().encode(updated).write(to: url, options: .atomic)
            return updated
        }
    }

    static func blocks(_ path: String, paths: [String]) -> Bool {
        let target = path.lowercased()
        for saved in paths {
            let protected = saved.lowercased()
            if protected == "/" || protected == target || protected.hasPrefix(target + "/")
                || target.hasPrefix(protected + "/") { return true }
        }
        var folder = URL(fileURLWithPath: path)
        while true {
            var info = stat()
            if lstat(folder.appendingPathComponent(".projectpurgeignore").path, &info) == 0 || errno != ENOENT {
                return true
            }
            if folder.path == "/" { return false }
            folder.deleteLastPathComponent()
        }
    }
}
