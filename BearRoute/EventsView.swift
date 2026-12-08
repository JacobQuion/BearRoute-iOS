//
//  EventsView.swift
//  Bear Route
//

import SwiftUI
import Combine

/// The Events tab's quick selection under the category pills.
enum EventsQuickFilter: String, CaseIterable, Identifiable {
    case today, freeFood, popular

    var id: String { rawValue }

    var label: String {
        switch self {
        case .today: "Today"
        case .freeFood: "Free Food"
        case .popular: "Popular"
        }
    }
}

@MainActor
final class EventsViewModel: ObservableObject {
    @Published private(set) var events: [CampusEvent] = []
    @Published private(set) var isLive = true
    @Published private(set) var fetchedAt: Date?
    @Published var isLoading = false

    @Published var searchText = ""
    /// Nil means every category.
    @Published var category: EventCategory?
    /// Nil means everything.
    @Published var quickFilter: EventsQuickFilter?

    var hasActiveFilters: Bool {
        category != nil || quickFilter != nil
            || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func clearFilters() {
        searchText = ""
        category = nil
        quickFilter = nil
    }

    /// Everything matching the search box, pills and quick selection.
    var filtered: [CampusEvent] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let now = Date()
        return events.filter { event in
            if let category, event.category != category { return false }
            switch quickFilter {
            case .today: if !event.isOn(now) { return false }
            case .freeFood: if !event.hasFreeFood { return false }
            case .popular: if !event.isPopular { return false }
            case nil: break
            }
            guard !query.isEmpty else { return true }
            return [event.title, event.host ?? "", event.location ?? "", event.category.label]
                .contains { $0.lowercased().contains(query) }
        }
    }

    /// Filtered dated events, bucketed by day in date order.
    var scheduledByDay: [(day: Date, events: [CampusEvent])] {
        let calendar = Calendar.current
        let scheduled = filtered.filter { $0.kind == .scheduled }
        let groups = Dictionary(grouping: scheduled) { calendar.startOfDay(for: $0.start ?? Date()) }
        return groups.keys.sorted().map { day in
            (day, groups[day, default: []].sorted { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) })
        }
    }

    /// Filtered anytime listings, popular ones first.
    var anytime: [CampusEvent] {
        filtered
            .filter { $0.kind == .anytime }
            .sorted { lhs, rhs in
                if lhs.isPopular != rhs.isPopular { return lhs.isPopular }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
    }

    var updatedText: String? {
        guard let fetchedAt else { return nil }
        let source = isLive ? "events.berkeley.edu" : "usual schedules"
        return "Updated \(fetchedAt.formatted(date: .omitted, time: .shortened)) · \(source)"
    }

    static func label(for date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    func load() async {
        isLoading = true
        let result = await EventsService.fetchAll()
        events = result.events
        isLive = result.isLive
        fetchedAt = result.fetchedAt
        isLoading = false
    }
}

// MARK: - Screen

struct EventsView: View {
    /// Supplied by `ContentView`, so loaded events survive tab switches.
    @ObservedObject var model: EventsViewModel
    /// Bumped by the top bar's refresh button.
    @Environment(\.refreshToken) private var refreshToken

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    Text("Events")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .accessibilityAddTraits(.isHeader)

                    EventsFilterBar(model: model)

                    content
                }
                .padding(.vertical, 16)
                .padding(.horizontal, 4)
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("Events")
            .navigationBarTitleDisplayMode(.inline)
            // The app's top bar names the section and carries refresh.
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await model.load() }
            .onChange(of: refreshToken) { _, _ in
                Task { await model.load() }
            }
            .task {
                if model.events.isEmpty && !model.isLoading { await model.load() }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.events.isEmpty && model.isLoading {
            ProgressView("Loading events")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
        } else {
            if !model.isLive {
                offlineNotice
            }

            let days = model.scheduledByDay
            let anytime = model.anytime

            if days.isEmpty && anytime.isEmpty {
                emptyState
            }

            // The Professional listings (company recruiting, career
            // resources) lead the list, ahead of the dated events; the other
            // anytime spots follow them.
            let professional = anytime.filter { $0.category == .careers }
            let otherAnytime = anytime.filter { $0.category != .careers }

            anytimeSection(professional, title: EventCategory.careers.label)

            ForEach(days, id: \.day) { group in
                sectionTitle(EventsViewModel.label(for: group.day))
                ForEach(group.events) { event in
                    EventCard(event: event)
                }
            }

            anytimeSection(otherAnytime, title: "Anytime")

            if let updated = model.updatedText {
                Text(updated)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private func anytimeSection(_ anytime: [CampusEvent], title: String) -> some View {
        if !anytime.isEmpty {
            sectionTitle(title)
            ForEach(anytime) { event in
                EventCard(event: event)
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(Theme.readableBlue)
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
    }

    /// Shown when the live calendar couldn't be reached and the usual
    /// series are standing in.
    private var offlineNotice: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(Theme.notableGold)
            Text("Couldn't reach the campus calendar, so talks are shown at their usual times.")
                .font(.subheadline)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.system(size: 40))
                .foregroundStyle(Theme.californiaGold)
            Text("No events match")
                .font(.headline)
            if model.hasActiveFilters {
                Button("Clear filters") {
                    withAnimation { model.clearFilters() }
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.control)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }
}

// MARK: - Filter bar

/// The search field, category pills and quick selection.
private struct EventsFilterBar: View {
    @ObservedObject var model: EventsViewModel

    private var isSearching: Bool {
        !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            searchField
                .padding(.horizontal, 8)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    pill("All", symbol: "square.grid.2x2", isOn: model.category == nil) {
                        model.category = nil
                    }
                    ForEach(EventCategory.filterable) { category in
                        pill(category.label, symbol: category.symbol,
                             isOn: model.category == category) {
                            model.category = model.category == category ? nil : category
                        }
                    }
                }
                .padding(.horizontal, 8)
            }

            Picker("Show", selection: $model.quickFilter) {
                ForEach(EventsQuickFilter.allCases) { filter in
                    Text(filter.label).tag(EventsQuickFilter?.some(filter))
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 8)
        }
    }

    /// Mirrors the Dining and Library tabs' capsule search field.
    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.footnote)
                .foregroundStyle(.secondary)
            TextField("Search events, places, companies", text: $model.searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if isSearching {
                Button {
                    model.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Capsule().fill(Color.primary.opacity(0.08)))
    }

    /// A filter capsule in the Dining menu's filter-button style.
    private func pill(_ text: String, symbol: String, isOn: Bool,
                      onColor: Color = Theme.lawrence, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { action() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 11))
                Text(text).lineLimit(1)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Capsule().fill(isOn ? onColor : Color.primary.opacity(0.10)))
            .foregroundStyle(isOn ? (onColor == Theme.notableGold ? .black : .white) : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Card

/// One event or listing: thumbnail, category, title, when, where and cost,
/// with "Route Here" into Apple Maps. Tapping the card opens its page.
struct EventCard: View {
    let event: CampusEvent
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            EventThumbnail(event: event, size: 76)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Label(event.category.label, systemImage: event.category.symbol)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.readableBlue)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if event.isPopular {
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(Theme.notableGold)
                            .accessibilityLabel("Popular")
                    }
                }

                Text(event.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                detail(icon: event.kind == .scheduled ? "clock" : "calendar", text: whenText)
                if let location = event.location {
                    detail(icon: "mappin.and.ellipse", text: location)
                } else if event.isOnline {
                    detail(icon: "globe", text: "Online")
                }
                if let host = event.host, host != event.title, !event.title.hasPrefix(host) {
                    detail(icon: "person.2", text: host)
                }

                HStack(spacing: 8) {
                    if let cost = event.cost, !cost.isEmpty {
                        Text(cost)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(event.isFree ? Color.green.opacity(0.2) : Color.primary.opacity(0.1)))
                            .foregroundStyle(event.isFree ? Color.green : Color.primary)
                    }
                    Spacer(minLength: 0)
                    routeButton
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .onTapGesture {
            if let url = event.pageURL { openURL(url) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the event's page")
    }

    /// Apple Maps directions, or a link out for online-only listings.
    @ViewBuilder
    private var routeButton: some View {
        if let route = event.routeURL {
            Link(destination: route) {
                Label("Route Here", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Theme.control))
                    .foregroundStyle(.white)
            }
            .accessibilityLabel("Route to \(event.location ?? event.title)")
        } else if let page = event.pageURL {
            Link(destination: page) {
                Label(event.category == .careers ? "Apply" : "Join Online", systemImage: "arrow.up.right")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.primary.opacity(0.12)))
                    .foregroundStyle(.primary)
            }
        }
    }

    private func detail(icon: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(Theme.californiaGold)
                .frame(width: 14)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    /// "Today · 4:00 – 5:00 PM", "All day", or an anytime listing's hours.
    private var whenText: String {
        guard event.kind == .scheduled, let start = event.start else {
            return event.hours ?? "Anytime"
        }
        if event.isSeed, let hours = event.hours {
            return "\(hours) · usual time"
        }
        let day = EventsViewModel.label(for: start)
        if event.isAllDay { return "\(day) · All day" }
        let startTime = start.formatted(date: .omitted, time: .shortened)
        if let end = event.end, end > start, Calendar.current.isDate(end, inSameDayAs: start) {
            return "\(day) · \(startTime) – \(end.formatted(date: .omitted, time: .shortened))"
        }
        return "\(day) · \(startTime)"
    }
}

// MARK: - Thumbnail

/// An event's picture: its photo cropped to fill, or its website's logo
/// inset on the card color. Falls back to the category's symbol.
struct EventThumbnail: View {
    let event: CampusEvent
    var size: CGFloat = 76

    @State private var url: URL?
    @State private var isLogo = false

    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(isLogo ? Color.white : Theme.berkeleyBlue.opacity(0.6))
            .frame(width: size, height: size)
            .overlay {
                CachedImage(url: url) {
                    Image(systemName: event.category.symbol)
                        .font(.system(size: size * 0.32))
                        .foregroundStyle(Theme.californiaGold.opacity(0.7))
                }
                .padding(isLogo ? size * 0.2 : 0)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1.5)
            )
            .accessibilityHidden(true)
            .task(id: event.id) {
                let resolved = await EventThumbnailResolver.shared.thumbnail(for: event)
                isLogo = resolved.isLogo
                url = resolved.url
            }
    }
}

#Preview {
    EventsView(model: EventsViewModel())
        .preferredColorScheme(.dark)
}
