import AppKit
import FolioPDFCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct EditorWorkspaceView: View {
    @ObservedObject var controller: DocumentSessionController
    @State private var pdfViewRef: PDFView?
    @State private var showSignatureSheet = false
    @State private var showStampSheet = false
    @State private var isDropTargeted = false

    var body: some View {
        Group {
            if controller.document == nil {
                emptyWelcomeView
            } else {
                editorLayout
            }
        }
        .frame(minWidth: 980, minHeight: 640)
        .sheet(isPresented: $showSignatureSheet) {
            SignaturePadSheet(controller: controller, library: controller.assetLibrary)
        }
        .sheet(isPresented: $showStampSheet) {
            StampLibrarySheet(controller: controller, library: controller.assetLibrary)
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .alert("Action Failed", isPresented: Binding(
            get: { controller.errorMessage != nil },
            set: { if !$0 { controller.clearMessages() } }
        )) {
            Button("OK", role: .cancel) { controller.clearMessages() }
        } message: {
            Text(controller.errorMessage ?? "")
        }
    }

    private var emptyWelcomeView: some View {
        VStack(spacing: DesignTokens.space6) {
            Spacer()
            VStack(spacing: DesignTokens.space3) {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(DesignTokens.selectionAccent)
                Text("FolioPDF")
                    .font(.largeTitle.weight(.bold))
                Text("Edit PDF text, redact sensitive info, annotate, sign, and run offline Korean/English OCR right on your Mac.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            HStack(spacing: DesignTokens.space3) {
                Button {
                    openPDFDialog()
                } label: {
                    Label("Open PDF…", systemImage: "folder")
                        .padding(.horizontal, DesignTokens.space3)
                        .padding(.vertical, DesignTokens.space1)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    controller.newBlankDocument()
                } label: {
                    Label("New Blank PDF", systemImage: "doc.badge.plus")
                        .padding(.horizontal, DesignTokens.space3)
                        .padding(.vertical, DesignTokens.space1)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }

            RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusLarge)
                .strokeBorder(
                    isDropTargeted ? DesignTokens.selectionAccent : DesignTokens.borderSubtle,
                    style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1, dash: [6, 4])
                )
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusLarge)
                        .fill(isDropTargeted ? DesignTokens.selectionAccent.opacity(0.08) : DesignTokens.surfaceSubtle.opacity(0.5))
                )
                .frame(width: 420, height: 84)
                .overlay(
                    Text("Or drop a PDF file anywhere in this window")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                )
            Spacer()
        }
        .padding(DesignTokens.space6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DesignTokens.inspectorBackground)
    }

    private var editorLayout: some View {
        VStack(spacing: 0) {
            EditorToolbarView(
                controller: controller,
                showSignatureSheet: $showSignatureSheet,
                showStampSheet: $showStampSheet,
                onOpen: openPDFDialog,
                onSave: savePDFAction,
                onSaveAs: saveAsPDFDialog
            )
            Divider()

            if controller.isSearchVisible {
                searchBar
                Divider()
            }

            HStack(spacing: 0) {
                PageThumbnailsSidebarView(controller: controller)
                Divider()
                ZStack {
                    InteractivePDFCanvasView(controller: controller, pdfViewRef: $pdfViewRef)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if controller.isBusy {
                        ProgressView("Processing…")
                            .padding(DesignTokens.space4)
                            .background(.regularMaterial)
                            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium))
                    }
                }
                Divider()
                InspectorPanelView(controller: controller)
            }

            Divider()
            statusBar
        }
    }

    private var searchBar: some View {
        HStack(spacing: DesignTokens.space2) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Find in PDF…", text: Binding(
                get: { controller.searchQuery },
                set: { newQuery in
                    controller.updateSearch(query: newQuery)
                    if let first = controller.searchMatches.first {
                        pdfViewRef?.go(to: first)
                        pdfViewRef?.setCurrentSelection(first, animate: true)
                    }
                }
            ))
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: 260)

            if !controller.searchQuery.isEmpty {
                Text(controller.searchMatches.isEmpty
                     ? "0 matches"
                     : "\(controller.activeSearchMatchIndex + 1) / \(controller.searchMatches.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Button {
                    if let match = controller.stepSearch(forward: false) {
                        pdfViewRef?.go(to: match)
                        pdfViewRef?.setCurrentSelection(match, animate: true)
                    }
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(.borderless)
                .disabled(controller.searchMatches.isEmpty)

                Button {
                    if let match = controller.stepSearch(forward: true) {
                        pdfViewRef?.go(to: match)
                        pdfViewRef?.setCurrentSelection(match, animate: true)
                    }
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.borderless)
                .disabled(controller.searchMatches.isEmpty)
            }

            Spacer()

            Button("Done") {
                controller.isSearchVisible = false
                controller.clearSearch()
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, DesignTokens.space3)
        .padding(.vertical, DesignTokens.space2)
        .background(DesignTokens.surfaceSubtle)
    }

    private var statusBar: some View {
        HStack(spacing: DesignTokens.space3) {
            Text("Page \(controller.currentPageIndex + 1) of \(controller.pageCount)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            if controller.isDirty {
                Text("Edited")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(DesignTokens.selectionAccent)
            }

            if let msg = controller.statusMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text("Mode: \(controller.activeTool.label)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, DesignTokens.space3)
        .padding(.vertical, DesignTokens.space1)
        .background(DesignTokens.sidebarBackground)
    }

    func openPDFDialog() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            controller.openDocument(at: url)
        }
    }

    func savePDFAction() {
        if let url = controller.documentURL {
            controller.saveDocument(to: url)
        } else {
            saveAsPDFDialog()
        }
    }

    func saveAsPDFDialog() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = controller.displayTitle
        if panel.runModal() == .OK, let url = panel.url {
            controller.saveDocument(to: url)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            guard let data = item as? Data,
                  let url = URL(dataRepresentation: data, relativeTo: nil),
                  url.pathExtension.lowercased() == "pdf" else {
                return
            }
            Task { @MainActor in
                controller.openDocument(at: url)
            }
        }
        return true
    }
}
