import AppKit
import CoreText
import LookoutCore
import SwiftUI

struct MenuBarPresentation: Equatable {
    static let iconSize: CGFloat = 18
    static let inset: CGFloat = 3
    static let badgeOrigin: CGFloat = 14
    static let badgeDiameter: CGFloat = 12
    static let badgeFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)

    let icon: MenuBarIcon
    let count: Int
    let showsCount: Bool
    var statusPalette: StatusAccessibility.Palette = .standard

    var badge: String? {
        guard showsCount && count > 0 else { return nil }
        return count > 99 ? "99+" : String(count)
    }

    var badgeWidth: CGFloat {
        guard let badge else { return 0 }
        let textWidth = (badge as NSString).size(withAttributes: [.font: Self.badgeFont]).width
        return max(Self.badgeDiameter, ceil(textWidth) + 3)
    }

    var width: CGFloat { max(Self.iconSize + Self.inset * 2, Self.badgeOrigin + badgeWidth + Self.inset) }

    var countDescription: String {
        "\(count) \(count == 1 ? "repository needs" : "repositories need") attention"
    }
}

final class MenuBarArtwork: NSView {
    var presentation: MenuBarPresentation { didSet { needsDisplay = true } }
    private let bundle: Bundle

    init(presentation: MenuBarPresentation, bundle: Bundle = .main) {
        self.presentation = presentation
        self.bundle = bundle
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let start = bounds.midX - presentation.width / 2
        let centre = bounds.midY
        if let icon = iconImage() {
            let size = MenuBarPresentation.iconSize
            drawGlyph(icon, in: NSRect(x: start + MenuBarPresentation.inset, y: centre - size / 2,
                                      width: size, height: size))
        }
        guard let badge = presentation.badge, let context = NSGraphicsContext.current?.cgContext else { return }
        // Keep the overlap fixed as the badge grows to accommodate more digits.
        let diameter = MenuBarPresentation.badgeDiameter
        let badgeFrame = NSRect(x: start + MenuBarPresentation.badgeOrigin, y: centre - 10,
                                width: presentation.badgeWidth, height: diameter)
        let accessible = presentation.statusPalette != .standard
        let fill: NSColor = switch presentation.statusPalette {
        case .standard: NSColor(srgbRed: 0.73, green: 0.09, blue: 0.19, alpha: 1)
        case .contrast: .black
        case .redGreen: NSColor(srgbRed: 0.49, green: 0.24, blue: 0.04, alpha: 1)
        case .blueYellow: NSColor(srgbRed: 0.39, green: 0.12, blue: 0.34, alpha: 1)
        }
        fill.setFill()
        let radius = accessible ? diameter / 3 : diameter / 2
        let outline = NSBezierPath(roundedRect: badgeFrame, xRadius: radius, yRadius: radius)
        outline.fill()
        if accessible {
            NSColor.white.setStroke()
            outline.lineWidth = 0.75
            outline.stroke()
        }

        let count = NSAttributedString(string: badge, attributes: [
            .font: MenuBarPresentation.badgeFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): NSColor.white.cgColor
        ])
        let line = CTLineCreateWithAttributedString(count)
        let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: badgeFrame.midX - glyphs.midX, y: badgeFrame.midY - glyphs.midY)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    func iconImage() -> NSImage? {
        switch presentation.icon {
        case .binoculars: symbol("binoculars.fill", size: 18)
        case .radar: symbol("scope", size: 18)
        case .eye: symbol("eye.fill", size: 18)
        case .branch: symbol("arrow.triangle.branch", size: 18)
        case .original:
            bundle.url(forResource: "Menu-idle", withExtension: "pdf").flatMap(NSImage.init(contentsOf:))
                ?? symbol("binoculars", size: 18)
        }
    }

    private func symbol(_ name: String, size: CGFloat) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .semibold))
    }

    private func drawGlyph(_ image: NSImage, in bounds: NSRect) {
        guard image.size.width > 0, image.size.height > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let frame = NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                           width: size.width, height: size.height)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        image.draw(in: frame)
        NSColor.labelColor.setFill()
        frame.fill(using: .sourceAtop)
        context.endTransparencyLayer()
    }
}

struct MenuBarIconPicker: View {
    @Binding var selection: MenuBarIcon
    let showsCount: Bool
    @Environment(\.themePalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Menu Bar Icon").fontWeight(.medium)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], spacing: 8) {
                ForEach(MenuBarIcon.allCases) { icon in
                    Button { selection = icon } label: {
                        VStack(spacing: 5) {
                            MenuBarPreview(presentation: MenuBarPresentation(
                                icon: icon, count: 3, showsCount: showsCount
                            ))
                            .frame(height: 22)
                            .accessibilityHidden(true)
                            Text(icon.label).font(.caption)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(selection == icon ? palette.selectedRow : palette.card,
                                    in: RoundedRectangle(cornerRadius: 7))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7).strokeBorder(
                                selection == icon ? palette.focus : palette.border, lineWidth: selection == icon ? 2 : 1
                            )
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == icon ? .isSelected : [])
                }
            }
        }
    }
}

private struct MenuBarPreview: NSViewRepresentable {
    let presentation: MenuBarPresentation

    func makeNSView(context: Context) -> MenuBarArtwork { MenuBarArtwork(presentation: presentation) }

    func updateNSView(_ view: MenuBarArtwork, context: Context) { view.presentation = presentation }
}
