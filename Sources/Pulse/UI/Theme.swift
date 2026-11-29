import AppKit
import SwiftUI

/// A deliberately muted data palette: every accent has similar saturation and
/// depth, so six series can sit on the same card without one of them shouting.
/// Dark mode uses lighter variants of the same hues instead of different hues.
enum Theme {
    static let blue = adaptive(
        light: NSColor(srgbRed: 0.27, green: 0.49, blue: 0.75, alpha: 1),
        dark: NSColor(srgbRed: 0.45, green: 0.65, blue: 0.88, alpha: 1)
    )
    static let green = adaptive(
        light: NSColor(srgbRed: 0.30, green: 0.60, blue: 0.42, alpha: 1),
        dark: NSColor(srgbRed: 0.45, green: 0.75, blue: 0.58, alpha: 1)
    )
    static let orange = adaptive(
        light: NSColor(srgbRed: 0.82, green: 0.55, blue: 0.21, alpha: 1),
        dark: NSColor(srgbRed: 0.90, green: 0.67, blue: 0.38, alpha: 1)
    )
    static let red = adaptive(
        light: NSColor(srgbRed: 0.78, green: 0.32, blue: 0.30, alpha: 1),
        dark: NSColor(srgbRed: 0.90, green: 0.50, blue: 0.47, alpha: 1)
    )
    static let teal = adaptive(
        light: NSColor(srgbRed: 0.26, green: 0.55, blue: 0.52, alpha: 1),
        dark: NSColor(srgbRed: 0.42, green: 0.72, blue: 0.68, alpha: 1)
    )
    static let indigo = adaptive(
        light: NSColor(srgbRed: 0.44, green: 0.43, blue: 0.69, alpha: 1),
        dark: NSColor(srgbRed: 0.64, green: 0.63, blue: 0.88, alpha: 1)
    )

    private static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? dark
                : light
        })
    }

    static let card = Color.primary.opacity(0.06)
    static let stroke = Color.primary.opacity(0.09)
    static let track = Color.primary.opacity(0.09)
    static let hover = Color.primary.opacity(0.05)
    static let selection = blue.opacity(0.16)

    static let success = green
    static let warning = orange
    static let critical = red

    static func pressureColor(_ pressure: MemoryPressure) -> Color {
        switch pressure {
        case .normal: return green
        case .warning: return orange
        case .critical: return red
        }
    }

    static func temperatureColor(_ value: Double?) -> Color {
        guard let value else { return green }
        if value >= 85 { return red }
        if value >= 70 { return orange }
        return green
    }
}
