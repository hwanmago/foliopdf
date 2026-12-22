import CoreGraphics
import Foundation

/// Pure coordinate conversion helpers between PDF page space (bottom-left origin),
/// normalized Vision boxes (0...1, bottom-left origin), and top-left image space.
public enum CoordinateMapper {
    public static func visionBoxToPDFRect(
        _ normalizedBox: CGRect,
        pageBounds: CGRect
    ) -> CGRect {
        let x = pageBounds.origin.x + normalizedBox.origin.x * pageBounds.width
        let y = pageBounds.origin.y + normalizedBox.origin.y * pageBounds.height
        let width = normalizedBox.width * pageBounds.width
        let height = normalizedBox.height * pageBounds.height
        return CGRect(x: x, y: y, width: width, height: height)
    }

    public static func pdfRectToBitmapRect(
        _ pdfRect: CGRect,
        pageBounds: CGRect,
        bitmapSize: CGSize
    ) -> CGRect {
        guard pageBounds.width > 0, pageBounds.height > 0 else { return .zero }
        let scaleX = bitmapSize.width / pageBounds.width
        let scaleY = bitmapSize.height / pageBounds.height
        let x = (pdfRect.minX - pageBounds.minX) * scaleX
        let width = pdfRect.width * scaleX
        let height = pdfRect.height * scaleY
        // Bitmap buffer row 0 is the top edge (flipped relative to PDF bottom-left).
        let yFromTop = (pageBounds.maxY - pdfRect.maxY) * scaleY
        return CGRect(x: x, y: yFromTop, width: width, height: height)
    }

    /// Computes the affine transform that maps PDF content-stream user space
    /// into unrotated page space relative to MediaBox origin.
    public static func normalizedPageTransform(
        mediaBox: CGRect,
        rotation: Int
    ) -> CGAffineTransform {
        let angle = ((rotation % 360) + 360) % 360
        switch angle {
        case 90:
            return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: -mediaBox.minY, ty: mediaBox.maxX)
        case 180:
            return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: mediaBox.maxX, ty: mediaBox.maxY)
        case 270:
            return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: mediaBox.maxY, ty: -mediaBox.minX)
        default:
            return CGAffineTransform.identity
        }
    }
}
