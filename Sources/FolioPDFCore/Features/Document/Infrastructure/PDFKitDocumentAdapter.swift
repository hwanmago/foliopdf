import AppKit
import CoreGraphics
import Foundation
import PDFKit

/// Encapsulates PDFKit document lifecycle, page mutations, metadata, and
/// thumbnail generation.
public final class PDFKitDocumentAdapter {
    public init() {}

    public func open(url: URL) throws -> PDFDocument {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
            throw PDFDocumentError.unreadableFile(url)
        }
        return doc
    }

    public func createBlankDocument(size: CGSize = CGSize(width: 612, height: 792)) -> PDFDocument {
        let doc = PDFDocument()
        if let blankPage = makeBlankPage(size: size) {
            doc.insert(blankPage, at: 0)
        }
        return doc
    }

    public func makeBlankPage(size: CGSize = CGSize(width: 612, height: 792)) -> PDFPage? {
        var box = CGRect(origin: .zero, size: size)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            return nil
        }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(box)
        ctx.endPDFPage()
        ctx.closePDF()
        return PDFDocument(data: data as Data)?.page(at: 0)
    }

    public func readMetadata(from document: PDFDocument) -> DocumentMetadata {
        let attrs = document.documentAttributes ?? [:]
        let title = attrs[PDFDocumentAttribute.titleAttribute] as? String ?? ""
        let author = attrs[PDFDocumentAttribute.authorAttribute] as? String ?? ""
        let subject = attrs[PDFDocumentAttribute.subjectAttribute] as? String ?? ""
        let keywords: String
        if let array = attrs[PDFDocumentAttribute.keywordsAttribute] as? [String] {
            keywords = array.joined(separator: ", ")
        } else if let str = attrs[PDFDocumentAttribute.keywordsAttribute] as? String {
            keywords = str
        } else {
            keywords = ""
        }
        return DocumentMetadata(title: title, author: author, subject: subject, keywords: keywords)
    }

    public func writeMetadata(_ metadata: DocumentMetadata, to document: PDFDocument) {
        var attrs = document.documentAttributes ?? [:]
        attrs[PDFDocumentAttribute.titleAttribute] = metadata.title
        attrs[PDFDocumentAttribute.authorAttribute] = metadata.author
        attrs[PDFDocumentAttribute.subjectAttribute] = metadata.subject
        let kwList = metadata.keywords
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        attrs[PDFDocumentAttribute.keywordsAttribute] = kwList
        document.documentAttributes = attrs
    }

    public func apply(_ operation: PageOperation, to document: PDFDocument) throws {
        switch operation {
        case .rotateClockwise(let index):
            guard let page = document.page(at: index) else { throw PDFDocumentError.invalidPageRange }
            page.rotation = (page.rotation + 90) % 360
        case .rotateCounterClockwise(let index):
            guard let page = document.page(at: index) else { throw PDFDocumentError.invalidPageRange }
            page.rotation = (page.rotation + 270) % 360
        case .insertBlank(let afterIndex):
            let size = document.page(at: max(0, min(afterIndex, document.pageCount - 1)))?.bounds(for: .mediaBox).size
                ?? CGSize(width: 612, height: 792)
            guard let blank = makeBlankPage(size: size) else { throw PDFDocumentError.emptyDocument }
            let insertAt = max(0, min(afterIndex + 1, document.pageCount))
            document.insert(blank, at: insertAt)
        case .duplicate(let index):
            guard let page = document.page(at: index), let copy = page.copy() as? PDFPage else {
                throw PDFDocumentError.invalidPageRange
            }
            document.insert(copy, at: index + 1)
        case .delete(let index):
            guard document.pageCount > 1 else { throw PDFDocumentError.cannotDeleteLastPage }
            guard index >= 0 && index < document.pageCount else { throw PDFDocumentError.invalidPageRange }
            document.removePage(at: index)
        case .move(let fromIndex, let toIndex):
            guard fromIndex >= 0, fromIndex < document.pageCount,
                  toIndex >= 0, toIndex < document.pageCount,
                  fromIndex != toIndex,
                  let page = document.page(at: fromIndex) else {
                return
            }
            document.removePage(at: fromIndex)
            document.insert(page, at: toIndex)
        case .merge(let url, let afterIndex):
            guard let other = PDFDocument(url: url), other.pageCount > 0 else {
                throw PDFDocumentError.unreadableFile(url)
            }
            var insertAt = max(0, min(afterIndex + 1, document.pageCount))
            for idx in 0..<other.pageCount {
                if let page = other.page(at: idx), let copy = page.copy() as? PDFPage {
                    document.insert(copy, at: insertAt)
                    insertAt += 1
                }
            }
        case .extract(let indices, let destinationURL):
            let sorted = indices.filter { $0 >= 0 && $0 < document.pageCount }.sorted()
            guard !sorted.isEmpty else { throw PDFDocumentError.invalidPageRange }
            let extracted = PDFDocument()
            for (destIdx, srcIdx) in sorted.enumerated() {
                if let page = document.page(at: srcIdx), let copy = page.copy() as? PDFPage {
                    extracted.insert(copy, at: destIdx)
                }
            }
            guard extracted.write(to: destinationURL) else {
                throw PDFDocumentError.writeFailed(destinationURL)
            }
        }
    }

    public func save(_ document: PDFDocument, to url: URL) throws {
        // Write atomically via a temporary sibling file so a failure never truncates the user's original.
        let tempURL = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).foliopdf.tmp")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        guard document.write(to: tempURL) else {
            throw PDFDocumentError.writeFailed(url)
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: url)
        }
    }

    public func thumbnail(for page: PDFPage, size: CGSize) -> NSImage {
        page.thumbnail(of: size, for: .cropBox)
    }
}
