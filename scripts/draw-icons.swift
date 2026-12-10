import AppKit
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
let colors = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func gradient(_ context: CGContext, _ path: CGPath, _ top: UInt32, _ bottom: UInt32) {
    context.saveGState()
    context.addPath(path)
    context.clip()
    let range = path.boundingBox
    let blend = CGGradient(colorsSpace: colors, colors: [color(top), color(bottom)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(blend, start: CGPoint(x: range.midX, y: range.maxY),
                               end: CGPoint(x: range.midX, y: range.minY), options: [])
    context.restoreGState()
}

func rounded(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height),
           cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func paint(_ context: CGContext, _ path: CGPath, _ fill: CGColor) {
    context.setFillColor(fill)
    context.addPath(path)
    context.fillPath()
}

func ellipse(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: x, y: y, width: width, height: height), transform: nil)
}

func barrel(_ mirrored: Bool) -> CGPath {
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: mirrored ? 1024 - x : x, y: y) }
    let path = CGMutablePath()
    path.move(to: point(226, 421))
    path.addCurve(to: point(293, 656), control1: point(233, 484), control2: point(266, 585))
    path.addQuadCurve(to: point(344, 710), control: point(307, 710))
    path.addLine(to: point(414, 710))
    path.addQuadCurve(to: point(459, 670), control: point(453, 710))
    path.addLine(to: point(493, 417))
    path.closeSubpath()
    return path
}

func drawIcon(_ context: CGContext) {
    let tile = rounded(94, 94, 836, 836, 187)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -15), blur: 22, color: color(0x03131f, 0.42))
    paint(context, tile, color(0x102836))
    context.restoreGState()
    gradient(context, tile, 0x294a57, 0x112633)

    context.saveGState()
    context.addPath(tile)
    context.clip()
    context.setStrokeColor(color(0x90c6c2, 0.22))
    context.setLineWidth(5)
    context.addPath(rounded(97, 98, 830, 829, 185))
    context.strokePath()
    context.restoreGState()

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -21), blur: 28, color: color(0x001019, 0.54))
    paint(context, rounded(407, 490, 210, 111, 44), color(0x122932))
    for x in [222.0, 525.0] { paint(context, ellipse(x, 283, 277, 277), color(0x122932)) }
    context.restoreGState()

    gradient(context, rounded(414, 497, 196, 113, 43), 0x79a9a7, 0x427475)
    gradient(context, barrel(false), 0xc7e5df, 0x508a8f)
    gradient(context, barrel(true), 0xc7e5df, 0x508a8f)
    for x in [343.0, 564.0] {
        gradient(context, rounded(x, 699, 117, 35, 15), 0xdceee7, 0x90b8b0)
    }
    for x in [217.0, 525.0] {
        gradient(context, ellipse(x, 276, 282, 282), 0xa8dbce, 0x508c8e)
        gradient(context, ellipse(x + 29, 305, 224, 224), 0x10313d, 0x203e4b)
        gradient(context, ellipse(x + 58, 334, 166, 166), 0x225361, 0x3c7479)
        paint(context, ellipse(x + 90, 431, 49, 23), color(0xbce8df, 0.54))
    }
    gradient(context, ellipse(490, 540, 44, 44), 0xffda91, 0xce8b49)
}

let iconset = destination.appendingPathComponent("Lookout.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for pointSize in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = pointSize * scale
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                bytesPerRow: 0, space: colors,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        drawIcon(context)
        let suffix = scale == 2 ? "@2x" : ""
        let url = iconset.appendingPathComponent("icon_\(pointSize)x\(pointSize)\(suffix).png")
        let image = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(image, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(image))
    }
}

func drawMenu(_ context: CGContext, state: String) {
    let black = color(0x000000)
    context.saveGState()
    context.translateBy(x: state == "idle" ? 0.5 : 0, y: 0)
    if state != "idle" { context.scaleBy(x: 0.86, y: 1) }
    for x in [3.4, 12.1] {
        paint(context, rounded(x, 7, 4.4, 7.0, 1.3), black)
        paint(context, rounded(x + 0.55, 14.7, 3.3, 1.35, 0.6), black)
        context.setStrokeColor(black)
        context.setLineWidth(1.45)
        context.addPath(ellipse(x - 0.9, 3.2, 6.3, 6.3))
        context.strokePath()
    }
    paint(context, rounded(7.0, 8.5, 5.5, 2.1, 0.7), black)
    context.restoreGState()

    switch state {
    case "attention":
        paint(context, rounded(18.6, 10, 1.4, 4.3, 0.6), black)
        paint(context, ellipse(18.6, 7.7, 1.4, 1.4), black)
    case "checking":
        for y in [6.1, 9.0, 11.9] { paint(context, ellipse(18.2, y, 1.5, 1.5), black) }
    case "unknown":
        let question = CGMutablePath()
        question.move(to: CGPoint(x: 16.9, y: 13.1))
        question.addCurve(to: CGPoint(x: 18.9, y: 10.6), control1: CGPoint(x: 18.0, y: 15.4),
                          control2: CGPoint(x: 22.0, y: 13.3))
        question.addQuadCurve(to: CGPoint(x: 18.9, y: 9.7), control: CGPoint(x: 18.8, y: 10.3))
        context.setStrokeColor(black)
        context.setLineWidth(1.18)
        context.setLineCap(.round)
        context.addPath(question)
        context.strokePath()
        paint(context, ellipse(18.2, 7.2, 1.4, 1.4), black)
    default:
        break
    }
}

for state in ["idle", "attention", "checking", "unknown"] {
    var bounds = CGRect(x: 0, y: 0, width: state == "idle" ? 21 : 22, height: 19)
    let url = destination.appendingPathComponent("Menu-\(state).pdf")
    let context = CGContext(url as CFURL, mediaBox: &bounds, nil)!
    context.beginPDFPage(nil)
    drawMenu(context, state: state)
    context.endPDFPage()
    context.closePDF()
}
