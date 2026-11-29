import AppKit
import Testing
@testable import Pulse

@Suite("Menu bar icon")
struct MenuBarIconTests {
    @Test @MainActor func sparklineRequiresTwoPoints() {
        #expect(MenuBarIcon.sparkline(values: []) == nil)
        #expect(MenuBarIcon.sparkline(values: [10]) == nil)
    }

    @Test @MainActor func sparklineDrawsPixels() throws {
        let image = try #require(MenuBarIcon.sparkline(values: [10, 20, 15, 80], fixedMax: 100))
        #expect(image.size == NSSize(width: 30, height: 14))
        #expect(image.isTemplate)

        let representation = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: 30,
                pixelsHigh: 14,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        )

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: representation)
        image.draw(in: NSRect(x: 0, y: 0, width: 30, height: 14))
        NSGraphicsContext.restoreGraphicsState()

        var visiblePixels = 0
        for y in 0..<14 {
            for x in 0..<30 {
                if let color = representation.colorAt(x: x, y: y), color.alphaComponent > 0.01 {
                    visiblePixels += 1
                }
            }
        }

        #expect(visiblePixels > 0)
    }
}
