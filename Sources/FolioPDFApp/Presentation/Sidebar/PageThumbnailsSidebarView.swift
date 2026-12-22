import AppKit
import FolioPDFCore
import SwiftUI
import UniformTypeIdentifiers

struct PageThumbnailsSidebarView: View {
    @ObservedObject var controller: DocumentSessionController
    @State private var draggedPageIndex: Int?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                LazyVStack(spacing: DesignTokens.space3) {
                    ForEach(0..<controller.pageCount, id: \.self) { index in
                        thumbnailCell(index: index)
                            .onDrag {
                                draggedPageIndex = index
                                return NSItemProvider(object: String(index) as NSString)
                            }
                            .onDrop(of: [UTType.text], delegate: PageReorderDropDelegate(
                                targetIndex: index,
                                draggedIndex: $draggedPageIndex,
                                controller: controller
                            ))
                    }
                }
                .padding(.vertical, DesignTokens.space3)
                .padding(.horizontal, DesignTokens.space2)
            }
            .id(controller.thumbnailRevision)
            Divider()
            bottomActions
        }
        .frame(width: DesignTokens.sidebarWidth)
        .background(DesignTokens.sidebarBackground)
    }

    private var header: some View {
        HStack {
            Text("Pages")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Text("\(controller.pageCount)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, DesignTokens.space3)
        .padding(.vertical, DesignTokens.space2)
    }

    private func thumbnailCell(index: Int) -> some View {
        let isSelected = index == controller.currentPageIndex
        return VStack(spacing: DesignTokens.space1) {
            Group {
                if let image = controller.thumbnail(forPageAt: index, size: CGSize(width: 124, height: 160)) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 108, height: 140)
                }
            }
            .frame(maxWidth: 128, maxHeight: 164)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(isSelected ? DesignTokens.selectionAccent : DesignTokens.borderSubtle, lineWidth: isSelected ? 2 : 0.75)
            )
            .shadow(color: .black.opacity(isSelected ? 0.16 : 0.08), radius: 3, x: 0, y: 1)

            Text("\(index + 1)")
                .font(.caption2.monospacedDigit().weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? DesignTokens.selectionAccent : .secondary)
        }
        .padding(.horizontal, DesignTokens.space2)
        .padding(.vertical, DesignTokens.space1)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            controller.currentPageIndex = index
            controller.ensureTextBlocksDetected(for: index)
        }
        .contextMenu {
            Button("Rotate Right") { controller.performPageOperation(.rotateClockwise(pageIndex: index)) }
            Button("Rotate Left") { controller.performPageOperation(.rotateCounterClockwise(pageIndex: index)) }
            Divider()
            Button("Insert Blank After") { controller.performPageOperation(.insertBlank(afterIndex: index)) }
            Button("Duplicate Page") { controller.performPageOperation(.duplicate(pageIndex: index)) }
            Button("Extract This Page…") { promptExtract(pageIndex: index) }
            Divider()
            Button("Delete Page", role: .destructive) {
                controller.performPageOperation(.delete(pageIndex: index))
            }
            .disabled(controller.pageCount <= 1)
        }
    }

    private var bottomActions: some View {
        HStack(spacing: DesignTokens.space1) {
            Button {
                controller.performPageOperation(.insertBlank(afterIndex: controller.currentPageIndex))
            } label: {
                Image(systemName: "plus.rectangle")
            }
            .help("Insert blank page after current page")

            Button {
                promptMergePDF()
            } label: {
                Image(systemName: "doc.badge.plus")
            }
            .help("Merge another PDF after current page")

            Button {
                controller.performPageOperation(.rotateCounterClockwise(pageIndex: controller.currentPageIndex))
            } label: {
                Image(systemName: "rotate.left")
            }
            .help("Rotate current page left")

            Button {
                controller.performPageOperation(.rotateClockwise(pageIndex: controller.currentPageIndex))
            } label: {
                Image(systemName: "rotate.right")
            }
            .help("Rotate current page right")

            Spacer()

            Button(role: .destructive) {
                controller.performPageOperation(.delete(pageIndex: controller.currentPageIndex))
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(controller.pageCount > 1 ? DesignTokens.destructive : .secondary)
            }
            .disabled(controller.pageCount <= 1)
            .help("Delete current page")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, DesignTokens.space2)
        .padding(.vertical, DesignTokens.space2)
    }

    private func promptMergePDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a PDF to insert after page \(controller.currentPageIndex + 1)."
        if panel.runModal() == .OK, let url = panel.url {
            controller.performPageOperation(.merge(url: url, afterIndex: controller.currentPageIndex))
        }
    }

    private func promptExtract(pageIndex: Int) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "Page-\(pageIndex + 1).pdf"
        if panel.runModal() == .OK, let url = panel.url {
            controller.performPageOperation(.extract(indices: [pageIndex], to: url))
        }
    }
}

private struct PageReorderDropDelegate: DropDelegate {
    let targetIndex: Int
    @Binding var draggedIndex: Int?
    let controller: DocumentSessionController

    func performDrop(info: DropInfo) -> Bool {
        defer { draggedIndex = nil }
        guard let from = draggedIndex, from != targetIndex else { return false }
        controller.performPageOperation(.move(fromIndex: from, toIndex: targetIndex))
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}
