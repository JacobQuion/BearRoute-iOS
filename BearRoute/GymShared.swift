//
//  GymShared.swift
//  Bear Route
//
//  Gym crowd readings shared between the app and the home-screen widget.
//  The meters come from Density displays that only render in a web view, which
//  a widget can't run — so the app saves each reading it takes to the shared
//  App Group, and the Gym widget shows the latest one with its age.
//

import Foundation

/// How full a facility is, in words, for the badge over its photo.
enum CrowdLevel {
    case quiet, moderate, busy, packed

    init(percent: Int) {
        switch percent {
        case ..<30: self = .quiet
        case ..<55: self = .moderate
        case ..<80: self = .busy
        default: self = .packed
        }
    }

    var label: String {
        switch self {
        case .quiet: "Not busy"
        case .moderate: "Moderate"
        case .busy: "Busy"
        case .packed: "Packed"
        }
    }
}

/// One saved meter reading.
struct GymReading: Codable, Hashable {
    let percent: Int
    let date: Date
}

enum GymReadingStore {
    /// The App Group both the app and the widget extension belong to.
    static let appGroup = "group.iOSMobile.BearTracks"
    /// The Gym widget's kind, so the app can ask it to redraw.
    static let widgetKind = "BearRouteGym"

    private static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    private static func key(for badge: String) -> String { "gymReading.\(badge)" }

    /// Saves a reading for a facility, keyed by its badge ("RSF" or "CMS").
    static func save(_ percent: Int, for badge: String, at date: Date = .now) {
        guard let data = try? JSONEncoder().encode(GymReading(percent: percent, date: date)) else { return }
        defaults?.set(data, forKey: key(for: badge))
    }

    static func reading(for badge: String) -> GymReading? {
        guard let data = defaults?.data(forKey: key(for: badge)) else { return nil }
        return try? JSONDecoder().decode(GymReading.self, from: data)
    }
}
