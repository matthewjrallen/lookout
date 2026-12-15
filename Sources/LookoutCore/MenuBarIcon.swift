public enum MenuBarIcon: String, Codable, CaseIterable, Identifiable, Sendable {
    case binoculars, radar, eye, branch, original

    public var id: Self { self }

    public var label: String {
        switch self {
        case .binoculars: "Binoculars"
        case .radar: "Radar"
        case .eye: "Eye"
        case .branch: "Git Branch"
        case .original: "Original Lookout"
        }
    }
}
