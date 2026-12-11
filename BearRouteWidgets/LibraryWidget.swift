//
//  LibraryWidget.swift
//  BearRouteWidgets
//
//  How many campus libraries are open right now, and their hours.
//

import SwiftUI
import WidgetKit

struct LibraryLine: Identifiable, Hashable {
    let id: String
    let name: String
    let hours: String
    let isOpen: Bool
}

struct LibraryEntry: TimelineEntry {
    let date: Date
    let openCount: Int
    /// Open branches first, the big study spots leading.
    let libraries: [LibraryLine]
    let failed: Bool

    static func sample(_ date: Date = .now) -> LibraryEntry {
        LibraryEntry(date: date, openCount: 14, libraries: [
            LibraryLine(id: "1", name: "Moffitt", hours: "8 a.m.-2 a.m.", isOpen: true),
            LibraryLine(id: "2", name: "Doe", hours: "8 a.m.-10 p.m.", isOpen: true),
            LibraryLine(id: "3", name: "Grimes", hours: "9 a.m.-9 p.m.", isOpen: true),
            LibraryLine(id: "4", name: "East Asian", hours: "9 a.m.-5 p.m.", isOpen: true),
            LibraryLine(id: "5", name: "Bancroft", hours: "Closed today", isOpen: false),
        ], failed: false)
    }
}

enum LibraryWidgetLogic {
    /// The branches students check most, shown first when open.
    private static let favorites = ["Moffitt", "Doe", "Engineering", "East Asian", "Main (Gardner)"]

    /// A short, widget-sized branch name.
    static func shortName(_ name: String) -> String {
        if name.contains("Engineering") { return "Grimes" }
        var short = name
        for suffix in [" Library", " Memorial"] {
            short = short.replacingOccurrences(of: suffix, with: "")
        }
        return short
    }

    static func lines(from libraries: [Library]) -> [LibraryLine] {
        func rank(_ library: Library) -> Int {
            favorites.firstIndex { library.name.contains($0) } ?? favorites.count
        }
        return libraries
            .sorted { lhs, rhs in
                if lhs.isOpen != rhs.isOpen { return lhs.isOpen }
                return rank(lhs) < rank(rhs)
            }
            .map { LibraryLine(id: $0.id, name: shortName($0.name), hours: $0.hoursDisplay, isOpen: $0.isOpen) }
    }
}

struct LibraryProvider: TimelineProvider {
    func placeholder(in context: Context) -> LibraryEntry { .sample() }

    func getSnapshot(in context: Context, completion: @escaping (LibraryEntry) -> Void) {
        if context.isPreview {
            completion(.sample())
        } else {
            Task { completion(await Self.load()) }
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LibraryEntry>) -> Void) {
        Task {
            let entry = await Self.load()
            let refresh = Date.now.addingTimeInterval(entry.failed ? 15 * 60 : 3600)
            completion(Timeline(entries: [entry], policy: .after(refresh)))
        }
    }

    private static func load() async -> LibraryEntry {
        do {
            let result = try await LibraryService.fetchHours()
            return LibraryEntry(date: .now,
                                openCount: result.libraries.filter(\.isOpen).count,
                                libraries: LibraryWidgetLogic.lines(from: result.libraries),
                                failed: false)
        } catch {
            return LibraryEntry(date: .now, openCount: 0, libraries: [], failed: true)
        }
    }
}

struct LibraryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LibraryEntry

    private var rowCount: Int {
        switch family {
        case .systemSmall: 2
        case .systemMedium: 4
        default: 11
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PixelHeader(title: "Libraries")
            if entry.failed {
                PixelOfflineNote()
            } else {
                // The open count, big, in the pixel font.
                HStack(alignment: .bottom, spacing: 6) {
                    PixelText(text: "\(entry.openCount)", color: PixelPalette.loadingGreen, style: .hud)
                    PixelText(text: "OPEN NOW", color: .white, style: .footer)
                        .padding(.bottom, 2)
                }

                if family == .systemMedium {
                    LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading),
                                        GridItem(.flexible(), alignment: .leading)],
                              alignment: .leading, spacing: 6) {
                        ForEach(entry.libraries.prefix(rowCount)) { row($0) }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(entry.libraries.prefix(rowCount)) { row($0) }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ line: LibraryLine) -> some View {
        HStack(alignment: .top, spacing: 6) {
            PixelLED(isOn: line.isOpen)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 0) {
                Text(line.name)
                    .font(.pixelMono(11))
                    .foregroundStyle(.white)
                Text(line.hours)
                    .font(.pixelMono(9, weight: .medium))
                    .foregroundStyle(line.isOpen ? PixelPalette.starWarm : .white.opacity(0.55))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }
}

struct LibraryWidget: Widget {
    let kind = "BearRouteLibraries"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LibraryProvider()) { entry in
            LibraryWidgetView(entry: entry)
                .containerBackground(for: .widget) { PixelSceneBackground() }
        }
        .configurationDisplayName("Libraries")
        .description("How many libraries are open, and today's hours.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

#Preview("Small", as: .systemSmall) {
    LibraryWidget()
} timeline: {
    LibraryEntry.sample()
}

#Preview("Medium", as: .systemMedium) {
    LibraryWidget()
} timeline: {
    LibraryEntry.sample()
}
