//
//  FoodImageService.swift
//  Bear Route
//
//  Finds a photo of a dish by name, so menu rows can show what it looks like.
//  Cal Dining publishes no food photos, so this searches Openverse — a free,
//  keyless index of openly licensed photos, many of them people's own shots
//  of a specific plate ("Kale & Sweet Potato Hash") — and only accepts a
//  photo whose title actually names the dish. Only public-domain and CC0
//  photos are used, so no photographer credit is owed. On a device, Apple's
//  on-device image classifier then checks the photo is just the food — no
//  people, no pans of oil, no kitchens. Wikipedia's article image is a strict
//  fallback. When nothing qualifies, the row keeps its placeholder: no photo
//  beats a photo of the wrong thing.
//
//  Results (including "nothing found") are cached on disk, so each dish name
//  is only ever looked up once, and lookups are throttled to a few at a time.
//

import Foundation
import UIKit
import Vision

actor FoodImageService {
    static let shared = FoodImageService()

    /// Found photo URLs by cleaned dish name; an empty string records that
    /// nothing suitable was found, so it isn't searched for again.
    private var cache: [String: String]
    private var inFlight: [String: Task<Lookup, Never>] = [:]

    /// At most this many dishes looked up at once, so opening a long menu
    /// doesn't fire a burst of requests (Openverse allows 100 a minute).
    private let maxConcurrent = 2
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private static let defaultsKey = "foodImageCache.v9"

    private enum Lookup {
        case found(URL)
        case none
        /// The search itself failed (offline, rate-limited); try again later.
        case failed
    }

    init() {
        cache = UserDefaults.standard.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:]
    }

    /// A photo of the dish, or nil if none could be found.
    func imageURL(for dishName: String) async -> URL? {
        let words = Self.searchWords(dishName)
        let key = words.joined(separator: " ")
        guard !key.isEmpty else { return nil }
        if let cached = cache[key] { return URL(string: cached) }

        // Someone already asked for this dish; share their answer.
        if let running = inFlight[key] {
            if case .found(let url) = await running.value { return url }
            return nil
        }

        let task = Task { await self.search(words) }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil

        // Only remember real answers; a failed lookup is retried the next
        // time the dish shows up.
        switch result {
        case .found(let url):
            remember(key, url.absoluteString)
            return url
        case .none:
            remember(key, "")
            return nil
        case .failed:
            return nil
        }
    }

    private func remember(_ key: String, _ value: String) {
        cache[key] = value
        UserDefaults.standard.set(cache, forKey: Self.defaultsKey)
    }

    // MARK: Search

    /// Tries the dish's full name, then a few shorter phrases from it
    /// ("seared tofu soyrizo" → "tofu soyrizo"), taking the first phrase
    /// with a photo that qualifies and actually loads; then Wikipedia.
    private func search(_ words: [String]) async -> Lookup {
        await acquire()
        defer { release() }

        var anyFailed = false
        for phrase in Self.phrases(from: words) {
            switch await Self.openverseCandidates(for: phrase) {
            case .failed:
                anyFailed = true
            case .ranked(let urls):
                for url in urls.prefix(4) where await Self.isPhotoOfFood(url) {
                    return .found(url)
                }
            }
        }

        if let url = await Self.wikipediaImage(for: words), await Self.isPhotoOfFood(url) {
            return .found(url)
        }
        return anyFailed ? .failed : .none
    }

    /// The full phrase, then — only if it ends in a generic word like "soup"
    /// or "medley" — the phrase without it ("tarka dal stew" → "tarka dal").
    /// Leading words are never dropped, since they usually say how the dish
    /// is made ("mashed yukon potato" must not become raw potatoes), and a
    /// multi-word dish is never searched by a single bare word ("squash
    /// medley" must not become a squash plant).
    static func phrases(from words: [String]) -> [[String]] {
        var result = [words]
        if words.count > 2, let last = words.last, genericTrailingWords.contains(last) {
            result.append(Array(words.dropLast()))
        }
        return result
    }

    // MARK: Openverse

    private enum Candidates {
        case ranked([URL])
        case failed
    }

    /// Photos for the phrase, best first. A photo qualifies only if its title
    /// contains every one of the phrase's words,
    /// isn't a rambling caption, isn't about making, buying, or growing the
    /// food, and isn't tagged as showing people. Photos Openverse's image
    /// recognition tagged as food rank higher.
    private static func openverseCandidates(for words: [String]) async -> Candidates {
        var components = URLComponents(string: "https://api.openverse.org/v1/images/")
        components?.queryItems = [
            .init(name: "q", value: words.joined(separator: " ")),
            .init(name: "page_size", value: "20"),
            .init(name: "mature", value: "false"),
            // Public domain and CC0 only: free to show without credit.
            .init(name: "license", value: "cc0,pdm"),
        ]
        guard let url = components?.url,
              let data = await fetch(url),
              let response = try? JSONDecoder().decode(OpenverseResponse.self, from: data) else {
            return .failed
        }

        let keys = words.map(stem)
        guard let head = keys.last else { return .ranked([]) }

        let scored: [(score: Double, url: URL)] = response.results.compactMap { result in
            let titleWords = titleWords(result.title ?? "")
            let title = titleWords.joined(separator: " ")
            guard title.contains(head) else { return nil }

            // Every word of the phrase must be in the title.
            let coverage = Double(keys.filter { title.contains($0) }.count) / Double(keys.count)
            guard coverage == 1 else { return nil }

            let extraWords = titleWords.filter { !keys.contains($0) && Int($0) == nil }.count
            guard extraWords <= 6 else { return nil }
            guard !titleWords.contains(where: contextWords.contains) else { return nil }

            let tags = Dictionary((result.tags ?? []).map { ($0.name.lowercased(), $0.accuracy ?? 0) },
                                  uniquingKeysWith: max)
            guard !peopleTags.contains(where: { (tags[$0] ?? 0) > 0.6 }) else { return nil }

            if let width = result.width, let height = result.height, width > 0, height > 0 {
                let aspect = Double(max(width, height)) / Double(min(width, height))
                guard aspect <= 2.2 else { return nil }
            }

            guard let photo = URL(string: result.thumbnail ?? result.url) else { return nil }
            let taggedFood = foodTags.contains { (tags[$0] ?? 0) > 0.8 }
            // Numbered shots ("… from Nepal - 3") come from photo series,
            // which tend to show the cooking rather than the plate.
            let isSeriesShot = titleWords.last.map { Int($0) != nil } ?? false
            let score = coverage * 10 - Double(extraWords) * 0.6
                + (taggedFood ? 3 : 0) - (isSeriesShot ? 2 : 0)
            return (score, photo)
        }
        return .ranked(scored.sorted { $0.score > $1.score }.map(\.url))
    }

    private struct OpenverseResponse: Decodable {
        struct Result: Decodable {
            let title: String?
            let url: String
            let thumbnail: String?
            let width: Int?
            let height: Int?
            let tags: [Tag]?
        }
        struct Tag: Decodable {
            let name: String
            let accuracy: Double?
        }
        let results: [Result]
    }

    // MARK: Wikipedia fallback

    /// The lead image of a Wikipedia article whose title contains the dish's
    /// main word ("Scrambled eggs", "Bulgogi"), preferring the article whose
    /// title shares the most words with the dish and ends with its main word.
    private static func wikipediaImage(for words: [String]) async -> URL? {
        var components = URLComponents(string: "https://en.wikipedia.org/w/api.php")
        components?.queryItems = [
            .init(name: "action", value: "query"),
            .init(name: "format", value: "json"),
            .init(name: "generator", value: "search"),
            .init(name: "gsrsearch", value: words.joined(separator: " ")),
            .init(name: "gsrnamespace", value: "0"),
            .init(name: "gsrlimit", value: "3"),
            .init(name: "prop", value: "pageimages"),
            .init(name: "piprop", value: "thumbnail|name"),
            .init(name: "pithumbsize", value: "200"),
            .init(name: "redirects", value: "1"),
        ]
        guard let url = components?.url,
              let data = await fetch(url),
              let response = try? JSONDecoder().decode(WikipediaResponse.self, from: data),
              let pages = response.query?.pages.values else { return nil }

        let keys = Set(words.map(stem))
        guard let head = words.last.map(stem) else { return nil }
        func score(_ page: WikipediaResponse.Page) -> Int {
            let title = page.title.lowercased()
            let matches = keys.filter { title.contains($0) }.count
            return matches + (title.hasSuffix(head) ? 3 : 0)
        }
        let best = pages
            .filter { page in
                let title = page.title.lowercased()
                return page.thumbnail != nil && title.contains(head) && !title.hasPrefix("list of")
            }
            .sorted { score($0) != score($1) ? score($0) > score($1) : $0.index < $1.index }
            .first
        guard let best, let fileName = best.pageimage,
              await isFreeToUse(commonsFile: fileName) else { return nil }
        return URL(string: best.thumbnail?.source ?? "")
    }

    /// Whether a Wikipedia lead image lives on Wikimedia Commons under a
    /// public-domain or CC0 license — free to show without credit. Images
    /// not on Commons (fair-use logos and the like) are rejected.
    private static func isFreeToUse(commonsFile name: String) async -> Bool {
        var components = URLComponents(string: "https://commons.wikimedia.org/w/api.php")
        components?.queryItems = [
            .init(name: "action", value: "query"),
            .init(name: "format", value: "json"),
            .init(name: "titles", value: "File:\(name)"),
            .init(name: "prop", value: "imageinfo"),
            .init(name: "iiprop", value: "extmetadata"),
        ]
        guard let url = components?.url,
              let data = await fetch(url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pages = (json["query"] as? [String: Any])?["pages"] as? [String: Any],
              let page = pages.values.first as? [String: Any],
              let info = (page["imageinfo"] as? [[String: Any]])?.first,
              let metadata = info["extmetadata"] as? [String: Any],
              let license = (metadata["LicenseShortName"] as? [String: Any])?["value"] as? String
        else { return false }
        let lowered = license.lowercased()
        return lowered.contains("public domain") || lowered.contains("cc0") || lowered.hasPrefix("pd")
    }

    private struct WikipediaResponse: Decodable {
        struct Query: Decodable { let pages: [String: Page] }
        struct Page: Decodable {
            let title: String
            let index: Int
            let thumbnail: Thumbnail?
            /// The lead image's file name, for checking its license.
            let pageimage: String?
        }
        struct Thumbnail: Decodable { let source: String }
        let query: Query?
    }

    // MARK: Networking

    private static func fetch(_ url: URL) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 12)
        // Both APIs ask clients to identify themselves.
        request.setValue("BearRoute/1.0 (iOS dining app)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// Whether the photo downloads, decodes, and — on a device — looks like
    /// just the food: Apple's on-device classifier must be fairly sure it's
    /// food, see no people, and not rate cookware or a kitchen above the
    /// food itself. (The classifier gives meaningless results in the
    /// Simulator, so there the photo only has to load.)
    private static func isPhotoOfFood(_ url: URL) async -> Bool {
        guard let data = await fetch(url), let image = UIImage(data: data)?.cgImage else { return false }
        #if targetEnvironment(simulator)
        return true
        #else
        let request = VNClassifyImageRequest()
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            // If classification can't run, fall back to the title checks.
            return true
        }
        let confidence = Dictionary((request.results ?? []).map { ($0.identifier, $0.confidence) },
                                    uniquingKeysWith: max)
        let food = confidence["food", default: 0]
        let people = ["people", "adult", "child"].map { confidence[$0, default: 0] }.max() ?? 0
        let cooking = ["cookware", "pan", "pot_cooking", "kitchen", "kitchen_room", "document"]
            .map { confidence[$0, default: 0] }.max() ?? 0
        return food >= 0.3 && people < 0.3 && cooking < food
        #endif
    }

    // MARK: Words

    /// Words that label a dish rather than describe it — diets, branding,
    /// portions — and only muddy a search.
    private static let fillerWords: Set<String> = [
        "halal", "vegan", "vegetarian", "kosher", "gf", "gluten", "free",
        "organic", "local", "housemade", "homemade", "house", "fresh", "mini",
        "assorted", "classic", "signature", "style", "cal", "daily", "chef",
        "chefs", "the", "of", "and", "a", "non", "fat", "low", "plain", "base",
    ]

    /// Trailing words that name a kind of dish rather than the dish itself,
    /// dropped first when shortening a search.
    private static let genericTrailingWords: Set<String> = [
        "stew", "soup", "sandwich", "patty", "patties", "bowl", "plate",
        "entree", "special", "platter", "side", "blend", "medley",
    ]

    /// Title words that mean a photo is about making, buying, or growing the
    /// food rather than the dish on a plate.
    private static let contextWords: Set<String> = [
        "making", "cooking", "class", "market", "vendor", "stall", "shop",
        "store", "street", "menu", "sign", "recipe", "ingredient", "kitchen",
        "chef", "festival", "truck", "packaging", "package", "box", "label",
        "logo", "raw", "uncooked", "field", "farm", "garden", "plant",
        "tree", "grocery",
        // Parties and people, where the food is beside the point.
        "birthday", "party", "wedding", "graduation", "celebration",
        "celebrating", "me", "my", "friend", "family",
        // Places and wildflowers that share a dish's name ("Pancake Rocks",
        // "Scrambled eggs (Corydalis aurea)").
        "rock", "flower", "wildflower", "bloom", "blossom", "mountain",
        "beach", "lake", "river", "island", "park", "trail",
    ]

    private static let peopleTags: Set<String> = [
        "people", "person", "man", "woman", "adult", "child", "boy", "girl",
        "portrait", "hand", "hands", "face", "group",
    ]

    private static let foodTags: Set<String> = [
        "food", "dish", "meal", "plate", "dinner", "lunch", "breakfast",
        "cuisine", "delicious", "bowl", "snack",
    ]

    /// Lowercases the name, drops parentheticals, anything after "with",
    /// possessive names ("Nancy Silverton's"), and filler words:
    /// "Halal Beef Stroganoff (H)" → ["beef", "stroganoff"].
    static func searchWords(_ name: String) -> [String] {
        var text = name.lowercased()
        text = text.replacingOccurrences(of: "\\([^)]*\\)", with: " ", options: .regularExpression)
        for separator in [" with ", " w/ ", " w/", " served "] {
            if let range = text.range(of: separator) {
                text = String(text[..<range.lowerBound])
            }
        }
        text = text.replacingOccurrences(of: "[^a-z' ]", with: " ", options: .regularExpression)
        return text.split(separator: " ")
            .map(String.init)
            .filter { !fillerWords.contains($0) && !$0.contains("'s") }
    }

    private static func titleWords(_ title: String) -> [String] {
        title.lowercased()
            .replacingOccurrences(of: "[^a-z0-9 ]", with: " ", options: .regularExpression)
            .split(separator: " ")
            .map { stem(String($0)) }
    }

    /// A crude singular: "pancakes" → "pancake", "peppers" → "pepper".
    private static func stem(_ word: String) -> String {
        word.count > 4 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : word
    }

    // MARK: Throttle

    private func acquire() async {
        if active < maxConcurrent {
            active += 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            active -= 1
        } else {
            waiters.removeFirst().resume()
        }
    }
}
