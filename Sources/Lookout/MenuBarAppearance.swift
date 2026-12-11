import AppKit
import LookoutCore
import SwiftUI

struct MenuBarPresentation: Equatable {
    enum Status: String, CaseIterable {
        case current, attention, checking, unknown

        var symbol: String {
            switch self {
            case .current: "checkmark.circle"
            case .attention: "exclamationmark.circle.fill"
            case .checking: "ellipsis.circle"
            case .unknown: "questionmark.circle"
            }
        }
    }

    let icon: MenuBarIcon
    let status: Status
    let count: Int
    let showsCount: Bool

    var badge: String? {
        guard showsCount && count > 0 else { return nil }
        return count > 99 ? "99+" : String(count)
    }

    var width: CGFloat { badge == nil ? 40 : 63 }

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
            drawGlyph(icon, in: NSRect(x: start + 4, y: centre - 9, width: 18, height: 18))
        }
        if let status = symbol(presentation.status.symbol, size: 11) {
            drawGlyph(status, in: NSRect(x: start + 25, y: centre - 5.5, width: 11, height: 11))
        }
        guard let badge = presentation.badge else { return }
        let circle = NSRect(x: start + 39, y: centre - 10, width: 20, height: 20)
        NSColor(srgbRed: 0.73, green: 0.09, blue: 0.19, alpha: 1).setFill()
        NSBezierPath(ovalIn: circle).fill()
        let font = NSFont.monospacedDigitSystemFont(ofSize: badge.count > 2 ? 9 : 12, weight: .heavy)
        let count = NSAttributedString(string: badge, attributes: [.font: font, .foregroundColor: NSColor.white])
        let size = count.size()
        count.draw(at: NSPoint(x: circle.midX - size.width / 2, y: circle.midY - size.height / 2))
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Menu Bar Icon").fontWeight(.medium)
            HStack(spacing: 8) {
                ForEach(MenuBarIcon.allCases) { icon in
                    Button { selection = icon } label: {
                        VStack(spacing: 5) {
                            MenuBarPreview(presentation: MenuBarPresentation(
                                icon: icon, status: .attention, count: 3, showsCount: showsCount
                            ))
                            .frame(height: 28)
                            .accessibilityHidden(true)
                            Text(icon.label).font(.caption)
                        }
                        .frame(minWidth: 100)
                        .padding(.vertical, 6)
                        .background(selection == icon ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor),
                                    in: RoundedRectangle(cornerRadius: 7))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7).strokeBorder(
                                selection == icon ? Color.accentColor : Color.secondary.opacity(0.22), lineWidth: 1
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
