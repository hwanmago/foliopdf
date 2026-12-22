import Foundation

/// Persists named transparent PNG stamps under
/// `~/Library/Application Support/FolioPDF/stamps`.
public final class StampFileStore {
    public let directoryURL: URL
    private var indexURL: URL { directoryURL.appendingPathComponent("stamps_index.json") }

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.directoryURL = appSupport
                .appendingPathComponent("FolioPDF", isDirectory: true)
                .appendingPathComponent("stamps", isDirectory: true)
        }
    }

    public func loadAll() -> [SavedStamp] {
        ensureDirectory()
        let fm = FileManager.default
        let names = readIndex()
        guard let entries = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return entries
            .filter { $0.pathExtension.lowercased() == "png" }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url) else { return nil }
                let id = url.deletingPathExtension().lastPathComponent
                let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date.distantPast
                return SavedStamp(
                    id: id,
                    name: names[id] ?? id,
                    fileURL: url,
                    pngData: data,
                    createdAt: created
                )
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    @discardableResult
    public func save(name: String, pngData: Data) throws -> SavedStamp {
        ensureDirectory()
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = "stamp_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(6))"
        let url = directoryURL.appendingPathComponent("\(id).png")
        try pngData.write(to: url, options: .atomic)

        var names = readIndex()
        let finalName = cleanName.isEmpty ? "Stamp" : cleanName
        names[id] = finalName
        try writeIndex(names)

        return SavedStamp(id: id, name: finalName, fileURL: url, pngData: pngData, createdAt: Date())
    }

    public func rename(_ stamp: SavedStamp, to newName: String) throws {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var names = readIndex()
        names[stamp.id] = clean
        try writeIndex(names)
    }

    public func delete(_ stamp: SavedStamp) throws {
        if FileManager.default.fileExists(atPath: stamp.fileURL.path) {
            try FileManager.default.removeItem(at: stamp.fileURL)
        }
        var names = readIndex()
        names.removeValue(forKey: stamp.id)
        try? writeIndex(names)
    }

    private func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }

    private func readIndex() -> [String: String] {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func writeIndex(_ map: [String: String]) throws {
        let data = try JSONEncoder().encode(map)
        try data.write(to: indexURL, options: .atomic)
    }
}
