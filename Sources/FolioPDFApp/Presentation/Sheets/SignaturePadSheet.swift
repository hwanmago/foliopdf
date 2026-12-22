import AppKit
import FolioPDFCore
import SwiftUI

struct SignaturePadSheet: View {
    @ObservedObject var controller: DocumentSessionController
    @ObservedObject var library: StampSignatureLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var strokes: [[CGPoint]] = []
    @State private var activeStroke: [CGPoint] = []
    @State private var inkColor: Color = .black

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.space4) {
            HStack {
                Text("Signature")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            // Drawing pad
            ZStack {
                RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium)
                    .fill(Color.white)
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium)
                            .stroke(DesignTokens.borderSubtle, lineWidth: 1)
                    )

                Canvas { context, _ in
                    for stroke in strokes + [activeStroke] {
                        guard stroke.count >= 2 else { continue }
                        var path = Path()
                        path.move(to: stroke[0])
                        for pt in stroke.dropFirst() {
                            path.addLine(to: pt)
                        }
                        context.stroke(path, with: .color(inkColor), style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            activeStroke.append(value.location)
                        }
                        .onEnded { _ in
                            if activeStroke.count >= 2 {
                                strokes.append(activeStroke)
                            }
                            activeStroke = []
                        }
                )

                if strokes.isEmpty && activeStroke.isEmpty {
                    Text("Sign here using your trackpad or mouse")
                        .font(.subheadline)
                        .foregroundStyle(.secondary.opacity(0.7))
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 160)

            HStack(spacing: DesignTokens.space2) {
                ColorPicker("Ink", selection: $inkColor, supportsOpacity: false)
                    .labelsHidden()
                Button("Clear") {
                    strokes.removeAll()
                    activeStroke.removeAll()
                }
                .disabled(strokes.isEmpty && activeStroke.isEmpty)
                Spacer()
                Button("Save & Place") {
                    if let data = renderSignaturePNG(size: CGSize(width: 480, height: 160)) {
                        do {
                            let saved = try library.saveSignature(pngData: data)
                            controller.queueAssetPlacement(pngData: saved.pngData, isSignature: true, defaultWidth: 150)
                            dismiss()
                        } catch {
                            controller.errorMessage = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(strokes.isEmpty)
            }

            if !library.savedSignatures.isEmpty {
                Divider()
                Text("Saved Signatures")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DesignTokens.space2) {
                        ForEach(library.savedSignatures) { sig in
                            ZStack(alignment: .topTrailing) {
                                Group {
                                    if let nsImg = NSImage(data: sig.pngData) {
                                        Image(nsImage: nsImg)
                                            .resizable()
                                            .aspectRatio(contentMode: .fit)
                                            .padding(DesignTokens.space2)
                                    }
                                }
                                .frame(width: 120, height: 48)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusSmall))
                                .overlay(
                                    RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusSmall)
                                        .stroke(DesignTokens.borderSubtle, lineWidth: 1)
                                )
                                .onTapGesture {
                                    controller.queueAssetPlacement(pngData: sig.pngData, isSignature: true, defaultWidth: 150)
                                    dismiss()
                                }

                                Button {
                                    library.deleteSignature(sig)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .padding(2)
                            }
                        }
                    }
                }
            }
        }
        .padding(DesignTokens.space4)
        .frame(width: 520)
    }

    private func renderSignaturePNG(size: CGSize) -> Data? {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * 2),
            pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        guard let rep, let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let cg = ctx.cgContext
        cg.scaleBy(x: 2, y: 2)
        cg.clear(CGRect(origin: .zero, size: size))
        cg.setStrokeColor(NSColor(inkColor).cgColor)
        cg.setLineWidth(3.0)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)

        // Flip Y from SwiftUI Canvas (top-left) to bitmap (bottom-left)
        for stroke in strokes {
            guard stroke.count >= 2 else { continue }
            cg.beginPath()
            cg.move(to: CGPoint(x: stroke[0].x, y: size.height - stroke[0].y))
            for pt in stroke.dropFirst() {
                cg.addLine(to: CGPoint(x: pt.x, y: size.height - pt.y))
            }
            cg.strokePath()
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
