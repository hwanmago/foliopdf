import AppKit
import FolioPDFCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct FolioPDFApp: App {
    @StateObject private var controller = DocumentSessionController()

    var body: some Scene {
        WindowGroup {
            EditorWorkspaceView(controller: controller)
                .navigationTitle(controller.isDirty ? "\(controller.displayTitle) — Edited" : controller.displayTitle)
                .onOpenURL { url in
                    if url.pathExtension.lowercased() == "pdf" {
                        controller.openDocument(at: url)
                    }
                }
                .onAppear {
                    // Handle command-line PDF path argument when launched directly.
                    let args = CommandLine.arguments.dropFirst()
                    if let path = args.first(where: { $0.lowercased().hasSuffix(".pdf") }),
                       FileManager.default.fileExists(atPath: path) {
                        controller.openDocument(at: URL(fileURLWithPath: path))
                    }
                }
        }
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Blank PDF") {
                    controller.newBlankDocument()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Open PDF…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.pdf]
                    panel.allowsMultipleSelection = false
                    if panel.runModal() == .OK, let url = panel.url {
                        controller.openDocument(at: url)
                    }
                }
                .keyboardShortcut("o", modifiers: .command)
            }

            CommandGroup(replacing: .saveItem) {
                Button("Save") {
                    if let url = controller.documentURL {
                        controller.saveDocument(to: url)
                    } else {
                        saveAs()
                    }
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(controller.document == nil)

                Button("Save As…") {
                    saveAs()
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(controller.document == nil)
            }

            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { controller.undo() }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!controller.canUndo)
                Button("Redo") { controller.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!controller.canRedo)
            }

            CommandMenu("Edit Text") {
                Button("Edit Text Mode") {
                    controller.activeTool = .editText
                    controller.ensureTextBlocksDetected(for: controller.currentPageIndex)
                }
                .keyboardShortcut("e", modifiers: .command)

                Button("Add Text Mode") {
                    controller.activeTool = .addText
                }
                .keyboardShortcut("t", modifiers: .command)

                Button("Run Korean/English OCR on Page") {
                    controller.runOCR(onCurrentPage: true)
                }
                .disabled(controller.document == nil || controller.isBusy)

                Divider()

                Button("Find…") {
                    controller.isSearchVisible = true
                }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(controller.document == nil)
            }

            CommandMenu("View") {
                Button("Zoom In") { controller.zoomIn() }
                    .keyboardShortcut("+", modifiers: .command)
                Button("Zoom Out") { controller.zoomOut() }
                    .keyboardShortcut("-", modifiers: .command)
                Button("Actual Size") { controller.resetZoom() }
                    .keyboardShortcut("0", modifiers: .command)
            }
        }
    }

    private func saveAs() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = controller.displayTitle
        if panel.runModal() == .OK, let url = panel.url {
            controller.saveDocument(to: url)
        }
    }
}
