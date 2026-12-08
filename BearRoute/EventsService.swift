//
//  EventsService.swift
//  Bear Route
//
//  Campus events come from UC Berkeley's LiveWhale calendar, which serves
//  JSON for the main calendar and for any single group:
//
//      https://events.berkeley.edu/live/json/events/max/200/response_fields/…/
//      https://events.berkeley.edu/live/json/events/group/College%20of%20Chemistry/…
//
//  The plain feed only carries ids, titles and dates; `response_fields` adds
//  the location, coordinates, 80×80 thumbnail, hosting group and event types.
//  The main calendar is merged with the EECS, Engineering and Chemistry group
//  feeds so departmental talks show up even when the main feed is crowded.
//
//  Alongside the dated events sit evergreen "anytime" listings: local spots
//  (the Botanical Garden, the Marina, Tilden, …) and company student
//  recruiting pages. If the calendar can't be reached, a few regular series
//  (the EECS Colloquium, the Organic Chemistry Seminar, …) stand in for it.
//

import Foundation

// MARK: - Model

enum EventCategory: String, CaseIterable, Identifiable {
    case careers, eecs, engineering, chemistry, talks, outdoors, arts
    /// Everything else on the campus calendar; shown under "All" only.
    case campus

    var id: String { rawValue }

    /// The categories offered as filter pills.
    static var filterable: [EventCategory] { allCases.filter { $0 != .campus } }

    var label: String {
        switch self {
        case .eecs: "Tech"
        case .engineering: "Engineering"
        case .chemistry: "Chemistry"
        case .talks: "Talks & Conferences"
        case .careers: "Professional"
        case .outdoors: "Outdoors & Waterfront"
        case .arts: "Arts & Social"
        case .campus: "Campus"
        }
    }

    var symbol: String {
        switch self {
        case .eecs: "cpu"
        case .engineering: "gearshape.2"
        case .chemistry: "flask"
        case .talks: "mic"
        case .careers: "briefcase"
        case .outdoors: "leaf"
        case .arts: "paintpalette"
        case .campus: "building.columns"
        }
    }
}

enum EventKind: String, CaseIterable, Identifiable {
    /// A dated event on the calendar.
    case scheduled
    /// A place or listing that's available any day.
    case anytime

    var id: String { rawValue }
}

struct EventCoordinate: Hashable {
    let latitude: Double
    let longitude: Double
}

/// One card in the Events tab: either a dated campus event or an evergreen
/// activity/recruiting listing.
struct CampusEvent: Identifiable, Hashable {
    let id: String
    let title: String
    let kind: EventKind
    let category: EventCategory
    /// The hosting department, group or company.
    var host: String? = nil
    var start: Date? = nil
    var end: Date? = nil
    var isAllDay = false
    /// Opening hours or schedule for anytime listings, e.g. "Daily · 9 AM – 5 PM".
    var hours: String? = nil
    /// The building or place, as the calendar prints it.
    var location: String? = nil
    var coordinate: EventCoordinate? = nil
    /// E.g. "Free", "Free w/ Cal ID", "$".
    var cost: String? = nil
    var isPopular = false
    var isOnline = false
    /// A stand-in from the usual schedule, shown when the live calendar
    /// couldn't be reached.
    var isSeed = false
    /// The event's own photo, when it has one.
    var thumbnailURL: URL? = nil
    /// A Wikipedia article whose lead photo represents the place.
    var wikipediaTitle: String? = nil
    /// Whose logo to show when there's no photo, e.g. "meta.com".
    var logoDomain: String? = nil
    var pageURL: URL? = nil

    var isFree: Bool { cost?.lowercased().contains("free") ?? false }

    /// Whether it looks like there's free food: the title or cost mentions
    /// food, and it's either free or lists no cost (most campus talks don't).
    var hasFreeFood: Bool {
        guard isFree || cost == nil else { return false }
        let text = (title + " " + (cost ?? "")).lowercased()
        return Self.foodWords.contains { text.contains($0) }
    }

    private static let foodWords = [
        "food", "pizza", "lunch", "breakfast", "brunch", "dinner", "snack",
        "refreshment", "boba", "coffee", "donut", "doughnut", "bagel", "taco",
        "bbq", "barbecue", "ice cream", "cookie", "potluck", "treats", "dessert"
    ]

    /// Whether it's on (or available) on the day containing `date`.
    func isOn(_ date: Date) -> Bool {
        guard kind == .scheduled, let start else { return true }
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: date)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return false }
        return start < dayEnd && (end ?? start) >= dayStart
    }

    /// Apple Maps directions to the event, the same way the Gym and Library
    /// tabs route: by coordinates when known, otherwise by building name.
    /// Nil for online-only events, which have nowhere to route to.
    var routeURL: URL? {
        guard !isOnline else { return nil }
        let destination: String
        if let coordinate {
            destination = "\(coordinate.latitude),\(coordinate.longitude)"
        } else if let location, !location.isEmpty {
            destination = "\(location), Berkeley, CA"
        } else {
            return nil
        }
        var components = URLComponents(string: "http://maps.apple.com/")
        components?.queryItems = [URLQueryItem(name: "daddr", value: destination)]
        return components?.url
    }
}

struct EventsFetchResult {
    let events: [CampusEvent]
    /// False when every feed failed and the seed series stand in.
    let isLive: Bool
    let fetchedAt: Date
}

// MARK: - Service

struct EventsService {

    private static let base = "https://events.berkeley.edu/live/json/events/"
    private static let fields = "response_fields/location,location_latitude,location_longitude,thumbnail,group_title,event_types/"

    /// Group feeds merged into the main calendar, each with the category its
    /// events lean toward.
    private static let groupFeeds: [(group: String, hint: EventCategory)] = [
        ("Electrical Engineering & Computer Sciences", .eecs),
        ("College of Engineering", .engineering),
        ("College of Chemistry", .chemistry),
    ]

    /// How far ahead dated events are kept.
    private static let horizonDays = 21

    static func fetchAll() async -> EventsFetchResult {
        async let main = fetchFeed(path: "max/200/", hint: nil)
        async let eecs = fetchFeed(group: groupFeeds[0])
        async let engineering = fetchFeed(group: groupFeeds[1])
        async let chemistry = fetchFeed(group: groupFeeds[2])
        let feeds = await [main, eecs, engineering, chemistry]

        let live = feeds.compactMap { $0 }.flatMap { $0 }
        let isLive = feeds.contains { $0 != nil }
        let scheduled = isLive ? dedupe(live) : seedEvents()
        return EventsFetchResult(events: scheduled + activities + recruiting,
                                 isLive: isLive, fetchedAt: Date())
    }

    private static func fetchFeed(group: (group: String, hint: EventCategory)) async -> [CampusEvent]? {
        let encoded = group.group.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? group.group
        return await fetchFeed(path: "group/\(encoded)/max/60/", hint: group.hint)
    }

    /// One feed's events, or nil if it couldn't be fetched or read.
    private static func fetchFeed(path: String, hint: EventCategory?) async -> [CampusEvent]? {
        guard let url = URL(string: base + path + fields) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                         forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode, (200...299).contains(status),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["data"] as? [[String: Any]] else { return nil }
        return items.compactMap { parse($0, hint: hint) }
    }

    // MARK: Parsing

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// Turns one LiveWhale record into an event, dropping what doesn't belong
    /// in a student events hub: cancellations, items hidden from the main
    /// calendar, and RecSports' building hours and court times (the Gym tab
    /// covers those).
    private static func parse(_ item: [String: Any], hint: EventCategory?) -> CampusEvent? {
        guard let id = item["id"].map({ "\($0)" }),
              let rawTitle = item["title"] as? String,
              let startISO = item["date_iso"] as? String,
              let start = isoFormatter.date(from: startISO) else { return nil }

        let title = cleanHTML(rawTitle)
        let group = (item["group_title"] as? String).map(cleanHTML)
        let types = (item["event_types"] as? [String]) ?? []

        if flag(item["is_canceled"]) { return nil }
        if types.contains("Exclude from Main Calendar") { return nil }
        if group == "Recreational Sports" || title.hasPrefix("Building Hours") { return nil }

        let end = (item["date2_iso"] as? String).flatMap { isoFormatter.date(from: $0) }
        let isAllDay = flag(item["is_all_day"])
        // Skip timed events that are already over.
        let finish = end ?? start.addingTimeInterval(3600)
        if !isAllDay && finish < Date() { return nil }
        guard let horizon = Calendar.current.date(byAdding: .day, value: horizonDays, to: Date()),
              start < horizon else { return nil }

        let location = (item["location"] as? String).map(cleanHTML).flatMap { $0.isEmpty ? nil : $0 }
        let coordinate: EventCoordinate? = {
            guard let lat = number(item["location_latitude"]),
                  let lon = number(item["location_longitude"]) else { return nil }
            return EventCoordinate(latitude: lat, longitude: lon)
        }()
        let lowered = location?.lowercased() ?? ""
        let isOnline = lowered.hasPrefix("online") || lowered.hasPrefix("virtual")
            || (flag(item["is_online"]) && location == nil)

        let category = categorize(title: title, group: group ?? "", types: types, hint: hint)
        let words = wordSet(title)

        return CampusEvent(
            id: "lw-\(id)",
            title: title,
            kind: .scheduled,
            category: category,
            host: group,
            start: start,
            end: end,
            isAllDay: isAllDay,
            location: location,
            coordinate: coordinate,
            cost: (item["cost"] as? String).map(cleanHTML),
            isPopular: flag(item["is_starred"]) || !words.isDisjoint(with: bigCompanies),
            isOnline: isOnline,
            thumbnailURL: (item["thumbnail"] as? String).flatMap(largerThumbnail),
            pageURL: (item["url"] as? String).flatMap(URL.init(string:))
        )
    }

    /// LiveWhale thumbnails come as 80×80 crops; the same URL serves any size.
    nonisolated private static func largerThumbnail(_ raw: String) -> URL? {
        guard !raw.isEmpty else { return nil }
        return URL(string: raw.replacingOccurrences(of: "/width/80/height/80/", with: "/width/240/height/240/"))
    }

    /// The same event can arrive from several feeds, and multi-day exhibits
    /// arrive once per day; keep one card each, earliest first.
    private static func dedupe(_ events: [CampusEvent]) -> [CampusEvent] {
        var seen = Set<String>()
        return events
            .sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
            .filter { event in
                let key = event.isAllDay ? "all-day|" + event.title.lowercased() : event.id
                return seen.insert(key).inserted
            }
    }

    // MARK: Categories

    private static let bigCompanies: Set<String> = [
        "meta", "google", "apple", "microsoft", "amazon", "nvidia", "openai",
        "anthropic", "tesla", "netflix", "salesforce", "intel", "adobe", "stripe",
    ]

    private static let careerWords: Set<String> = [
        "career", "careers", "recruiting", "recruitment", "internship", "internships",
        "hiring", "employer", "employers", "handshake", "resume", "networking",
    ]

    private static let talkWords: Set<String> = [
        "seminar", "colloquium", "lecture", "talk", "conference", "symposium",
        "panel", "dissertation", "keynote", "workshop", "forum",
    ]

    private static let outdoorWords: Set<String> = [
        "hike", "hiking", "garden", "outdoor", "outdoors", "kayak", "marina", "beach", "trail",
    ]

    /// Sorts an event into a pill, most specific first: recruiting, then the
    /// departments, then the kind of event.
    private static func categorize(title: String, group: String, types: [String],
                                   hint: EventCategory?) -> EventCategory {
        let words = wordSet(title)
        let lowerTitle = title.lowercased()
        let lowerGroup = group.lowercased()

        if !words.isDisjoint(with: careerWords) || !words.isDisjoint(with: bigCompanies)
            || lowerTitle.contains("info session") || lowerTitle.contains("career fair") {
            return .careers
        }
        if lowerGroup.contains("chemi") || hint == .chemistry { return .chemistry }
        let techGroups = ["electrical engineering", "computer science", "school of information",
                          "data science", "simons institute", "citris", "new media", "computing"]
        if techGroups.contains(where: lowerGroup.contains) || hint == .eecs
            || lowerTitle.contains("machine learning") || words.contains("ai") {
            return .eecs
        }
        if lowerGroup.contains("engineering") || lowerGroup.contains("jacobs")
            || lowerGroup.contains("fung") || hint == .engineering {
            return .engineering
        }
        if types.contains(where: { $0 == "Lectures" || $0 == "Conferences" })
            || !words.isDisjoint(with: talkWords) {
            return .talks
        }
        if !words.isDisjoint(with: outdoorWords) { return .outdoors }
        let artsTypes = ["Exhibits", "Performing Arts", "Film", "Arts", "Social", "Music", "Dance"]
        if types.contains(where: artsTypes.contains) || lowerGroup.contains("art")
            || lowerGroup.contains("museum") {
            return .arts
        }
        return .campus
    }

    /// A title's lowercased words, so "Meta" matches but "metabolism" doesn't.
    private static func wordSet(_ text: String) -> Set<String> {
        Set(text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
    }

    // MARK: Helpers

    /// LiveWhale sends flags as 1, "1", true or null.
    private static func flag(_ value: Any?) -> Bool {
        switch value {
        case let int as Int: int != 0
        case let bool as Bool: bool
        case let string as String: string == "1" || string.lowercased() == "true"
        default: false
        }
    }

    private static func number(_ value: Any?) -> Double? {
        switch value {
        case let double as Double: double
        case let int as Int: Double(int)
        case let string as String: Double(string)
        default: nil
        }
    }

    /// Strips tags (locations can carry `<br/>`) and decodes the HTML
    /// entities LiveWhale leaves in titles, like `&amp;`.
    nonisolated static func cleanHTML(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "<br\\s*/?>", with: ", ", options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = [
            "&amp;": "&", "&quot;": "\"", "&#039;": "'", "&#39;": "'", "&apos;": "'",
            "&lt;": "<", "&gt;": ">", "&nbsp;": " ", "&rsquo;": "’", "&lsquo;": "‘",
            "&ldquo;": "“", "&rdquo;": "”", "&ndash;": "–", "&mdash;": "—",
        ]
        for (entity, character) in entities {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        // Any remaining numeric entities, e.g. "&#8217;".
        while let range = text.range(of: "&#[0-9]+;", options: .regularExpression) {
            let digits = text[range].dropFirst(2).dropLast()
            let replacement = UInt32(digits).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
            text.replaceSubrange(range, with: replacement)
        }
        return text
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,").union(.whitespacesAndNewlines))
    }

    // MARK: - Seed data

    /// Regular series standing in for the live calendar when it can't be
    /// reached, each dated to its next usual meeting. Marked as seeds so the
    /// cards say it's the usual time rather than a confirmed one.
    static func seedEvents(from now: Date = Date()) -> [CampusEvent] {
        func next(weekday: Int, hour: Int, minute: Int = 0) -> Date {
            let components = DateComponents(hour: hour, minute: minute, weekday: weekday)
            return Calendar.current.nextDate(after: now, matching: components,
                                             matchingPolicy: .nextTime) ?? now
        }
        let colloquium = next(weekday: 4, hour: 16)
        let organic = next(weekday: 3, hour: 11)
        let citris = next(weekday: 4, hour: 12)
        return [
            CampusEvent(id: "seed-eecs-colloquium", title: "EECS Colloquium",
                        kind: .scheduled, category: .eecs,
                        host: "Electrical Engineering & Computer Sciences",
                        start: colloquium, end: colloquium.addingTimeInterval(3600),
                        hours: "Wednesdays · 4 – 5 PM",
                        location: "HP Auditorium, 306 Soda Hall",
                        coordinate: EventCoordinate(latitude: 37.8756, longitude: -122.2588),
                        cost: "Free", isPopular: true, isSeed: true,
                        logoDomain: "eecs.berkeley.edu",
                        pageURL: URL(string: "https://eecs.berkeley.edu/research/colloquium/")),
            CampusEvent(id: "seed-citris-exchange", title: "CITRIS Research Exchange",
                        kind: .scheduled, category: .engineering,
                        host: "CITRIS and the Banatao Institute",
                        start: citris, end: citris.addingTimeInterval(3600),
                        hours: "Wednesdays · Noon – 1 PM",
                        location: "Banatao Auditorium, Sutardja Dai Hall",
                        coordinate: EventCoordinate(latitude: 37.8749, longitude: -122.2585),
                        cost: "Free", isSeed: true,
                        logoDomain: "citris-uc.org",
                        pageURL: URL(string: "https://citris-uc.org/")),
            CampusEvent(id: "seed-organic-chem", title: "Organic Chemistry Seminar",
                        kind: .scheduled, category: .chemistry,
                        host: "College of Chemistry",
                        start: organic, end: organic.addingTimeInterval(3600),
                        hours: "Tuesdays · 11 AM",
                        location: "Pitzer Auditorium, 120 Latimer Hall",
                        coordinate: EventCoordinate(latitude: 37.8730, longitude: -122.2563),
                        cost: "Free", isSeed: true,
                        logoDomain: "chemistry.berkeley.edu",
                        pageURL: URL(string: "https://chemistry.berkeley.edu/news-events/events")),
        ]
    }

    /// Evergreen places to go, with photos from their Wikipedia articles.
    static let activities: [CampusEvent] = [
        CampusEvent(id: "act-botanical-garden", title: "UC Botanical Garden",
                    kind: .anytime, category: .outdoors, host: "UC Berkeley",
                    hours: "Daily · 9 AM – 5 PM",
                    location: "200 Centennial Dr",
                    coordinate: EventCoordinate(latitude: 37.8752, longitude: -122.2375),
                    cost: "Free w/ Cal ID", isPopular: true,
                    wikipediaTitle: "University_of_California_Botanical_Garden",
                    pageURL: URL(string: "https://botanicalgarden.berkeley.edu/")),
        CampusEvent(id: "act-campanile", title: "Campanile (Sather Tower)",
                    kind: .anytime, category: .arts, host: "UC Berkeley",
                    hours: "Observation deck most days · hours vary",
                    location: "Sather Tower",
                    coordinate: EventCoordinate(latitude: 37.8719, longitude: -122.2578),
                    cost: "Free w/ Cal ID", isPopular: true,
                    wikipediaTitle: "Sather_Tower",
                    pageURL: URL(string: "https://en.wikipedia.org/wiki/Sather_Tower")),
        CampusEvent(id: "act-tilden", title: "Tilden Regional Park",
                    kind: .anytime, category: .outdoors, host: "East Bay Regional Parks",
                    hours: "Daily · 5 AM – 10 PM",
                    location: "Tilden Regional Park",
                    coordinate: EventCoordinate(latitude: 37.8946, longitude: -122.2416),
                    cost: "Free", isPopular: true,
                    wikipediaTitle: "Tilden_Regional_Park",
                    pageURL: URL(string: "https://www.ebparks.org/parks/tilden")),
        CampusEvent(id: "act-marina", title: "Berkeley Marina",
                    kind: .anytime, category: .outdoors, host: "City of Berkeley",
                    hours: "Open daily",
                    location: "201 University Ave",
                    coordinate: EventCoordinate(latitude: 37.8677, longitude: -122.3125),
                    cost: "Free", isPopular: true,
                    wikipediaTitle: "Berkeley_Marina",
                    pageURL: URL(string: "https://berkeleyca.gov/community-recreation/parks-recreation/berkeley-marina")),
        CampusEvent(id: "act-bay-ferry", title: "SF Bay Ferry",
                    kind: .anytime, category: .outdoors, host: "San Francisco Bay Ferry",
                    hours: "Daily sailings from Oakland & Alameda",
                    location: "Oakland Ferry Terminal, Jack London Square",
                    coordinate: EventCoordinate(latitude: 37.7955, longitude: -122.2797),
                    cost: "$",
                    wikipediaTitle: "San_Francisco_Bay_Ferry",
                    pageURL: URL(string: "https://sanfranciscobayferry.com/")),
        CampusEvent(id: "act-indian-rock", title: "Indian Rock Park",
                    kind: .anytime, category: .outdoors, host: "City of Berkeley",
                    hours: "Open daily · sunset views",
                    location: "950 Indian Rock Ave",
                    coordinate: EventCoordinate(latitude: 37.8922, longitude: -122.2731),
                    cost: "Free",
                    wikipediaTitle: "Indian_Rock_Park",
                    pageURL: URL(string: "https://en.wikipedia.org/wiki/Indian_Rock_Park")),
        CampusEvent(id: "act-bampfa", title: "BAMPFA",
                    kind: .anytime, category: .arts, host: "Berkeley Art Museum & Pacific Film Archive",
                    hours: "Wed – Sun · hours vary",
                    location: "2155 Center St",
                    coordinate: EventCoordinate(latitude: 37.8710, longitude: -122.2668),
                    cost: "Free w/ Cal ID",
                    wikipediaTitle: "Berkeley_Art_Museum_and_Pacific_Film_Archive",
                    pageURL: URL(string: "https://bampfa.org/")),
        CampusEvent(id: "act-lawrence-hall", title: "Lawrence Hall of Science",
                    kind: .anytime, category: .arts, host: "UC Berkeley",
                    hours: "Hours vary · check site",
                    location: "1 Centennial Dr",
                    coordinate: EventCoordinate(latitude: 37.8794, longitude: -122.2467),
                    cost: "$",
                    wikipediaTitle: "Lawrence_Hall_of_Science",
                    pageURL: URL(string: "https://lawrencehallofscience.org/")),
    ]

    /// Where to find company recruiting: each company's student programs,
    /// plus campus career resources with a physical place to go.
    static let recruiting: [CampusEvent] = [
        CampusEvent(id: "rec-career-engagement", title: "Berkeley Career Engagement",
                    kind: .anytime, category: .careers, host: "UC Berkeley",
                    hours: "Career fairs, advising & employer info sessions",
                    location: "2440 Bancroft Way",
                    coordinate: EventCoordinate(latitude: 37.8686, longitude: -122.2600),
                    cost: "Free", isPopular: true,
                    logoDomain: "berkeley.edu",
                    pageURL: URL(string: "https://career.berkeley.edu/")),
        CampusEvent(id: "rec-handshake", title: "Handshake: Info Sessions & Career Fairs",
                    kind: .anytime, category: .careers, host: "Handshake",
                    hours: "Company events for Cal students, updated daily",
                    cost: "Free", isPopular: true, isOnline: true,
                    logoDomain: "joinhandshake.com",
                    pageURL: URL(string: "https://berkeley.joinhandshake.com/")),
        company("Meta", domain: "meta.com", url: "https://www.metacareers.com/students"),
        company("Google", domain: "google.com", url: "https://www.google.com/about/careers/applications/students/"),
        company("Apple", domain: "apple.com", url: "https://www.apple.com/careers/us/students.html"),
        company("Microsoft", domain: "microsoft.com", url: "https://careers.microsoft.com/students/"),
        company("Amazon", domain: "amazon.com", url: "https://www.amazon.jobs/en/teams/internships-for-students"),
        company("NVIDIA", domain: "nvidia.com", url: "https://www.nvidia.com/en-us/about-nvidia/careers/university-recruiting/"),
    ]

    private static func company(_ name: String, domain: String, url: String) -> CampusEvent {
        CampusEvent(id: "rec-\(name.lowercased())", title: "\(name) University Recruiting",
                    kind: .anytime, category: .careers, host: name,
                    hours: "Internships & new-grad roles",
                    cost: "Free", isPopular: true, isOnline: true,
                    logoDomain: domain, pageURL: URL(string: url))
    }
}

// MARK: - Thumbnails

/// Finds a picture for an event card: its own photo, else its place's
/// Wikipedia photo, else its website's logo. Remembers Wikipedia lookups.
actor EventThumbnailResolver {
    static let shared = EventThumbnailResolver()

    private var wikipedia: [String: URL?] = [:]

    /// The URL to show, and whether it's a logo (drawn inset, not cropped).
    func thumbnail(for event: CampusEvent) async -> (url: URL?, isLogo: Bool) {
        if let url = event.thumbnailURL { return (url, false) }
        if let title = event.wikipediaTitle, let url = await wikipediaPhoto(title) {
            return (url, false)
        }
        let domain = event.logoDomain ?? event.pageURL?.host()
        return (domain.flatMap { Self.logoURL(for: $0) }, true)
    }

    private func wikipediaPhoto(_ title: String) async -> URL? {
        if let cached = wikipedia[title] { return cached }
        var found: URL?
        if let url = URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(title)"),
           let (data, _) = try? await URLSession.shared.data(from: url),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let thumbnail = json["thumbnail"] as? [String: Any],
           let source = thumbnail["source"] as? String {
            found = URL(string: source)
        }
        wikipedia[title] = found
        return found
    }

    /// A site's icon at a usable size.
    static func logoURL(for domain: String) -> URL? {
        URL(string: "https://www.google.com/s2/favicons?domain=\(domain)&sz=128")
    }
}
