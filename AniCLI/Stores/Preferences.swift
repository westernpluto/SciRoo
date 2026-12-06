import Foundation

/// `@AppStorage` keys (the equivalents of ani-cli's ANI_CLI_* environment variables).
nonisolated enum Prefs {
    static let defaultMode = "defaultMode"                 // ANI_CLI_MODE
    static let preferredQuality = "preferredQuality"       // ANI_CLI_QUALITY, 0 = best/adaptive
    static let subtitlesEnabled = "subtitlesEnabled"
    static let subtitleScale = "subtitleScale"
    static let autoplayNext = "autoplayNext"
    static let autoSkipIntros = "autoSkipIntros"           // ani-cli --skip
    static let showSkipButtons = "showSkipButtons"
    static let recentSearches = "recentSearches"
    static let siteAddress = "siteAddress"                 // host of the provider site
}

nonisolated enum QualityOption: Int, CaseIterable, Identifiable, Sendable {
    case best = 0, p1080 = 1080, p720 = 720, p480 = 480, p360 = 360
    var id: Int { rawValue }
    var label: String { self == .best ? "Best (Adaptive)" : "\(rawValue)p" }
}
