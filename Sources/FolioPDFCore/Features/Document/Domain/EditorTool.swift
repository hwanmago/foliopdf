import Foundation

public enum EditorTool: String, CaseIterable, Identifiable, Sendable {
    case select
    case editText
    case addText
    case highlight
    case underline
    case strikeOut
    case ink
    case rectangle
    case ellipse
    case arrow
    case stickyNote
    case redact
    case signature
    case image

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .select: return "Select"
        case .editText: return "Edit Text"
        case .addText: return "Add Text"
        case .highlight: return "Highlight"
        case .underline: return "Underline"
        case .strikeOut: return "Strikeout"
        case .ink: return "Draw"
        case .rectangle: return "Rectangle"
        case .ellipse: return "Ellipse"
        case .arrow: return "Arrow"
        case .stickyNote: return "Note"
        case .redact: return "Redact"
        case .signature: return "Sign"
        case .image: return "Image"
        }
    }

    public var systemImage: String {
        switch self {
        case .select: return "cursorarrow"
        case .editText: return "character.cursor.ibeam"
        case .addText: return "textbox"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .strikeOut: return "strikethrough"
        case .ink: return "pencil.tip"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .stickyNote: return "note.text"
        case .redact: return "eye.slash"
        case .signature: return "signature"
        case .image: return "photo"
        }
    }

    public var isMarkupSelectionTool: Bool {
        self == .highlight || self == .underline || self == .strikeOut
    }

    public var markupKind: MarkupKind? {
        switch self {
        case .highlight: return .highlight
        case .underline: return .underline
        case .strikeOut: return .strikeOut
        default: return nil
        }
    }
}
