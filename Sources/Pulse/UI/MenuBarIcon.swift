import AppKit

enum MenuBarIcon {
    static let defaultSymbolName = "waveform.path.ecg"

    private static let cachedDefault: NSImage? = {
        let image = NSImage(
            systemSymbolName: defaultSymbolName,
            accessibilityDescription: "Pulse"
        )
        image?.isTemplate = true
        return image
    }()

    static func defaultImage() -> NSImage? {
        cachedDefault
    }

    /// Draws a compact template sparkline for the status item. Templates are
    /// tinted by the system so the icon looks native in light and dark menu bars.
    static func sparkline(
        values: [Double],
        fixedMax: Double? = nil,
        size: NSSize = NSSize(width: 30, height: 14)
    ) -> NSImage? {
        guard values.count > 1, size.width > 0, size.height > 0 else { return nil }

        let image = NSImage(size: size, flipped: false) { rect in
            let maximum = max(fixedMax ?? values.max() ?? 1, 0.0001)
            let stepX = rect.width / CGFloat(values.count - 1)

            func point(at index: Int) -> NSPoint {
                let normalized = min(1, max(0, values[index] / maximum))
                return NSPoint(
                    x: rect.minX + CGFloat(index) * stepX,
                    y: rect.minY + CGFloat(normalized) * rect.height
                )
            }

            let fill = NSBezierPath()
            fill.move(to: NSPoint(x: rect.minX, y: rect.minY))
            for index in values.indices {
                fill.line(to: point(at: index))
            }
            fill.line(to: NSPoint(x: rect.maxX, y: rect.minY))
            fill.close()
            NSColor.black.withAlphaComponent(0.16).setFill()
            fill.fill()

            let line = NSBezierPath()
            line.move(to: point(at: 0))
            for index in values.indices.dropFirst() {
                line.line(to: point(at: index))
            }
            line.lineWidth = 1.4
            line.lineCapStyle = .round
            line.lineJoinStyle = .round
            NSColor.black.setStroke()
            line.stroke()

            return true
        }
        image.isTemplate = true
        return image
    }
}
