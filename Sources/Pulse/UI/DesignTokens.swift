import SwiftUI

/// Shared type scale. Before this file the popover used twelve font sizes
/// (8–25pt) with 8/8.5/9pt used for real content, which is below a comfortable
/// reading size on macOS. This scale keeps five steps and a hero size.
enum Typo {
    static let caption = Font.system(size: 10)
    static let captionMedium = Font.system(size: 10, weight: .medium)
    static let label = Font.system(size: 11)
    static let labelMedium = Font.system(size: 11, weight: .medium)
    static let body = Font.system(size: 12)
    static let bodyMedium = Font.system(size: 12, weight: .medium)
    static let emphasis = Font.system(size: 13, weight: .semibold)
    static let cardTitle = Font.system(size: 11, weight: .semibold)

    static let metricSmall = Font.system(size: 17, weight: .semibold).monospacedDigit()
    static let metricHero = Font.system(size: 24, weight: .semibold).monospacedDigit()
    static let metricLarge = Font.system(size: 26, weight: .semibold).monospacedDigit()
}

/// 8pt grid. All cards and rows stick to these values so the panel reads as
/// one system instead of per-card padding values.
enum Space {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 6
    static let m: CGFloat = 8
    static let l: CGFloat = 12
    static let xl: CGFloat = 16
}

enum Radius {
    static let card: CGFloat = 12
    static let control: CGFloat = 8
    static let pill: CGFloat = 6
}