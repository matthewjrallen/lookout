import Foundation

public struct StatusAccessibility: Codable, Equatable, Sendable {
    public enum Palette: String, Codable, CaseIterable, Identifiable, Sendable {
        case standard = "Default"
        case contrast = "High Contrast"
        case redGreen = "Colour-vision Friendly · Red–Green"
        case blueYellow = "Colour-vision Friendly · Blue–Yellow"
        public var id: Self { self }
    }

    public var palette = Palette.standard
    public var expandedLabels = false
    public var prominentSymbols = false
    public init() {}
}
