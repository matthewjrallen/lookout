import AppKit
@testable import Lookout
import LookoutCore
import Testing

@MainActor
struct MenuBarAppearanceTests {
    private func display(_ count: Int, visible: Bool = true, icon: MenuBarIcon = .radar) -> MenuBarPresentation {
        MenuBarPresentation(icon: icon, count: count, showsCount: visible)
    }

    @Test func capsBadgeWidthWithoutLosingTheExactCount() {
        #expect(display(0).badge == nil)
        #expect(display(7, visible: false).badge == nil)
        #expect(display(1).countDescription == "1 repository needs attention")
        #expect(display(21).badge == "21")
        #expect(display(1).width == display(9).width)
        #expect(display(7).width < display(21).width)
        #expect(display(10).width == display(99).width)
        #expect(display(144).badge == "99+")
        #expect(display(99).width < display(144).width)
        #expect(display(100).width == display(144).width)
        #expect(display(0).width == display(7, visible: false).width)
        #expect(display(0).width == 24)
        #expect(display(1).badgeWidth == 12)
        #expect(display(1).width == 29)
        #expect(display(144).width <= 42)
        #expect(display(144).countDescription == "144 repositories need attention")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func drawsIconsAndBadgeCountsInBothAppearancesAndScaleFactors() throws {
        _ = NSApplication.shared
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for scale in [1, 2] {
                var icons = Set<Data>()
                for icon in MenuBarIcon.allCases {
                    let bitmap = try render(display(0, icon: icon), appearance: appearance, scale: scale)
                    icons.insert(Data(pixels(in: bitmap, columns: 0..<(22 * scale)).map(\.alpha)))
                    for count in [0, 1, 5, 9, 10, 25, 99, 100] {
                        try checkBadge(display(count, icon: icon), appearance: appearance, scale: scale)
                    }
                }
                #expect(icons.count == MenuBarIcon.allCases.count)
                try checkBadge(display(25, visible: false), appearance: appearance, scale: scale)
            }
        }
    }

    private func checkBadge(_ presentation: MenuBarPresentation, appearance: NSAppearance.Name, scale: Int) throws {
        let bitmap = try render(presentation, appearance: appearance, scale: scale)
        let pixels = pixels(in: bitmap, columns: 0..<bitmap.pixelsWide)
        let red = pixels.filter { $0.red > 128 && $0.green < 80 && $0.alpha > 127 }
        guard presentation.badge != nil else {
            #expect(red.isEmpty)
            return
        }
        let left = try #require(red.map(\.x).min())
        let right = try #require(red.map(\.x).max())
        let top = try #require(red.map(\.y).min())
        let bottom = try #require(red.map(\.y).max())
        #expect(left == 14 * scale)
        #expect(right == bitmap.pixelsWide - 3 * scale - 1)
        #expect(top == 9 * scale && bottom == 21 * scale - 1)
        #expect(red.contains { $0.x < 21 * scale && $0.y < 20 * scale })
        let glyph = pixels.filter {
            (left + 2 * scale...right - 2 * scale).contains($0.x)
                && (top + 2 * scale...bottom - 2 * scale).contains($0.y)
                && $0.green > 170 && $0.alpha > 127
        }
        let glyphLeft = try #require(glyph.map(\.x).min())
        let glyphRight = try #require(glyph.map(\.x).max())
        let glyphTop = try #require(glyph.map(\.y).min())
        let glyphBottom = try #require(glyph.map(\.y).max())
        #expect(abs(glyphLeft + glyphRight - left - right) <= 2 * scale)
        #expect(abs(glyphTop + glyphBottom - top - bottom) <= 2 * scale)
    }

    private func render(_ presentation: MenuBarPresentation, appearance: NSAppearance.Name,
                        scale: Int) throws -> NSBitmapImageRep {
        let art = MenuBarArtwork(presentation: presentation)
        art.frame = NSRect(x: 0, y: 0, width: presentation.width, height: 22)
        #expect(art.hitTest(NSPoint(x: 9, y: 11)) == nil)
        if presentation.badge != nil {
            let badgeCentre = MenuBarPresentation.badgeOrigin + presentation.badgeWidth / 2
            #expect(art.hitTest(NSPoint(x: badgeCentre, y: 7)) == nil)
        }
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(presentation.width) * scale,
                                                   pixelsHigh: 22 * scale, bitsPerSample: 8, samplesPerPixel: 4,
                                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                   bytesPerRow: 0, bitsPerPixel: 0))
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        try #require(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance { art.draw(art.bounds) }
        return bitmap
    }

    private func pixels(in bitmap: NSBitmapImageRep, columns: Range<Int>)
        -> [(x: Int, y: Int, red: UInt8, green: UInt8, alpha: UInt8)] {
        columns.flatMap { x in
            (0..<bitmap.pixelsHigh).map { y in
                let color = bitmap.colorAt(x: x, y: y)
                return (x, y, UInt8((color?.redComponent ?? 0) * 255), UInt8((color?.greenComponent ?? 0) * 255),
                        UInt8((color?.alphaComponent ?? 0) * 255))
            }
        }
    }
}
