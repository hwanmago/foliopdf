import Combine
import Foundation

/// Observable local library managing reusable signatures and stamps under
/// `~/Library/Application Support/FolioPDF/`.
@MainActor
public final class StampSignatureLibrary: ObservableObject {
    @Published public private(set) var savedSignatures: [SavedSignature] = []
    @Published public private(set) var savedStamps: [SavedStamp] = []

    private let signatureStore: SignatureFileStore
    private let stampStore: StampFileStore

    public init(
        signatureStore: SignatureFileStore = SignatureFileStore(),
        stampStore: StampFileStore = StampFileStore()
    ) {
        self.signatureStore = signatureStore
        self.stampStore = stampStore
        reload()
    }

    public func reload() {
        savedSignatures = signatureStore.loadAll()
        savedStamps = stampStore.loadAll()
    }

    @discardableResult
    public func saveSignature(pngData: Data) throws -> SavedSignature {
        let saved = try signatureStore.save(pngData: pngData)
        savedSignatures = signatureStore.loadAll()
        return saved
    }

    public func deleteSignature(_ signature: SavedSignature) {
        try? signatureStore.delete(signature)
        savedSignatures = signatureStore.loadAll()
    }

    @discardableResult
    public func importStamp(
        name: String,
        imageData: Data,
        removeBackground: Bool,
        sensitivity: Double = 0.55
    ) throws -> SavedStamp {
        let processed: Data
        if removeBackground, let cleaned = StampImageProcessor.removeLightBackground(from: imageData, sensitivity: sensitivity) {
            processed = cleaned
        } else {
            processed = imageData
        }
        let saved = try stampStore.save(name: name, pngData: processed)
        savedStamps = stampStore.loadAll()
        return saved
    }

    @discardableResult
    public func createKoreanStamp(
        name: String,
        shape: StampShape,
        color: RGBAColor
    ) throws -> SavedStamp {
        guard let png = StampImageProcessor.renderKoreanStampPNG(name: name, shape: shape, color: color) else {
            throw NSError(domain: "FolioPDF.Stamp", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not generate stamp image."])
        }
        let saved = try stampStore.save(name: name, pngData: png)
        savedStamps = stampStore.loadAll()
        return saved
    }

    public func renameStamp(_ stamp: SavedStamp, to newName: String) {
        try? stampStore.rename(stamp, to: newName)
        savedStamps = stampStore.loadAll()
    }

    public func deleteStamp(_ stamp: SavedStamp) {
        try? stampStore.delete(stamp)
        savedStamps = stampStore.loadAll()
    }
}
