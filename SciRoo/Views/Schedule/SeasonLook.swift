import SwiftUI

/// A season of the year, at a glance.
extension AnimeSchedule.Season {
    var symbol: String {
        switch self {
        case .winter: "snowflake"
        case .spring: "camera.macro"
        case .summer: "sun.max.fill"
        case .fall: "leaf.fill"
        }
    }

    var color: Color {
        switch self {
        case .winter: Color(hue: 0.57, saturation: 0.6, brightness: 0.88)
        case .spring: Color(hue: 0.93, saturation: 0.45, brightness: 0.93)
        case .summer: Color(hue: 0.11, saturation: 0.8, brightness: 0.95)
        case .fall: Color(hue: 0.05, saturation: 0.72, brightness: 0.88)
        }
    }
}
