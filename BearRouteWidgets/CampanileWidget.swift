//
//  CampanileWidget.swift
//  BearRouteWidgets
//
//  A purely decorative widget: the splash screen's pixel Bay at dusk with the
//  Campanile, and today's date in the pixel font.
//

import SwiftUI
import WidgetKit

struct CampanileEntry: TimelineEntry {
    let date: Date
}

struct CampanileProvider: TimelineProvider {
    func placeholder(in context: Context) -> CampanileEntry { CampanileEntry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping (CampanileEntry) -> Void) {
        completion(CampanileEntry(date: .now))
    }

    /// One entry per day for the next week, each starting at midnight, so the
    /// date flips over without the widget needing to wake up.
    func getTimeline(in context: Context, completion: @escaping (Timeline<CampanileEntry>) -> Void) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let entries = (0..<7).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: today).map(CampanileEntry.init)
        }
        completion(Timeline(entries: [CampanileEntry(date: .now)] + entries.dropFirst(), policy: .atEnd))
    }
}

struct CampanileWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CampanileEntry

    private func formatted(_ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter.string(from: entry.date).uppercased()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PixelText(text: formatted("EEE"), color: PixelPalette.starWarm, style: .caption)
            HStack(alignment: .bottom, spacing: 6) {
                PixelText(text: formatted("d"), color: .white, style: family == .systemSmall ? .hud : .title)
                PixelText(text: formatted("MMM"), color: .white, style: .caption)
                    .padding(.bottom, 2)
            }
            Spacer(minLength: 0)
            if family != .systemSmall {
                PixelText(text: "BEAR ROUTE", color: .white.opacity(0.85), style: .footer)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct CampanileWidget: Widget {
    let kind = "BearRouteCampanile"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CampanileProvider()) { entry in
            CampanileWidgetView(entry: entry)
                .containerBackground(for: .widget) { PixelSceneBackground(dimming: 0) }
        }
        .configurationDisplayName("Campanile")
        .description("The Bay at dusk, with today's date.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

#Preview("Small", as: .systemSmall) {
    CampanileWidget()
} timeline: {
    CampanileEntry(date: .now)
}

#Preview("Medium", as: .systemMedium) {
    CampanileWidget()
} timeline: {
    CampanileEntry(date: .now)
}
