import Foundation

public struct SavedSignature: Identifiable, Equatable, Sendable {
    public let id: String
    public let fileURL: URL
    public let pngData: Data
    public let createdAt: Date

    public init(id: String, fileURL: URL, pngData: Data, createdAt: Date) {
        self.id = id
        self.fileURL = fileURL
        self.pngData = pngData
        self.createdAt = createdAt
    }
}

/// Persists reusable transparent PNG signatures under
/// `~/Library/Application Support/FolioPDF/signatures`.
public final class SignatureFileStore {
    public let directoryURL: URL

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.directoryURL = appSupport
                .appendingPathComponent("FolioPDF", isDirectory: true)
                .appendingPathComponent("signatures", isDirectory: true)
        }
    }

    public func loadAll() -> [SavedSignature] {
        ensureDirectory()
        let fm = FileManager.default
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
                let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date.distantPast
                return SavedSignature(
                    id: url.deletingPathExtension().lastPathComponent,
                    fileURL: url,
                    pngData: data,
                    createdAt: created
                )
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    @discardableResult
    public func save(pngData: Data) throws -> SavedSignature {
        ensureDirectory()
        let id = "sig_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(6))"
        let url = directoryURL.appendingPathComponent("\(id).png")
        try pngData.write(to: url, options: .atomic)
        return SavedSignature(id: id, fileURL: url, pngData: pngData, createdAt: Date())
    }

    public func delete(_ signature: SavedSignature) throws {
        try FileManager.default.removeItem(at: signature.fileURL)
    }

    private func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }
}
