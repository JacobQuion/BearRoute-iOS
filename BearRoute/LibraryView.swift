//
//  LibraryView.swift
//  Bear Route
//

import SwiftUI
import Combine

@MainActor
final class LibraryViewModel: ObservableObject {
    @Published private(set) var libraries: [Library] = []
    @Published private(set) var fetchedAt: Date?
    @Published var isLoading = false
    @Published var errorMessage: String?

    @Published var searchText = ""
    @Published var openNowOnly = false

    @Published var selectedDate: Date = Calendar.current.startOfDay(for: Date())

    /// Whether the selected day is today, which is when "open now" and live
    /// status still make sense.
    var isViewingToday: Bool { Calendar.current.isDateInToday(selectedDate) }

    /// A week-long window around today, matching the Dining tab's day picker.
    var selectableDates: [Date] {
        (-1...6).compactMap {
            Calendar.current.date(byAdding: .day, value: $0,
                                  to: Calendar.current.startOfDay(for: Date()))
        }
    }

    var dateLabel: String { Self.label(for: selectedDate) }

    static func label(for date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d"
        return formatter.string(from: date)
    }

    /// The marquee branches, pinned to the top of the list in this order
    /// regardless of the usual open-first sort.
    static let pinnedNames = [
        "Doe Library",
        "Main (Gardner) Stacks",
        "Moffitt Library",
        "Engineering & Mathematical Sciences Library",  // shown as "Grimes (…)"
        "East Asian Library",
        "Business Library"
    ]

    /// A library's position among the pinned branches, or a value past the end
    /// for everything else — so pinned ones sort first, in listed order.
    private func pinnedRank(_ library: Library) -> Int {
        Self.pinnedNames.firstIndex(of: library.name) ?? Self.pinnedNames.count
    }

    /// Branches matching the search box and the "open now" toggle. Doe, Main
    /// Stacks and Moffitt are pinned to the top; the rest follow with open ones
    /// first and then alphabetically.
    var filtered: [Library] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return libraries
            .filter { library in
                if openNowOnly && !library.isOpen { return false }
                guard !query.isEmpty else { return true }
                return library.name.lowercased().contains(query)
                    || library.displayName.lowercased().contains(query)
                    || library.address.lowercased().contains(query)
            }
            .sorted { lhs, rhs in
                let lhsRank = pinnedRank(lhs), rhsRank = pinnedRank(rhs)
                if lhsRank != rhsRank { return lhsRank < rhsRank }
                if lhs.isOpen != rhs.isOpen { return lhs.isOpen && !rhs.isOpen }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    var openCount: Int { libraries.filter(\.isOpen).count }

    var updatedText: String? {
        guard let fetchedAt else { return nil }
        let day = isViewingToday ? "today's hours" : "hours for \(dateLabel.lowercased())"
        return "Updated \(fetchedAt.formatted(date: .omitted, time: .shortened)) · \(day)"
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        do {
            let result = try await LibraryService.fetchHours(for: selectedDate)
            libraries = result.libraries
            fetchedAt = result.fetchedAt
        } catch {
            libraries = []
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

// MARK: - Screen

struct LibraryView: View {
    /// Supplied by `ContentView`, which starts loading it during the splash.
    @ObservedObject var model: LibraryViewModel
    @State private var selected: Library?

    /// The favorited branches' ids, comma-separated, in the order they were
    /// favorited. Persisted so the big cards survive relaunches.
    @AppStorage("favoriteLibraryIDs") private var favoriteIDsRaw = ""

    /// Set once Doe and Moffitt have been favorited out of the box, so
    /// they're seeded a single time and the user's own changes stick.
    @AppStorage("didSeedFavoriteLibraries") private var didSeedFavorites = false

    /// The branches favorited out of the box, by name, since their ids only
    /// arrive with the fetched hours.
    private static let starterFavoriteNames = ["Doe Library", "Moffitt Library"]
    /// Bumped by the top bar's refresh button.
    @Environment(\.refreshToken) private var refreshToken

    /// True while re-fetching hours for a freshly picked day, which drives the
    /// animated skeleton so the switch reads as "loading" rather than stale.
    @State private var isSwitchingDay = false

    var body: some View {
        NavigationStack {
            Group {
                if (model.libraries.isEmpty && model.isLoading) || isSwitchingDay {
                    LibraryLoadingView(dayLabel: model.dateLabel)
                        .transition(.opacity)
                } else if let errorMessage = model.errorMessage, model.libraries.isEmpty {
                    errorState(errorMessage)
                } else {
                    list
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: isSwitchingDay)
            .navigationTitle("Libraries")
            .navigationBarTitleDisplayMode(.inline)
            // The app's top bar names the section and carries refresh, so the
            // root screen drops its own bar; branch details keep theirs.
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $selected) { library in
                LibraryDetailView(library: library)
            }
            .refreshable { await model.load() }
            .onChange(of: refreshToken) { _, _ in
                Task { await model.load() }
            }
            .onChange(of: model.selectedDate) { _, _ in
                isSwitchingDay = true
                Task {
                    await model.load()
                    isSwitchingDay = false
                }
            }
            .task {
                // The prefetch in ContentView usually covers this; only load here
                // if it hasn't run (and isn't already in flight).
                if model.libraries.isEmpty && !model.isLoading { await model.load() }
                seedFavoritesIfNeeded()
            }
            .onChange(of: model.libraries.isEmpty) { _, _ in seedFavoritesIfNeeded() }
        }
    }

    private var isSearching: Bool {
        !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A single top row mirroring the Dining tab: a compact day selector on the
    /// left and an inline library search field on the right.
    private var searchDayBar: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("Day", selection: $model.selectedDate) {
                    ForEach(model.selectableDates, id: \.self) { date in
                        Text(LibraryViewModel.label(for: date)).tag(date)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.footnote)
                    Text(model.dateLabel)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                .foregroundStyle(.primary)
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                TextField("Search libraries", text: $model.searchText)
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
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Capsule().fill(Color.primary.opacity(0.08)))
        }
    }

    // MARK: Favorites

    private var favoriteIDs: [String] {
        favoriteIDsRaw.split(separator: ",").map(String.init)
    }

    /// Favorited branches, most recently favorited last.
    private var favoriteLibraries: [Library] {
        favoriteIDs.compactMap { id in model.libraries.first { $0.id == id } }
    }

    private func isFavorite(_ library: Library) -> Bool {
        favoriteIDs.contains(library.id)
    }

    private func toggleFavorite(_ library: Library) {
        var ids = favoriteIDs
        if let index = ids.firstIndex(of: library.id) {
            ids.remove(at: index)
        } else {
            ids.append(library.id)
        }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            favoriteIDsRaw = ids.joined(separator: ",")
        }
    }

    private func seedFavoritesIfNeeded() {
        guard !didSeedFavorites, !model.libraries.isEmpty else { return }
        let ids = Self.starterFavoriteNames.compactMap { name in
            model.libraries.first { $0.name == name }?.id
        }
        favoriteIDsRaw = ids.joined(separator: ",")
        didSeedFavorites = true
    }

    // MARK: List

    /// Laid out like the Dining tab: the day/search bar, a strip of round
    /// branch thumbnails (tap to favorite), the favorites as big photo cards,
    /// then every other branch as a compact row. A search swaps everything
    /// below the bar for the matching branches.
    private var list: some View {
        List {
            Section {
                searchDayBar
                    .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } header: {
                sectionTitle("Libraries")
            }

            if isSearching {
                Section {
                    ForEach(model.filtered) { library in
                        compactRowButton(for: library)
                    }
                } header: {
                    sectionTitle("Results")
                }
            } else {
                libraryStrip
                favoritesSection
                moreSection
            }
        }
        .listSectionSpacing(8)
        // A set top inset so the day/search bar sits a short, even gap below
        // the app's header, matching the Dining tab.
        .contentMargins(.top, 18, for: .scrollContent)
    }

    /// A bold, sentence-case header for the list's sections.
    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.title3.weight(.bold))
            // An explicit label color: List headers otherwise dim to gray.
            .foregroundStyle(Color(uiColor: .label))
            .textCase(nil)
    }

    // MARK: Library strip

    /// Every branch as a round thumbnail in a horizontal row, the marquee
    /// ones first. Tapping one favorites it; long-press offers its details.
    private var libraryStrip: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(model.filtered) { library in
                        libraryBubble(library)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } header: {
            HStack {
                Spacer()
                Text("Tap to favorite")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textCase(nil)
            }
        }
    }

    private func libraryBubble(_ library: Library) -> some View {
        let favorite = isFavorite(library)
        return Button {
            toggleFavorite(library)
        } label: {
            VStack(spacing: 6) {
                LibraryImage(url: library.imageURL, height: 64, width: 64, cornerRadius: 32)
                    .padding(3)
                    .overlay(
                        Circle().stroke(favorite ? Theme.lawrence : Color.primary.opacity(0.12),
                                        lineWidth: favorite ? 3 : 1.5)
                    )
                    // A heart once favorited, a plus while it can be added.
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: favorite ? "heart.fill" : "plus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(favorite ? Color.pink : Theme.foundersRock))
                            .overlay(Circle().stroke(Color(.systemGroupedBackground), lineWidth: 2.5))
                    }
                    // An open/closed dot, like the Dining strip's live badge.
                    .overlay(alignment: .topTrailing) {
                        Circle()
                            .fill(library.isOpen ? Color.green : Color.gray)
                            .frame(width: 12, height: 12)
                            .overlay(Circle().stroke(Color(.systemGroupedBackground), lineWidth: 2.5))
                            .padding(4)
                    }
                Text(shortName(for: library))
                    .font(.caption2.weight(favorite ? .semibold : .medium))
                    .foregroundStyle(favorite ? .primary : .secondary)
                    .lineLimit(1)
                    .frame(width: 74)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("View Details", systemImage: "info.circle") { selected = library }
            Button(favorite ? "Remove from Favorites" : "Add to Favorites",
                   systemImage: favorite ? "heart.slash" : "heart") {
                toggleFavorite(library)
            }
        }
        .accessibilityLabel("\(library.displayName), \(library.statusText)")
        .accessibilityValue(favorite ? "Favorite" : "")
        .accessibilityHint(favorite ? "Removes it from favorites" : "Adds it to favorites")
    }

    /// A name short enough to sit under a thumbnail: "Doe Library" → "Doe",
    /// "Grimes (Engineering & …)" → "Grimes", and Main (Gardner) Stacks →
    /// "Stacks", as students call it.
    private func shortName(for library: Library) -> String {
        if library.name == "Main (Gardner) Stacks" { return "Stacks" }
        var name = library.displayName
        if let paren = name.firstIndex(of: "(") {
            name = String(name[..<paren])
        }
        name = name.replacingOccurrences(of: " Library", with: "")
        return name.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Favorites

    private var favoritesSection: some View {
        Section {
            if favoriteLibraries.isEmpty {
                favoritesHint
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                    .listRowBackground(Color.clear)
            } else {
                ForEach(favoriteLibraries) { library in
                    favoriteCard(for: library)
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
        } header: {
            sectionTitle("Favorites")
        }
    }

    /// Shown in place of the big cards until something's favorited.
    private var favoritesHint: some View {
        VStack(spacing: 8) {
            Image(systemName: "heart.circle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.pink)
            Text("No favorites yet")
                .font(.headline)
            Text("Tap a library above to pin it here.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.4),
                              style: StrokeStyle(lineWidth: 1.5, dash: [6]))
        )
    }

    /// A favorite branch as a big photo card: an un-favorite heart and its
    /// open/closed status over the photo, the name and hours beneath. Tapping
    /// it opens the branch's details. (A tap gesture rather than a Button, so
    /// the heart can be its own button inside the card.)
    private func favoriteCard(for library: Library) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            LibraryImage(url: library.imageURL, height: 200, cornerRadius: 22)
                .overlay(alignment: .topTrailing) {
                    Button {
                        toggleFavorite(library)
                    } label: {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.pink)
                            .frame(width: 36, height: 36)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.borderless)
                    .padding(12)
                    .accessibilityLabel("Remove \(library.displayName) from favorites")
                }
                .overlay(alignment: .bottomTrailing) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(library.isOpen ? Color.green : Color.gray)
                            .frame(width: 8, height: 8)
                        Text(library.statusText)
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(.black.opacity(0.6)))
                    .padding(12)
                }

            HStack(spacing: 12) {
                LibraryImage(url: library.imageURL, height: 44, width: 44, cornerRadius: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(library.displayName)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(hoursLine(for: library))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
        }
        .contentShape(Rectangle())
        .onTapGesture { selected = library }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { selected = library }
    }

    /// The selected day's hours, or a gentle note when none are posted.
    private func hoursLine(for library: Library) -> String {
        library.hoursToday.isEmpty ? "No hours posted" : library.hoursToday
    }

    // MARK: More libraries

    /// Every branch that isn't favorited, as compact rows, with the
    /// all / open-now filter in the section header.
    private var moreSection: some View {
        Section {
            ForEach(model.filtered.filter { !isFavorite($0) }) { library in
                compactRowButton(for: library)
            }
        } header: {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle(favoriteLibraries.isEmpty ? "All Libraries" : "More Libraries")
                Picker("Show", selection: $model.openNowOnly) {
                    Text("All (\(model.libraries.count))").tag(false)
                    Text("\(model.isViewingToday ? "Open now" : "Open") (\(model.openCount))").tag(true)
                }
                .pickerStyle(.segmented)
                .textCase(nil)
            }
            .padding(.bottom, 4)
        } footer: {
            if let updated = model.updatedText {
                Text(updated)
            }
        }
    }

    private func compactRowButton(for library: Library) -> some View {
        Button {
            selected = library
        } label: {
            HStack(spacing: 12) {
                LibraryImage(url: library.imageURL, height: 52, width: 52, cornerRadius: 12)
                VStack(alignment: .leading, spacing: 2) {
                    Text(library.displayName)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    HStack(spacing: 5) {
                        Text(library.statusText)
                            .foregroundStyle(library.isOpen ? Color.green : Color.secondary)
                        if !library.hoursToday.isEmpty,
                           !library.hoursToday.lowercased().hasPrefix(library.statusText.lowercased()) {
                            Text("· \(library.hoursToday)")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.subheadline)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 44))
                .foregroundStyle(Theme.californiaGold)
            Text("Couldn't reach the Library")
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Try again") {
                Task { await model.load() }
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.control)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Loading

/// An animated skeleton shown while hours load — either on first launch or when
/// the user picks a different day. Placeholder cards mirror the real row layout
/// and a light sweep glides across them so the wait reads as lively, not frozen.
struct LibraryLoadingView: View {
    let dayLabel: String

    /// Drives the sweeping highlight; animates continuously while visible.
    @State private var sweep = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading hours for \(dayLabel.lowercased())")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
                .padding(.top, 8)

                ForEach(0..<4, id: \.self) { _ in
                    card
                }
            }
            .padding(16)
        }
        .disabled(true)
        .onAppear {
            withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) {
                sweep = true
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            block(height: 130)
            block(height: 14).frame(width: 170)
            block(height: 12).frame(width: 110)
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func block(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Color.primary.opacity(0.10))
            .frame(height: height)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(
                GeometryReader { geo in
                    LinearGradient(
                        colors: [.clear, Color.white.opacity(0.22), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: geo.size.width * 0.5)
                    .offset(x: sweep ? geo.size.width : -geo.size.width * 0.5)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Image

/// A small in-memory cache of decoded branch photos, keyed by URL. Backed by
/// `NSCache`, so it evicts itself under memory pressure. Lets an already-seen
/// photo render immediately when its row is rebuilt (scrolling, day changes)
/// instead of dropping back to a placeholder while it re-decodes.
@MainActor
enum ImageMemoryCache {
    private static let cache = NSCache<NSURL, UIImage>()

    static func image(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    static func store(_ image: UIImage, for url: URL) {
        cache.setObject(image, forKey: url as NSURL)
    }
}

/// Loads and displays a remote image, serving already-decoded ones from
/// `ImageMemoryCache` synchronously so there's no placeholder flash on reuse.
/// Falls back to the `placeholder` while a first-time image downloads.
struct CachedImage<Placeholder: View>: View {
    private let url: URL?
    private let placeholder: Placeholder
    @State private var image: UIImage?

    init(url: URL?, @ViewBuilder placeholder: () -> Placeholder) {
        self.url = url
        self.placeholder = placeholder()
        // Seed synchronously from the cache so a known image shows on first frame.
        _image = State(initialValue: url.flatMap { ImageMemoryCache.image(for: $0) })
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        }
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let url, image == nil else { return }
        if let cached = ImageMemoryCache.image(for: url) {
            image = cached
            return
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let decoded = UIImage(data: data) else { return }
        ImageMemoryCache.store(decoded, for: url)
        image = decoded
    }
}

/// A branch photo cropped to a uniform size, so every row and header lines up
/// regardless of the source image's dimensions. Shows a themed placeholder
/// while loading or if the image is missing. Fills the available width
/// unless a fixed `width` is given; a corner radius of half the size makes
/// the circular thumbnails in the library strip.
struct LibraryImage: View {
    let url: URL?
    let height: CGFloat
    var width: CGFloat? = nil
    var cornerRadius: CGFloat = 12

    var body: some View {
        Rectangle()
            .fill(Theme.card)
            .frame(width: width, height: height)
            .overlay {
                CachedImage(url: url) {
                    Image(systemName: "books.vertical.fill")
                        .font(.system(size: min(30, height * 0.4)))
                        .foregroundStyle(Theme.californiaGold.opacity(0.6))
                }
            }
            .frame(maxWidth: width ?? .infinity)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1.5)
            )
    }
}

// MARK: - Detail

struct LibraryDetailView: View {
    let library: Library

    var body: some View {
        List {
            Section {
                LibraryImage(url: library.imageURL, height: 180)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } footer: {
                if let credit = LibraryService.photoCredits[library.name] {
                    Text(credit)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                HStack(spacing: 8) {
                    Image(systemName: library.isOpen ? "circle.fill" : "circle")
                        .font(.system(size: 10))
                        .foregroundStyle(library.isOpen ? Color.green : Color.secondary)
                    Text(library.statusText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(library.isOpen ? Color.green : Color.secondary)
                    Spacer()
                    Text(library.hoursDisplay)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                }
            } header: {
                Text("Today")
                    .foregroundStyle(Theme.readableBlue)
                    .textCase(nil)
            }

            if !library.address.isEmpty {
                Section {
                    Text(library.address)
                        .font(.subheadline)
                        .textSelection(.enabled)
                } header: {
                    Text("Address")
                        .foregroundStyle(Theme.readableBlue)
                        .textCase(nil)
                }
            }

            Section {
                if let appleMapsURL {
                    linkRow(icon: "map.fill", title: "Directions in Apple Maps", url: appleMapsURL)
                }
                if let phone = library.phone, let telURL = URL(string: "tel:\(phone.filter { $0.isNumber })") {
                    linkRow(icon: "phone", title: phone, url: telURL)
                }
                if let pageURL = library.pageURL {
                    linkRow(icon: "safari", title: "Library page", url: pageURL)
                }
            }
        }
        .navigationTitle(library.displayName)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// A native Apple Maps directions link to the branch, built from its name and
    /// address so users aren't forced into a third-party maps app.
    private var appleMapsURL: URL? {
        let cleanedAddress = library.address.replacingOccurrences(of: "\n", with: ", ")
        let destination = cleanedAddress.isEmpty ? library.name : "\(library.name), \(cleanedAddress)"
        var components = URLComponents(string: "http://maps.apple.com/")
        components?.queryItems = [URLQueryItem(name: "daddr", value: destination)]
        return components?.url
    }

    private func linkRow(icon: String, title: String, url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(Theme.californiaGold)
                    .frame(width: 22)
                Text(title)
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

#Preview {
    LibraryView(model: LibraryViewModel())
}
