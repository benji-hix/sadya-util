import Foundation

/// One small JSON file. A file that can't be decoded is moved aside, never deleted.
struct JSONFile<Value: Codable> {
    let url: URL

    enum Loaded {
        case missing
        case value(Value)
        /// The file was unreadable and now has this name.
        case movedAside(String)
        /// The file is still in place, so it must not be overwritten.
        case blocked
    }

    func load() -> Loaded {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else { return .blocked }
        if let value = try? JSONDecoder().decode(Value.self, from: data) { return .value(value) }
        let stamp = Int(Date.now.timeIntervalSince1970)
        let base = url.deletingPathExtension().lastPathComponent
        for n in 0..<100 {
            let name = "\(base) unreadable \(stamp)\(n == 0 ? "" : "-\(n)").json"
            let aside = url.deletingLastPathComponent().appending(path: name)
            if FileManager.default.fileExists(atPath: aside.path) { continue }
            do { try FileManager.default.moveItem(at: url, to: aside); return .movedAside(name) } catch { return .blocked }
        }
        return .blocked
    }

    func save(_ value: Value) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}

enum AppFiles {
    static func url(_ name: String) -> URL {
        #if DEBUG
        // Keeps test runs away from real saved cables.
        if let folder = UserDefaults.standard.string(forKey: "store") {
            return URL(filePath: folder, directoryHint: .isDirectory).appending(path: name)
        }
        #endif
        return URL.applicationSupportDirectory.appending(path: "Sadya Util").appending(path: name)
    }
}
