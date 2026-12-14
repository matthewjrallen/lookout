import Foundation

public struct ThemeColour: Codable, Equatable, Sendable {
    public enum Space: String, Codable, Sendable { case sRGB = "srgb", displayP3 = "display-p3" }
    public let colorSpace: Space
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    init(_ space: Space, _ red: Double, _ green: Double, _ blue: Double, alpha: Double = 1) {
        colorSpace = space
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init?(css: String) {
        let fields = css.replacingOccurrences(of: "rgb(", with: "")
            .replacingOccurrences(of: ")", with: "")
            .split { $0.isWhitespace || $0 == "/" }
        guard fields.count == 3 || fields.count == 4,
              let r = Double(fields[0]), let g = Double(fields[1]), let b = Double(fields[2]) else { return nil }
        let a = fields.count == 4 ? Double(fields[3]) : 1
        guard let a else { return nil }
        self.init(.sRGB, r / 255, g / 255, b / 255, alpha: a)
        guard valid else { return nil }
    }

    var valid: Bool { [red, green, blue, alpha].allSatisfy { (0...1).contains($0) } }

    public func blended(with other: Self, amount: Double) -> Self {
        // The importer chooses one colour space for the entire theme.
        guard colorSpace == other.colorSpace else { return self }
        return .init(colorSpace, red + (other.red - red) * amount,
                     green + (other.green - green) * amount, blue + (other.blue - blue) * amount)
    }

    public func over(_ background: Self) -> Self {
        background.blended(with: self, amount: alpha)
    }

    public func contrast(against background: Self) -> Double {
        let a = over(background).luminance
        let b = background.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    public func readable(on surfaces: [Self], minimum: Double = 4.5) -> Self {
        func score(_ colour: Self) -> Double { surfaces.map { colour.contrast(against: $0) }.min() ?? minimum }
        if score(self) >= minimum { return self }
        let white = Self(colorSpace, 1, 1, 1)
        let black = Self(colorSpace, 0, 0, 0)
        let endpoint = score(white) > score(black) ? white : black
        for step in 1...32 {
            let candidate = blended(with: endpoint, amount: Double(step) / 32)
            if score(candidate) >= minimum { return candidate }
        }
        return endpoint
    }

    private var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let coefficients = colorSpace == .sRGB ? (0.2126, 0.7152, 0.0722) : (0.228975, 0.691739, 0.079287)
        return coefficients.0 * linear(red) + coefficients.1 * linear(green) + coefficients.2 * linear(blue)
    }
}

public struct ImportedTheme: Codable, Equatable, Identifiable, Sendable {
    public enum Scheme: String, Codable, CaseIterable, Sendable { case light, dark }
    public let id: String
    public let name: String
    public let scheme: Scheme

    public enum Role: String, CaseIterable, Sendable {
        case canvas, sidebar, raised, surface, text, secondary, muted, accent, accentText
        case selected, selectedText, stroke, divider, hover, pressed, focus

        var keys: (css: String, semantic: String) {
            switch self {
            case .canvas: ("bg", "canvas")
            case .sidebar: ("sidebar", "surfaceSubtle")
            case .raised: ("raised", "surfaceRaised")
            case .surface: ("pane", "surface")
            case .text: ("text", "content")
            case .secondary: ("text-secondary", "contentSecondary")
            case .muted: ("text-tertiary", "contentTertiary")
            case .accent: ("accent", "accent")
            case .accentText: ("accent-on-solid", "accentOnSolid")
            case .selected: ("accent-container", "accentContainer")
            case .selectedText: ("accent-on-container", "accentOnContainer")
            case .stroke: ("border-strong", "stroke")
            case .divider: ("border", "strokeSubtle")
            case .hover: ("hover", "controlHover")
            case .pressed: ("selected", "controlPressed")
            case .focus: ("accent-border", "accentBorder")
            }
        }
    }

    private let colours: [String: ThemeColour]
    public subscript(_ role: Role) -> ThemeColour { colours[role.rawValue] ?? colours[Role.canvas.rawValue] ?? .init(.sRGB, 0, 0, 0) }

    var valid: Bool {
        !name.isEmpty && name.count <= 100 && !name.contains(where: \.isNewline) &&
            id.range(of: "^rex/[a-z0-9][a-z0-9-]{0,79}$", options: .regularExpression) != nil &&
            Role.allCases.allSatisfy { colours[$0.rawValue]?.valid == true && self[$0].colorSpace == self[.canvas].colorSpace }
    }

    public static func loadRexCatalogue(_ data: Data) throws -> [Self] {
        guard data.count <= 8_000_000 else { throw ImportError.invalidCatalogue }
        let records = try JSONDecoder().decode([RexRecord].self, from: data)
        guard !records.isEmpty, records.count <= 128 else { throw ImportError.invalidCatalogue }
        let themes = try records.map { record in
            let roles = Role.allCases
            let css = roles.compactMap { role in
                record.cssVariables?["--super-" + role.keys.css].flatMap(ThemeColour.init(css:))
            }
            let channels = css.count == roles.count ? css : roles.compactMap { record.semantic?[$0.keys.semantic] }
            guard channels.count == roles.count else { throw ImportError.invalidCatalogue }
            let colours = Dictionary(uniqueKeysWithValues: zip(roles.map(\.rawValue), channels))
            return Self(id: "rex/" + record.id, name: record.name, scheme: record.appearance, colours: colours)
        }
        guard validCatalogue(themes) else { throw ImportError.invalidCatalogue }
        return themes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func validCatalogue(_ themes: [Self]) -> Bool {
        themes.count <= 128 && Set(themes.map(\.id)).count == themes.count && themes.allSatisfy(\.valid)
    }

    private struct RexRecord: Decodable {
        let id: String
        let name: String
        let appearance: Scheme
        let cssVariables: [String: String]?
        let semantic: [String: ThemeColour]?
    }

    public enum ImportError: LocalizedError {
        case invalidCatalogue
        public var errorDescription: String? { "This file does not contain a supported Rex theme catalogue." }
    }
}
