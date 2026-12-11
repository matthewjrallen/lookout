import AppKit
@testable import Lookout
import LookoutCore
import Testing

@MainActor
struct MenuBarAppearanceTests {
    @Test func capsBadgeWidthWithoutLosingTheExactCount() {
        func display(_ count: Int, visible: Bool = true) -> MenuBarPresentation {
            MenuBarPresentation(icon: .radar, status: .attention, count: count, showsCount: visible)
        }
        #expect(display(0).badge == nil)
        #expect(display(7, visible: false).badge == nil)
        #expect(display(1).countDescription == "1 repository needs attention")
        #expect(display(21).badge == "21")
        #expect(display(7).width == display(21).width)
        #expect(display(144).badge == "99+")
        #expect(display(7).width == display(144).width)
        #expect(display(0).width < display(7).width)
        #expect(display(144).countDescription == "144 repositories need attention")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func drawsFiveIconsAndBadgeInBothAppearancesAndScaleFactors() throws {
        _ = NSApplication.shared
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for scale in [1, 2] {
                var icons = Set<Data>()
                for icon in MenuBarIcon.allCases {
                    let presentation = MenuBarPresentation(icon: icon, status: .attention, count: 134, showsCount: true)
                    let art = MenuBarArtwork(presentation: presentation)
                    art.frame = NSRect(x: 0, y: 0, width: presentation.width, height: 26)
                    #expect(art.hitTest(NSPoint(x: 9, y: 9)) == nil)
                    #expect(art.iconImage() != nil)
                    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(presentation.width) * scale,
                                                               pixelsHigh: 26 * scale, bitsPerSample: 8, samplesPerPixel: 4,
                                                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                                                               bitsPerPixel: 0))
                    let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = context
                    context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
                    NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance { art.draw(art.bounds) }
                    NSGraphicsContext.restoreGraphicsState()
                    let first = try #require(bitmap.colorAt(x: 49 * scale, y: 6 * scale)?.usingColorSpace(.deviceRGB))
                    #expect(first.redComponent > 0.5 && first.greenComponent < 0.25)
                    var glyph: [UInt8] = []
                    for x in (3 * scale)..<(23 * scale) {
                        for y in (5 * scale)..<(21 * scale) {
                            let alpha = bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
                            glyph.append(UInt8(alpha * 255))
                        }
                    }
                    #expect(glyph.contains { $0 > 180 })
                    icons.insert(Data(glyph))
                }
                #expect(icons.count == MenuBarIcon.allCases.count)
            }
        }
    }
}
