import AppKit
import FolioPDFCore
import SwiftUI
import UniformTypeIdentifiers

struct StampLibrarySheet: View {
    @ObservedObject var controller: DocumentSessionController
    @ObservedObject var library: StampSignatureLibrary
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, CaseIterable, Identifiable {
        case saved = "Saved Stamps"
        case create = "Create Stamp"
        var id: String { rawValue }
    }

    @State private var selectedTab: Tab = .saved

    // Import state
    @State private var pendingRawImageData: Data?
    @State private var importName: String = ""
    @State private var removeBackground: Bool = true
    @State private var sensitivity: Double = 0.55

    // Generator state
    @State private var stampName: String = "홍길동인"
    @State private var stampShape: StampShape = .circle
    @State private var stampColor: Color = Color(red: 0.82, green: 0.12, blue: 0.12)

    private let inkSwatches: [Color] = [
        Color(red: 0.82, green: 0.12, blue: 0.12),
        Color(red: 0.68, green: 0.08, blue: 0.10),
        Color(red: 0.90, green: 0.22, blue: 0.14),
        Color(red: 0.11, green: 0.35, blue: 0.82),
        .black
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.space4) {
            HStack {
                Text("Stamps")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Picker("Mode", selection: $selectedTab) {
                ForEach(Tab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if selectedTab == .saved {
                savedStampsTab
            } else {
                createStampTab
            }
        }
        .padding(DesignTokens.space4)
        .frame(width: 540)
    }

    private var savedStampsTab: some View {
        VStack(alignment: .leading, spacing: DesignTokens.space4) {
            HStack {
                Button {
                    promptImportStamp()
                } label: {
                    Label("Choose Stamp Image…", systemImage: "photo.badge.plus")
                }
                .buttonStyle(.bordered)
                Spacer()
                Text("Stored locally on your Mac")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let raw = pendingRawImageData {
                importPreviewCard(rawData: raw)
            }

            Divider()

            if library.savedStamps.isEmpty {
                VStack(spacing: DesignTokens.space2) {
                    Image(systemName: "seal")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                    Text("No saved stamps yet")
                        .font(.subheadline.weight(.medium))
                    Text("Import a stamp photo (white/gray backgrounds are removed automatically) or generate a Korean seal in the Create Stamp tab.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, DesignTokens.space6)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: DesignTokens.space3)], spacing: DesignTokens.space3) {
                        ForEach(library.savedStamps) { stamp in
                            savedStampCard(stamp)
                        }
                    }
                    .padding(.vertical, DesignTokens.space1)
                }
                .frame(maxHeight: 240)
            }
        }
    }

    private func importPreviewCard(rawData: Data) -> some View {
        let previewData = removeBackground
            ? (StampImageProcessor.removeLightBackground(from: rawData, sensitivity: sensitivity) ?? rawData)
            : rawData

        return HStack(spacing: DesignTokens.space4) {
            checkerboardPreview(pngData: previewData)
                .frame(width: 96, height: 96)

            VStack(alignment: .leading, spacing: DesignTokens.space2) {
                TextField("Stamp name (e.g. Corporate Seal)", text: $importName)
                    .textFieldStyle(.roundedBorder)

                Toggle("Remove light background", isOn: $removeBackground)
                    .font(.caption)

                if removeBackground {
                    HStack(spacing: DesignTokens.space2) {
                        Text("Sensitivity")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Slider(value: $sensitivity, in: 0.15...0.90)
                    }
                }

                HStack(spacing: DesignTokens.space2) {
                    Button("Cancel") {
                        pendingRawImageData = nil
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Button("Save & Place") {
                        do {
                            let saved = try library.importStamp(
                                name: importName.isEmpty ? "Stamp" : importName,
                                imageData: rawData,
                                removeBackground: removeBackground,
                                sensitivity: sensitivity
                            )
                            controller.queueAssetPlacement(pngData: saved.pngData, isSignature: false, defaultWidth: 72)
                            pendingRawImageData = nil
                            dismiss()
                        } catch {
                            controller.errorMessage = error.localizedDescription
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
        .padding(DesignTokens.space3)
        .background(DesignTokens.surfaceSubtle)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium)
                .stroke(DesignTokens.borderSubtle, lineWidth: 1)
        )
    }

    private func savedStampCard(_ stamp: SavedStamp) -> some View {
        VStack(spacing: DesignTokens.space1) {
            ZStack(alignment: .topTrailing) {
                checkerboardPreview(pngData: stamp.pngData)
                    .frame(height: 84)
                    .frame(maxWidth: .infinity)
                    .onTapGesture {
                        controller.queueAssetPlacement(pngData: stamp.pngData, isSignature: false, defaultWidth: 72)
                        dismiss()
                    }

                Button {
                    library.deleteStamp(stamp)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(DesignTokens.space1)
                }
                .buttonStyle(.plain)
            }

            Text(stamp.name)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var createStampTab: some View {
        let generated = StampImageProcessor.renderKoreanStampPNG(
            name: stampName,
            shape: stampShape,
            color: RGBAColor(nsColor: NSColor(stampColor))
        )

        return HStack(alignment: .top, spacing: DesignTokens.space6) {
            VStack(spacing: DesignTokens.space2) {
                checkerboardPreview(pngData: generated)
                    .frame(width: 148, height: 148)
                Text("Transparent PNG")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: DesignTokens.space3) {
                VStack(alignment: .leading, spacing: DesignTokens.space1) {
                    Text("Name")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("홍길동인", text: $stampName)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: DesignTokens.space1) {
                    Text("Shape")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Picker("Shape", selection: $stampShape) {
                        ForEach(StampShape.allCases) { shape in
                            Text(shape.label).tag(shape)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                VStack(alignment: .leading, spacing: DesignTokens.space1) {
                    Text("Ink Color")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    HStack(spacing: DesignTokens.space2) {
                        ColorPicker("Ink", selection: $stampColor, supportsOpacity: false)
                            .labelsHidden()
                        ForEach(Array(inkSwatches.enumerated()), id: \.offset) { _, swatch in
                            Circle()
                                .fill(swatch)
                                .frame(width: 18, height: 18)
                                .overlay(Circle().stroke(DesignTokens.borderSubtle, lineWidth: 0.75))
                                .onTapGesture { stampColor = swatch }
                        }
                    }
                }

                Spacer()

                HStack {
                    Spacer()
                    Button("Save & Place") {
                        do {
                            let saved = try library.createKoreanStamp(
                                name: stampName,
                                shape: stampShape,
                                color: RGBAColor(nsColor: NSColor(stampColor))
                            )
                            controller.queueAssetPlacement(pngData: saved.pngData, isSignature: false, defaultWidth: 72)
                            dismiss()
                        } catch {
                            controller.errorMessage = error.localizedDescription
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(stampName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, DesignTokens.space2)
    }

    private func checkerboardPreview(pngData: Data?) -> some View {
        ZStack {
            Canvas { context, size in
                let cell: CGFloat = 8
                let rows = Int(ceil(size.height / cell))
                let cols = Int(ceil(size.width / cell))
                for r in 0..<rows {
                    for c in 0..<cols {
                        let isLight = (r + c).isMultiple(of: 2)
                        let rect = CGRect(x: CGFloat(c) * cell, y: CGFloat(r) * cell, width: cell, height: cell)
                        context.fill(Path(rect), with: .color(isLight ? Color.white : Color(white: 0.90)))
                    }
                }
            }
            if let pngData, let nsImage = NSImage(data: pngData) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(DesignTokens.space2)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusSmall))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusSmall)
                .stroke(DesignTokens.borderSubtle, lineWidth: 1)
        )
    }

    private func promptImportStamp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            pendingRawImageData = data
            importName = url.deletingPathExtension().lastPathComponent
        }
    }
}
