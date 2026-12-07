import Foundation

/// The four component files that `~/brewfile/Brewfile` loads with `instance_eval`.
/// Case order matches the load order in that file (taps first).
public enum BrewfileKind: String, CaseIterable, Identifiable, Sendable {
    case tap
    case brew
    case cask
    case mas

    public var id: String { rawValue }

    /// The keyword that starts an entry line, e.g. `cask "firefox"`.
    public var keyword: String { rawValue }

    /// File name on disk: `Brewfile.Tap`, `Brewfile.Brew`, `Brewfile.Cask`, `Brewfile.Mas`.
    public var fileName: String { "Brewfile." + rawValue.capitalized }

    public var displayName: String {
        switch self {
        case .tap: "Taps"
        case .brew: "Formulae"
        case .cask: "Casks"
        case .mas: "App Store"
        }
    }

    public var symbolName: String {
        switch self {
        case .tap: "arrow.triangle.branch"
        case .brew: "terminal"
        case .cask: "macwindow"
        case .mas: "applelogo"
        }
    }
}
