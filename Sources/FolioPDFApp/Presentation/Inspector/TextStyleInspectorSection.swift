import FolioPDFCore
import SwiftUI

struct TextStyleInspectorSection: View {
    @ObservedObject var controller: DocumentSessionController
    let block: EditableTextBlock

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.space4) {
            Text("Text Block")
                .font(.headline)

            VStack(alignment: .leading, spacing: DesignTokens.space2) {
                Text("Font")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Font", selection: fontFamilyBinding) {
                    ForEach(TextStyle.availableFamilies, id: \.self) { family in
                        Text(displayName(for: family)).tag(family)
                    }
                    if !TextStyle.availableFamilies.contains(block.style.fontFamily) {
                        Text(block.style.fontFamily).tag(block.style.fontFamily)
                    }
                }
                .labelsHidden()
            }

            HStack(spacing: DesignTokens.space2) {
                VStack(alignment: .leading, spacing: DesignTokens.space1) {
                    Text("Size")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Stepper(value: fontSizeBinding, in: 6...144, step: 1) {
                        Text("\(Int(round(block.style.fontSize))) pt")
                            .monospacedDigit()
                            .frame(minWidth: 44, alignment: .leading)
                    }
                }
                Spacer()
                HStack(spacing: DesignTokens.space1) {
                    styleToggle(label: "B", isOn: block.style.isBold, weight: .bold) {
                        controller.updateSelectedTextBlock { $0.style.isBold.toggle() }
                    }
                    styleToggle(label: "I", isOn: block.style.isItalic, weight: .regular) {
                        controller.updateSelectedTextBlock { $0.style.isItalic.toggle() }
                    }
                }
            }

            VStack(alignment: .leading, spacing: DesignTokens.space2) {
                Text("Alignment")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Alignment", selection: alignmentBinding) {
                    Image(systemName: "text.alignleft").tag(TextBlockAlignment.left)
                    Image(systemName: "text.aligncenter").tag(TextBlockAlignment.center)
                    Image(systemName: "text.alignright").tag(TextBlockAlignment.right)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: DesignTokens.space2) {
                Text("Text Color")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                ColorPicker("Text Color", selection: textColorBinding, supportsOpacity: false)
                    .labelsHidden()
                colorSwatchRow { color in
                    controller.updateSelectedTextBlock { $0.style.textColor = RGBAColor(nsColor: NSColor(color)) }
                }
            }

            VStack(alignment: .leading, spacing: DesignTokens.space2) {
                Text("Background Fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Background", selection: bgModeTagBinding) {
                    Text("Auto").tag("auto")
                    Text("None").tag("none")
                    Text("Solid").tag("solid")
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if case .solid(let solidColor) = block.backgroundFill {
                    ColorPicker("Fill Color", selection: Binding(
                        get: { Color(nsColor: solidColor.nsColor) },
                        set: { newValue in
                            controller.updateSelectedTextBlock {
                                $0.backgroundFill = .solid(RGBAColor(nsColor: NSColor(newValue)))
                            }
                        }
                    ), supportsOpacity: false)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: DesignTokens.space2) {
                if block.source != .userAdded && block.isModified {
                    Button {
                        controller.resetSelectedTextBlock()
                    } label: {
                        Label("Reset Original Text", systemImage: "arrow.uturn.backward")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                Button(role: .destructive) {
                    controller.deleteSelectedItem()
                } label: {
                    Label("Delete Text Block", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func styleToggle(label: String, isOn: Bool, weight: Font.Weight, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 13, weight: weight))
                .italic(label == "I")
                .frame(width: 28, height: 26)
                .background(isOn ? DesignTokens.selectionAccent.opacity(0.2) : DesignTokens.surfaceSubtle)
                .foregroundStyle(isOn ? DesignTokens.selectionAccent : .primary)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusSmall))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusSmall)
                        .stroke(isOn ? DesignTokens.selectionAccent : DesignTokens.borderSubtle, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func colorSwatchRow(onPick: @escaping (Color) -> Void) -> some View {
        HStack(spacing: DesignTokens.space2) {
            ForEach(Array(DesignTokens.colorSwatches.enumerated()), id: \.offset) { _, color in
                Circle()
                    .fill(color)
                    .frame(width: 18, height: 18)
                    .overlay(Circle().stroke(DesignTokens.borderSubtle, lineWidth: 0.75))
                    .onTapGesture { onPick(color) }
            }
        }
    }

    private func displayName(for family: String) -> String {
        switch family {
        case "AppleSDGothicNeo": return "Apple SD Gothic Neo"
        case "HelveticaNeue": return "Helvetica Neue"
        case "TimesNewRomanPS": return "Times New Roman"
        case "CourierNewPS": return "Courier New"
        case "NanumGothic": return "Nanum Gothic"
        case "AppleMyungjo": return "Apple Myungjo"
        default: return family
        }
    }

    private var fontFamilyBinding: Binding<String> {
        Binding(
            get: { block.style.fontFamily },
            set: { newVal in controller.updateSelectedTextBlock { $0.style.fontFamily = newVal } }
        )
    }

    private var fontSizeBinding: Binding<Double> {
        Binding(
            get: { block.style.fontSize },
            set: { newVal in controller.updateSelectedTextBlock { $0.style.fontSize = newVal } }
        )
    }

    private var alignmentBinding: Binding<TextBlockAlignment> {
        Binding(
            get: { block.style.alignment },
            set: { newVal in controller.updateSelectedTextBlock { $0.style.alignment = newVal } }
        )
    }

    private var textColorBinding: Binding<Color> {
        Binding(
            get: { Color(nsColor: block.style.textColor.nsColor) },
            set: { newVal in
                controller.updateSelectedTextBlock { $0.style.textColor = RGBAColor(nsColor: NSColor(newVal)) }
            }
        )
    }

    private var bgModeTagBinding: Binding<String> {
        Binding(
            get: {
                switch block.backgroundFill {
                case .autoSampled: return "auto"
                case .transparent: return "none"
                case .solid: return "solid"
                }
            },
            set: { tag in
                controller.updateSelectedTextBlock { current in
                    let fallback = current.backgroundFill.resolvedColor ?? .white
                    switch tag {
                    case "none": current.backgroundFill = .transparent
                    case "solid": current.backgroundFill = .solid(fallback)
                    default: current.backgroundFill = .autoSampled(fallback)
                    }
                }
            }
        )
    }
}
