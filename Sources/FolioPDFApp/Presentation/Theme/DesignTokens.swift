import SwiftUI

/// Strict 4px grid spacing and semantic design tokens for FolioPDF.
enum DesignTokens {
    // 4px grid spacing scale
    static let space1: CGFloat = 4
    static let space2: CGFloat = 8
    static let space3: CGFloat = 12
    static let space4: CGFloat = 16
    static let space6: CGFloat = 24

    // Layout dimensions
    static let sidebarWidth: CGFloat = 180
    static let inspectorWidth: CGFloat = 264
    static let cornerRadiusSmall: CGFloat = 6
    static let cornerRadiusMedium: CGFloat = 8
    static let cornerRadiusLarge: CGFloat = 12

    // Semantic colors (selection accent only for selected/active; red only for destructive/errors)
    static let selectionAccent = Color.accentColor
    static let destructive = Color.red
    static let sidebarBackground = Color(nsColor: .underPageBackgroundColor)
    static let inspectorBackground = Color(nsColor: .windowBackgroundColor)
    static let surfaceSubtle = Color(nsColor: .controlBackgroundColor)
    static let borderSubtle = Color(nsColor: .separatorColor)

    static let colorSwatches: [Color] = [
        .black,
        Color(red: 0.25, green: 0.25, blue: 0.28),
        Color(red: 0.11, green: 0.35, blue: 0.90),
        Color(red: 0.08, green: 0.55, blue: 0.32),
        Color(red: 0.85, green: 0.22, blue: 0.18),
        Color(red: 0.94, green: 0.54, blue: 0.08),
        .white
    ]
}
