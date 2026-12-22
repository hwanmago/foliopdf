import AppKit
import FolioPDFCore
import SwiftUI
import UniformTypeIdentifiers

struct EditorToolbarView: View {
    @ObservedObject var controller: DocumentSessionController
    @Binding var showSignatureSheet: Bool
    @Binding var showStampSheet: Bool
    let onOpen: () -> Void
    let onSave: () -> Void
    let onSaveAs: () -> Void

    private let primaryTools: [EditorTool] = [
        .select, .editText, .addText, .highlight, .ink, .rectangle, .ellipse, .arrow, .stickyNote, .redact
    ]

    var body: some View {
        HStack(spacing: DesignTokens.space2) {
            // File & history actions
            HStack(spacing: DesignTokens.space1) {
                toolbarIconButton(systemName: "folder", help: "Open PDF (⌘O)", action: onOpen)
                saveButton
                toolbarIconButton(systemName: "square.and.arrow.down.on.square", help: "Save As… (⇧⌘S)", action: onSaveAs)
                Divider().frame(height: 18).padding(.horizontal, DesignTokens.space1)
                toolbarIconButton(systemName: "arrow.uturn.backward", help: "Undo (⌘Z)", isDisabled: !controller.canUndo) {
                    controller.undo()
                }
                toolbarIconButton(systemName: "arrow.uturn.forward", help: "Redo (⇧⌘Z)", isDisabled: !controller.canRedo) {
                    controller.redo()
                }
            }

            Divider().frame(height: 18)

            // Main editing tool rail (hidden horizontal scrollbar)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DesignTokens.space1) {
                    ForEach(primaryTools) { tool in
                        toolButton(tool)
                    }

                    toolbarIconButton(systemName: "signature", help: "Signature Library") {
                        showSignatureSheet = true
                    }

                    toolbarIconButton(systemName: "seal", help: "Stamp Library & Generator") {
                        showStampSheet = true
                    }

                    toolbarIconButton(systemName: "photo", help: "Insert Image") {
                        promptImageInsert()
                    }
                }
            }

            Divider().frame(height: 18)

            // Offline Korean/English OCR trigger
            Button {
                controller.runOCR(onCurrentPage: true)
            } label: {
                Label("OCR", systemImage: "text.viewfinder")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(controller.isBusy)
            .help("Recognize Korean & English text on this page offline")

            // Zoom controls
            HStack(spacing: DesignTokens.space1) {
                toolbarIconButton(systemName: "minus.magnifyingglass", help: "Zoom Out (⌘-)") { controller.zoomOut() }
                Text("\(Int(round(controller.zoomFactor * 100)))%")
                    .font(.caption.monospacedDigit())
                    .frame(minWidth: 38)
                toolbarIconButton(systemName: "plus.magnifyingglass", help: "Zoom In (⌘+)") { controller.zoomIn() }
            }

            toolbarIconButton(systemName: "magnifyingglass", help: "Find (⌘F)") {
                controller.isSearchVisible.toggle()
                if !controller.isSearchVisible { controller.clearSearch() }
            }
        }
        .padding(.horizontal, DesignTokens.space3)
        .padding(.vertical, DesignTokens.space2)
        .background(DesignTokens.inspectorBackground)
    }

    @ViewBuilder
    private var saveButton: some View {
        if controller.isDirty {
            Button(action: onSave) {
                Label("Save", systemImage: "square.and.arrow.down")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(controller.isBusy)
            .help("Save PDF (⌘S)")
        } else {
            Button(action: onSave) {
                Label("Save", systemImage: "square.and.arrow.down")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(controller.isBusy)
            .help("Save PDF (⌘S)")
        }
    }

    private func toolButton(_ tool: EditorTool) -> some View {
        let isActive = controller.activeTool == tool
        return Button {
            controller.endEditingTextBlock()
            controller.activeTool = tool
            if tool == .editText || tool == .addText {
                controller.ensureTextBlocksDetected(for: controller.currentPageIndex)
            }
        } label: {
            Image(systemName: tool.systemImage)
                .font(.system(size: 13, weight: isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? Color.white : .primary)
                .frame(width: 28, height: 26)
                .background(isActive ? DesignTokens.selectionAccent : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusSmall))
        }
        .buttonStyle(.plain)
        .help(tool.label)
    }

    private func toolbarIconButton(
        systemName: String,
        help: String,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13))
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .foregroundStyle(isDisabled ? .tertiary : .primary)
        .help(help)
    }

    private func promptImageInsert() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            controller.queueImagePlacement(from: url)
        }
    }
}
