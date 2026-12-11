//
//  DiningWidget.swift
//  BearRouteWidgets
//
//  The notable dishes at each dining hall today, over the pixel Bay.
//

import SwiftUI
import WidgetKit

/// One notable dish and the meal it's served at.
struct NotableLine: Hashable {
    let name: String
    let meal: String
}

/// A hall and its notable dishes for the day.
struct HallNotables: Identifiable, Hashable {
    let id: String
    let name: String
    let dishes: [NotableLine]
    /// Shown in place of dishes when there are none, e.g. "Closed".
    let emptyNote: String
}

struct DiningEntry: TimelineEntry {
    let date: Date
    /// The day whose menus are shown — tomorrow after the 9 PM cutoff.
    let menuDate: Date
    let halls: [HallNotables]
    let failed: Bool

    static func sample(_ date: Date = .now) -> DiningEntry {
        let samples: [String: [NotableLine]] = [
            "cafe3": [NotableLine(name: "Baked Salmon with Pesto", meal: "Dinner"),
                      NotableLine(name: "Chicken Alfredo", meal: "Lunch")],
            "crossroads": [NotableLine(name: "Tri-Tip with Chimichurri", meal: "Dinner")],
            "clarkkerr": [],
            "foothill": [NotableLine(name: "Baked Pork Bacon", meal: "Breakfast"),
                         NotableLine(name: "Penne Marinara", meal: "Lunch")],
            "goldenbear": [NotableLine(name: "Pesto Pasta Bowl", meal: "Lunch")],
            "studentunion": [NotableLine(name: "Lobster Roll", meal: "Lunch")],
        ]
        return DiningEntry(date: date, menuDate: date, halls: DiningHall.all.map { hall in
            HallNotables(id: hall.id, name: DiningWidgetLogic.shortName(for: hall),
                         dishes: samples[hall.id] ?? [], emptyNote: "Nothing notable")
        }, failed: false)
    }
}

/// The Dining tab's rules, restated for the widget (the view model lives in
/// the app target).
enum DiningWidgetLogic {
    static let campusTimeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
    /// Dinner is done by 9 PM campus time, after which tomorrow's menus show.
    static let rolloverHour = 21

    static func menuDate(now: Date = .now) -> Date {
        var calendar = Calendar.current
        calendar.timeZone = campusTimeZone
        let today = Calendar.current.startOfDay(for: now)
        guard calendar.component(.hour, from: now) >= rolloverHour else { return today }
        return Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today
    }

    static func shortName(for hall: DiningHall) -> String {
        switch hall.id {
        case "goldenbear": "Golden Bear"
        case "studentunion": "Student Union"
        case "qualcomm": "Qualcomm"
        case "fsm": "FSM Café"
        case "ihouse": "I-House"
        case "localxdesign": "Local x Design"
        default: hall.name
        }
    }

    /// Each hall's notable dishes, in serving order with duplicates collapsed —
    /// the same picks the Dining tab highlights.
    static func notables(from locations: [DiningLocation], on date: Date) -> [HallNotables] {
        DiningHall.all.map { hall in
            let posted = locations.first { hall.matches($0.name) }
            var dishes: [NotableLine] = []
            var seen = Set<String>()
            for period in posted?.labeledPeriods ?? [] {
                for item in period.period.items where NotableDish.matches(item.name) {
                    guard seen.insert(item.name.lowercased()).inserted else { continue }
                    dishes.append(NotableLine(name: item.name, meal: period.label))
                }
            }
            let note: String
            if posted == nil {
                note = hall.isClosed(on: date) ? hall.closedLabel : "No menu posted"
            } else {
                note = "Nothing notable"
            }
            return HallNotables(id: hall.id, name: shortName(for: hall), dishes: dishes, emptyNote: note)
        }
    }
}

struct DiningProvider: TimelineProvider {
    func placeholder(in context: Context) -> DiningEntry { .sample() }

    func getSnapshot(in context: Context, completion: @escaping (DiningEntry) -> Void) {
        if context.isPreview {
            completion(.sample())
        } else {
            Task { completion(await Self.load()) }
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DiningEntry>) -> Void) {
        Task {
            let entry = await Self.load()
            // Refresh every couple of hours, and right at the 9 PM rollover so
            // tomorrow's menus appear on time.
            var calendar = Calendar.current
            calendar.timeZone = DiningWidgetLogic.campusTimeZone
            let rollover = calendar.nextDate(after: .now,
                                             matching: DateComponents(hour: DiningWidgetLogic.rolloverHour),
                                             matchingPolicy: .nextTime) ?? .now
            let refresh = min(Date.now.addingTimeInterval(entry.failed ? 15 * 60 : 2 * 3600), rollover)
            completion(Timeline(entries: [entry], policy: .after(refresh)))
        }
    }

    private static func load() async -> DiningEntry {
        let date = DiningWidgetLogic.menuDate()
        do {
            let result = try await DiningService.fetchMenus(for: date)
            return DiningEntry(date: .now, menuDate: date,
                               halls: DiningWidgetLogic.notables(from: result.locations, on: date),
                               failed: false)
        } catch {
            return DiningEntry(date: .now, menuDate: date, halls: [], failed: true)
        }
    }
}

struct DiningWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DiningEntry

    private var dayLabel: String {
        Calendar.current.isDateInToday(entry.menuDate) ? "TODAY" : "TMRW"
    }

    /// The four dining commons always show; campus restaurants only when
    /// they have something notable, so the space goes to real picks.
    private var shownHalls: [HallNotables] {
        let commonsIDs = Set(DiningHall.all.filter(\.isResidential).map(\.id))
        return entry.halls.filter { commonsIDs.contains($0.id) || !$0.dishes.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The small widget has no room for the day tag beside the title.
            PixelHeader(title: "Notable Dishes",
                        trailing: family == .systemSmall ? nil : dayLabel,
                        style: family == .systemSmall ? .condensed : .caption)
            if entry.failed {
                PixelOfflineNote()
            } else {
                switch family {
                case .systemSmall:
                    smallList
                case .systemMedium:
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .topLeading),
                                        GridItem(.flexible(), alignment: .topLeading)],
                              alignment: .leading, spacing: 8) {
                        ForEach(shownHalls.prefix(4)) { hallBlock($0, maxDishes: 1) }
                    }
                default:
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .topLeading),
                                        GridItem(.flexible(), alignment: .topLeading)],
                              alignment: .leading, spacing: 10) {
                        ForEach(shownHalls.prefix(8)) { hallBlock($0, maxDishes: 3) }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Small: the top notable dish at each hall that has one.
    private var smallList: some View {
        let withDishes = shownHalls.filter { !$0.dishes.isEmpty }
        return VStack(alignment: .leading, spacing: 6) {
            if withDishes.isEmpty {
                Text("Nothing notable \(dayLabel == "TODAY" ? "today" : "tomorrow")")
                    .font(.pixelMono(10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
            }
            ForEach(withDishes.prefix(3)) { hall in
                VStack(alignment: .leading, spacing: 0) {
                    dishLine(hall.dishes[0], size: 10)
                    Text(hall.name)
                        .font(.pixelMono(8, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .padding(.leading, 12)
                }
            }
        }
    }

    /// A hall's name over its notable dishes (or why there are none).
    private func hallBlock(_ hall: HallNotables, maxDishes: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(hall.name.uppercased())
                .font(.pixelMono(10, weight: .heavy))
                .foregroundStyle(PixelPalette.lightYellow)
                .lineLimit(1)
            if hall.dishes.isEmpty {
                Text(hall.emptyNote)
                    .font(.pixelMono(9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            } else {
                ForEach(hall.dishes.prefix(maxDishes), id: \.self) { dishLine($0, size: 10) }
                if hall.dishes.count > maxDishes {
                    Text("+\(hall.dishes.count - maxDishes) more")
                        .font(.pixelMono(8, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.leading, 12)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A gold star, then the dish name.
    private func dishLine(_ dish: NotableLine, size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "star.fill")
                .font(.system(size: size - 3))
                .foregroundStyle(PixelPalette.towerLightYellow)
            Text(dish.name)
                .font(.pixelMono(size))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
    }
}

struct DiningWidget: Widget {
    let kind = "BearRouteDining"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DiningProvider()) { entry in
            DiningWidgetView(entry: entry)
                .containerBackground(for: .widget) { PixelSceneBackground() }
        }
        .configurationDisplayName("Notable Dishes")
        .description("The standout dishes at each dining hall.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

#Preview("Small", as: .systemSmall) {
    DiningWidget()
} timeline: {
    DiningEntry.sample()
}

#Preview("Medium", as: .systemMedium) {
    DiningWidget()
} timeline: {
    DiningEntry.sample()
}

#Preview("Large", as: .systemLarge) {
    DiningWidget()
} timeline: {
    DiningEntry.sample()
}
