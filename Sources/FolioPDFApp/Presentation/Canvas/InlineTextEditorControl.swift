import AppKit
import FolioPDFCore

/// Live WYSIWYG AppKit text editor positioned directly over a PDF text block.
/// Uses a real `NSTextView` so Korean Hangul IME composition works natively.
final class InlineTextEditorControl: NSView, NSTextViewDelegate {
    private let scrollView = NSScrollView()
    let textView = NSTextView()
    private let onTextChange: (String) -> Void
    private let onCommit: () -> Void
    private var isProgrammaticUpdate = false
    private var lastAppliedStyle: TextStyle?
    private var lastAppliedBackground: BackgroundFillMode?
    private var lastAppliedScale: CGFloat?

    init(
        frame: NSRect,
        initialText: String,
        style: TextStyle,
        backgroundFill: BackgroundFillMode,
        scale: CGFloat,
        onTextChange: @escaping (String) -> Void,
        onCommit: @escaping () -> Void
    ) {
        self.onTextChange = onTextChange
        self.onCommit = onCommit
        super.init(frame: frame)
        wantsLayer = true
        layer?.borderWidth = 1.5
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        layer?.cornerRadius = 2

        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = true
        scrollView.borderType = .noBorder
        scrollView.frame = bounds
        scrollView.autoresizingMask = [.width, .height]

        textView.frame = bounds
        textView.minSize = NSSize(width: 24, height: 18)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 0, height: 0)
        textView.textContainer?.lineFragmentPadding = 1
        textView.textContainer?.widthTracksTextView = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.delegate = self

        scrollView.documentView = textView
        addSubview(scrollView)

        apply(text: initialText, style: style, backgroundFill: backgroundFill, scale: scale)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(text: String, style: TextStyle, backgroundFill: BackgroundFillMode, scale: CGFloat) {
        let styleChanged = lastAppliedStyle != style || lastAppliedBackground != backgroundFill || lastAppliedScale != scale
        if styleChanged && !textView.hasMarkedText() {
            let bgColor: NSColor
            if let resolved = backgroundFill.resolvedColor {
                bgColor = resolved.nsColor
            } else {
                bgColor = NSColor.white.withAlphaComponent(0.92)
            }
            scrollView.backgroundColor = bgColor
            textView.backgroundColor = bgColor
            textView.drawsBackground = true

            let font = style.resolveNSFont(forText: text, scale: scale)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = style.alignment.nsTextAlignment
            paragraph.lineHeightMultiple = CGFloat(style.lineSpacing)

            textView.typingAttributes = [
                .font: font,
                .foregroundColor: style.textColor.nsColor,
                .paragraphStyle: paragraph
            ]
            textView.font = font
            textView.textColor = style.textColor.nsColor
            textView.alignment = style.alignment.nsTextAlignment
            lastAppliedStyle = style
            lastAppliedBackground = backgroundFill
            lastAppliedScale = scale
        }

        if textView.string != text && !textView.hasMarkedText() {
            isProgrammaticUpdate = true
            let selected = textView.selectedRange()
            textView.string = text
            let safeLoc = min(selected.location, (text as NSString).length)
            textView.setSelectedRange(NSRange(location: safeLoc, length: 0))
            isProgrammaticUpdate = false
        }
    }

    func focusAndSelectAll() {
        window?.makeFirstResponder(textView)
        textView.selectAll(nil)
    }

    func textDidChange(_ notification: Notification) {
        guard !isProgrammaticUpdate else { return }
        onTextChange(textView.string)
    }

    func textDidEndEditing(_ notification: Notification) {
        guard !isProgrammaticUpdate else { return }
        onTextChange(textView.string)
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onCommit()
            return true
        }
        return false
    }
}
