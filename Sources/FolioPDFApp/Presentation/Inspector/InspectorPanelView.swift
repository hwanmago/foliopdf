import FolioPDFCore
import SwiftUI

struct InspectorPanelView: View {
    @ObservedObject var controller: DocumentSessionController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.space4) {
                if let textBlock = controller.selectedTextBlock, !textBlock.isDeleted {
                    TextStyleInspectorSection(controller: controller, block: textBlock)
                } else if let annotation = controller.selectedAnnotation {
                    annotationInspector(annotation)
                } else {
                    toolAndMetadataInspector
                }
            }
            .padding(DesignTokens.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: DesignTokens.inspectorWidth)
        .background(DesignTokens.inspectorBackground)
    }

    @ViewBuilder
    private func annotationInspector(_ item: AnnotationItem) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.space4) {
            Text(title(for: item))
                .font(.headline)

            switch item {
            case .stickyNote(let note):
                VStack(alignment: .leading, spacing: DesignTokens.space2) {
                    Text("Note Text")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextEditor(text: Binding(
                        get: { note.text },
                        set: { newVal in
                            var updated = note
                            updated.text = newVal
                            controller.updateAnnotation(.stickyNote(updated))
                        }
                    ))
                    .frame(height: 120)
                    .padding(DesignTokens.space1)
                    .background(DesignTokens.surfaceSubtle)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusSmall))
                    .overlay(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusSmall).stroke(DesignTokens.borderSubtle, lineWidth: 1))
                }
            case .ink(let stroke):
                VStack(alignment: .leading, spacing: DesignTokens.space2) {
                    ColorPicker("Stroke Color", selection: Binding(
                        get: { Color(nsColor: stroke.color.nsColor) },
                        set: { newVal in
                            var updated = stroke
                            updated.color = RGBAColor(nsColor: NSColor(newVal))
                            controller.updateAnnotation(.ink(updated))
                        }
                    ))
                    Slider(value: Binding(
                        get: { stroke.lineWidth },
                        set: { newVal in
                            var updated = stroke
                            updated.lineWidth = newVal
                            controller.updateAnnotation(.ink(updated))
                        }
                    ), in: 0.5...18) {
                        Text("Width")
                    }
                }
            case .shape(let shape):
                VStack(alignment: .leading, spacing: DesignTokens.space2) {
                    ColorPicker("Stroke Color", selection: Binding(
                        get: { Color(nsColor: shape.strokeColor.nsColor) },
                        set: { newVal in
                            var updated = shape
                            updated.strokeColor = RGBAColor(nsColor: NSColor(newVal))
                            controller.updateAnnotation(.shape(updated))
                        }
                    ))
                    Slider(value: Binding(
                        get: { shape.lineWidth },
                        set: { newVal in
                            var updated = shape
                            updated.lineWidth = newVal
                            controller.updateAnnotation(.shape(updated))
                        }
                    ), in: 0.5...16) {
                        Text("Width")
                    }
                }
            case .redaction:
                Text("This area will be permanently removed from the PDF text stream and covered with solid black when saved.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .image(let img):
                let aspect = img.bounds.width > 0 ? img.bounds.height / img.bounds.width : 1.0
                VStack(alignment: .leading, spacing: DesignTokens.space3) {
                    Text(img.isSignature ? "Placed signature image" : "Placed stamp or image")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: DesignTokens.space1) {
                        HStack {
                            Text("Size")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(round(img.bounds.width))) × \(Int(round(img.bounds.height))) pt")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: Binding(
                            get: { Double(img.bounds.width) },
                            set: { newWidth in
                                let w = CGFloat(newWidth)
                                let h = max(16, w * aspect)
                                var updated = img
                                updated.bounds = CGRect(
                                    x: img.bounds.midX - w / 2,
                                    y: img.bounds.midY - h / 2,
                                    width: w,
                                    height: h
                                )
                                controller.updateAnnotation(.image(updated), recordUndo: false)
                            }
                        ), in: 20...360)
                    }

                    Button {
                        controller.removeBackgroundFromSelectedImage()
                    } label: {
                        Label("Remove Light Background", systemImage: "checkerboard.rectangle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }

            Divider()

            Button(role: .destructive) {
                controller.deleteSelectedItem()
            } label: {
                Label("Delete Item", systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    private var toolAndMetadataInspector: some View {
        VStack(alignment: .leading, spacing: DesignTokens.space4) {
            if controller.activeTool == .ink || controller.activeTool == .rectangle || controller.activeTool == .ellipse || controller.activeTool == .arrow {
                VStack(alignment: .leading, spacing: DesignTokens.space3) {
                    Text("Drawing Style")
                        .font(.headline)
                    ColorPicker("Stroke Color", selection: Binding(
                        get: { Color(nsColor: controller.activeStrokeColor.nsColor) },
                        set: { controller.activeStrokeColor = RGBAColor(nsColor: NSColor($0)) }
                    ))
                    VStack(alignment: .leading, spacing: DesignTokens.space1) {
                        Text("Line Width (\(String(format: "%.1f", controller.activeLineWidth)) pt)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $controller.activeLineWidth, in: 0.5...16)
                    }
                }
                Divider()
            }

            VStack(alignment: .leading, spacing: DesignTokens.space3) {
                Text("Document Info")
                    .font(.headline)

                metadataField("Title", text: metadataBinding(\.title))
                metadataField("Author", text: metadataBinding(\.author))
                metadataField("Subject", text: metadataBinding(\.subject))
                metadataField("Keywords", text: metadataBinding(\.keywords))
            }

            Divider()

            VStack(alignment: .leading, spacing: DesignTokens.space2) {
                Text("Quick Tips")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("Click any dashed box in Edit Text mode to edit directly in place. Drag a box to move it, or press Escape to finish.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Bold headings, dates, and scanned text are detected automatically. You can also drag a rectangle over any unboxed area to cover and edit it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func metadataField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.space1) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            TextField(label, text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func metadataBinding(_ keyPath: WritableKeyPath<DocumentMetadata, String>) -> Binding<String> {
        Binding(
            get: { controller.metadata[keyPath: keyPath] },
            set: { newValue in
                var copy = controller.metadata
                copy[keyPath: keyPath] = newValue
                controller.updateMetadata(copy)
            }
        )
    }

    private func title(for item: AnnotationItem) -> String {
        switch item {
        case .ink: return "Freehand Drawing"
        case .shape(let s): return s.kind.rawValue.capitalized
        case .stickyNote: return "Sticky Note"
        case .redaction: return "Permanent Redaction"
        case .image(let img): return img.isSignature ? "Signature" : "Image"
        }
    }
}
