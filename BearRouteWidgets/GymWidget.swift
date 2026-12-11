//
//  GymWidget.swift
//  BearRouteWidgets
//
//  How crowded the RSF weight room and Memorial Stadium gym were at the
//  app's last reading, as segmented pixel meters.
//

import SwiftUI
import WidgetKit

/// A facility as the widget shows it.
struct GymFacility: Identifiable, Hashable {
    /// The badge the app saves readings under ("RSF" or "CMS").
    let id: String
    let name: String

    static let all = [
        GymFacility(id: "RSF", name: "RSF Weight Room"),
        GymFacility(id: "CMS", name: "Memorial Stadium"),
    ]
}

struct GymEntry: TimelineEntry {
    let date: Date
    let readings: [String: GymReading]

    static func sample(_ date: Date = .now) -> GymEntry {
        GymEntry(date: date, readings: [
            "RSF": GymReading(percent: 72, date: date.addingTimeInterval(-6 * 60)),
            "CMS": GymReading(percent: 28, date: date.addingTimeInterval(-6 * 60)),
        ])
    }
}

struct GymProvider: TimelineProvider {
    func placeholder(in context: Context) -> GymEntry { .sample() }

    func getSnapshot(in context: Context, completion: @escaping (GymEntry) -> Void) {
        let entry = Self.current()
        completion(context.isPreview && entry.readings.isEmpty ? .sample() : entry)
    }

    /// Readings only change when the app takes one (it then reloads this
    /// widget), so a slow refresh just keeps the "stale" styling honest.
    func getTimeline(in context: Context, completion: @escaping (Timeline<GymEntry>) -> Void) {
        completion(Timeline(entries: [Self.current()], policy: .after(.now.addingTimeInterval(30 * 60))))
    }

    private static func current() -> GymEntry {
        var readings: [String: GymReading] = [:]
        for facility in GymFacility.all {
            readings[facility.id] = GymReadingStore.reading(for: facility.id)
        }
        return GymEntry(date: .now, readings: readings)
    }
}

/// A reading older than this is greyed out — the crowd has likely changed.
private let staleAfter: TimeInterval = 2 * 3600

struct GymWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GymEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PixelHeader(title: "Gym")
            if entry.readings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    PixelText(text: "NO READING", color: PixelPalette.lightYellow, style: .caption)
                    Text("Open the Gym tab in Bear Route to check the crowd")
                        .font(.pixelMono(9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            } else if family == .systemSmall {
                meter(GymFacility.all[0], large: true)
            } else {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(GymFacility.all) { meter($0, large: false) }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func meter(_ facility: GymFacility, large: Bool) -> some View {
        let reading = entry.readings[facility.id]
        let isStale = reading.map { entry.date.timeIntervalSince($0.date) > staleAfter } ?? true
        return VStack(alignment: .leading, spacing: 6) {
            Text(facility.name)
                .font(.pixelMono(10, weight: .heavy))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let reading {
                HStack(alignment: .bottom, spacing: 4) {
                    PixelText(text: "\(reading.percent)", color: color(for: reading.percent, stale: isStale),
                              style: large ? .title : .hud)
                    PixelText(text: "FULL", color: .white.opacity(0.8), style: .footer)
                        .padding(.bottom, 2)
                }
                PixelMeterBar(percent: reading.percent, color: color(for: reading.percent, stale: isStale))
                    .frame(height: 14)
                HStack(spacing: 4) {
                    Text(CrowdLevel(percent: reading.percent).label.uppercased())
                        .foregroundStyle(color(for: reading.percent, stale: isStale))
                    Text("·").foregroundStyle(.white.opacity(0.5))
                    Text("AS OF \(reading.date.formatted(date: .omitted, time: .shortened))")
                        .foregroundStyle(.white.opacity(0.6))
                }
                .font(.pixelMono(8, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            } else {
                Text("No reading yet")
                    .font(.pixelMono(9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Green when quiet through yellow and orange to red when packed —
    /// greyed out once the reading is stale.
    private func color(for percent: Int, stale: Bool) -> Color {
        if stale { return .white.opacity(0.45) }
        switch CrowdLevel(percent: percent) {
        case .quiet: return PixelPalette.loadingGreen
        case .moderate: return PixelPalette.towerLightYellow
        case .busy: return PixelPalette.lightOrange
        case .packed: return PixelPalette.beacon
        }
    }
}

/// The splash screen's segmented loading bar, filled to a percentage.
struct PixelMeterBar: View {
    let percent: Int
    let color: Color
    private let segments = 10

    var body: some View {
        Canvas { ctx, size in
            let shadow: CGFloat = 2
            let frame = CGRect(x: 0, y: 0, width: size.width - shadow, height: size.height - shadow)
            ctx.fill(Path(frame.offsetBy(dx: shadow, dy: shadow)), with: .color(PixelPalette.titleShadow))
            ctx.fill(Path(frame), with: .color(.white))
            let inner = frame.insetBy(dx: 2, dy: 2)
            ctx.fill(Path(inner), with: .color(PixelPalette.titleShadow))

            let gap: CGFloat = 1.5
            let slots = inner.insetBy(dx: gap, dy: gap)
            let width = (slots.width - gap * CGFloat(segments - 1)) / CGFloat(segments)
            let filled = Int((Double(percent) / 100 * Double(segments)).rounded())
            for index in 0..<segments {
                let rect = CGRect(x: slots.minX + CGFloat(index) * (width + gap), y: slots.minY,
                                  width: width, height: slots.height)
                ctx.fill(Path(rect), with: .color(index < filled ? color : .white.opacity(0.1)))
            }
        }
    }
}

struct GymWidget: Widget {
    let kind = GymReadingStore.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: GymProvider()) { entry in
            GymWidgetView(entry: entry)
                .containerBackground(for: .widget) { PixelSceneBackground() }
        }
        .configurationDisplayName("Gym Crowd")
        .description("How busy the RSF and Memorial Stadium gyms were at the last check.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

#Preview("Small", as: .systemSmall) {
    GymWidget()
} timeline: {
    GymEntry.sample()
}

#Preview("Medium", as: .systemMedium) {
    GymWidget()
} timeline: {
    GymEntry.sample()
}
