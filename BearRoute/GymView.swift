//
//  GymView.swift
//  Bear Route
//
//  RecWell publishes live occupancy for the RSF weight room and the Memorial
//  Stadium (CMS) fitness center through Density SAFE displays, both embedded
//  on their own page with public share tokens:
//
//      https://recwell.berkeley.edu/facilities/recreational-sports-facility-rsf/
//          rsf-weight-room-crowd-meter/
//
//  Density's SAFE display is a JavaScript app and its underlying API isn't
//  publicly documented, so rather than guess at an endpoint we load the exact
//  displays RecWell embeds. They always show whatever their own page shows.
//

import SwiftUI
import WebKit

enum RSF {
    /// The live RSF weight room meter, taken verbatim from RecWell's page.
    static let weightRoomMeter = URL(string: "https://safe.density.io/#/displays/dsp_956223069054042646?token=shr_o69HxjQ0BYrY2FPD9HxdirhJYcFDCeRolEd744Uj88e")!

    /// The live Memorial Stadium fitness center meter ("CMS Fitness Capacity"),
    /// embedded on the same RecWell page.
    static let cmsMeter = URL(string: "https://safe.density.io/#/displays/dsp_1160333760881754703?token=shr_CPp9qbE0jN351cCEQmtDr4R90r3SIjZASSY8GU5O3gR")!
    static let cmsHoursPage = URL(string: "https://recwell.berkeley.edu/facilities/memorial-stadium-fitness-center/stadium-fitness-center-hours/")!

    static let hoursPage = URL(string: "https://recwell.berkeley.edu/facilities/recreational-sports-facility-rsf/rsf-hours/")!
    static let cardioMeterPage = URL(string: "https://recwell.berkeley.edu/facilities/recreational-sports-facility-rsf/rsf-cardio-equipment-usage-meter/")!
    static let facilityPage = URL(string: "https://recwell.berkeley.edu/facilities/recreational-sports-facility-rsf/")!
    /// The RSF Weight Room's virtual line, which opens once its crowd meter
    /// reaches `queueThreshold` percent (per RecWell's Virtual Weight Room Line FAQs).
    static let weightRoomQueue = URL(string: "https://417804.waitwell.us/join/48")!
    static let queueThreshold = 95
    /// Photo for the CMS meter card, from Rec Wellness's own facility page.
    /// (The RSF card uses the bundled "RSFInterior" photo.)
    static let cmsPhoto = URL(string: "https://recwell.berkeley.edu/wp-content/uploads/2020/01/memorial-stadium-fitness-center_1140x380.jpg")
    /// Native Apple Maps directions to the RSF.
    static let maps = URL(string: "https://maps.apple.com/?daddr=2301+Bancroft+Way,+Berkeley,+CA+94720&ll=37.868578,-122.265017")!

    static let address = "2301 Bancroft Way"

    /// Native Apple Maps directions to the Memorial Stadium fitness center.
    static let cmsMaps = URL(string: "https://maps.apple.com/?daddr=2227+Piedmont+Ave,+Berkeley,+CA+94720&ll=37.871029,-122.250690")!
    static let cmsAddress = "2227 Piedmont Ave"
}

// MARK: - Occupancy scraper

/// Whether the meter page reached the network and yielded a reading.
enum MeterLoadState {
    case loading, loaded, failed
}

/// An offscreen web view that loads Density's crowd-meter widget and scrapes
/// the occupancy percentage out of its rendered page, reporting it back so the
/// app can draw a native circular gauge instead of embedding the whole widget.
///
/// Density's SAFE display is an undocumented JavaScript app, so this reads the
/// first "NN%" it finds in the page text. It's inherently best-effort: if their
/// markup changes and no percentage is found, `loadState` falls back to
/// `.failed` and the gauge shows a graceful note.
struct OccupancyScraper: UIViewRepresentable {
    let url: URL
    /// Bumping this from the parent triggers a reload + re-scrape.
    var reloadCount: Int
    @Binding var occupancy: Int?
    @Binding var loadState: MeterLoadState

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: OccupancyScraper
        var lastReloadCount = 0
        weak var webView: WKWebView?
        private var timer: Timer?
        /// Scrapes to run at these delays after a load, to catch the JS render.
        /// Front-loaded so the first reading can appear as soon as the widget
        /// paints, with later attempts as a fallback if it renders slowly.
        private let scrapeDelays: [TimeInterval] = [0.5, 1.2, 2.5, 4.0, 6.5]

        init(_ parent: OccupancyScraper) { self.parent = parent }

        deinit { timer?.invalidate() }

        private func report(_ state: MeterLoadState) {
            DispatchQueue.main.async { self.parent.loadState = state }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            scheduleScrapes()
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(.failed)
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report(.failed)
        }

        /// A burst of scrapes right after load (the widget renders async), then
        /// a slow repeating refresh to keep the reading live.
        func scheduleScrapes() {
            for delay in scrapeDelays {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.scrape()
                }
            }
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                self?.scrape()
            }
            // If none of the burst scrapes find a number, surface the failure.
            DispatchQueue.main.asyncAfter(deadline: .now() + scrapeDelays.last! + 2) { [weak self] in
                guard let self else { return }
                if self.parent.occupancy == nil { self.report(.failed) }
            }
        }

        func scrape() {
            let js = "(function(){var m=document.body.innerText.match(/(\\d{1,3})\\s*%/);return m?m[1]:null;})();"
            webView?.evaluateJavaScript(js) { [weak self] result, _ in
                guard let self, let text = result as? String, let value = Int(text),
                      (0...100).contains(value) else { return }
                DispatchQueue.main.async {
                    self.parent.occupancy = value
                    self.parent.loadState = .loaded
                }
            }
        }
    }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        webView.load(URLRequest(url: url))
        context.coordinator.lastReloadCount = reloadCount
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        guard context.coordinator.lastReloadCount != reloadCount else { return }
        context.coordinator.lastReloadCount = reloadCount
        DispatchQueue.main.async {
            self.occupancy = nil
            self.loadState = .loading
        }
        webView.load(URLRequest(url: url))
    }
}

// MARK: - Crowd bar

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

/// A native occupancy meter: a capsule bar with diagonal stripes that fills
/// from 0% up to the live reading, its color sliding green → yellow → orange
/// → red as it grows, with the percentage counting up in step beside the
/// facility's name. The fill replays every time the Gym tab is opened.
struct CrowdMeter: View {
    let percent: Int?
    let title: String
    let subtitle: String

    /// Drives the whole meter. Animating this one value is what makes the bar
    /// grow instead of snapping to its final length.
    @State private var sweep: Double = 0

    /// The in-flight fill, held so a replay can cancel the one before it and
    /// so a fill isn't left running after the tab is switched away.
    @State private var sweepTask: Task<Void, Never>?

    /// The Gym screen is never torn down — it just gets hidden behind another
    /// section — so this, rather than `onAppear`, is what tells the meter it's
    /// being opened again.
    @Environment(\.isSectionVisible) private var isSectionVisible

    var body: some View {
        CrowdMeterGauge(sweep: sweep, isLoading: percent == nil,
                        title: title, subtitle: subtitle)
            .onAppear { startSweep() }
            .onChange(of: isSectionVisible) { _, _ in startSweep() }
            .onChange(of: percent) { _, _ in startSweep() }
            .onDisappear { sweepTask?.cancel() }
    }

    /// Rewinds the bar to 0 and sends it back up to the current reading.
    /// While the tab is hidden it just parks at 0, so a reading that lands
    /// offscreen still gets its full fill the next time the tab is opened.
    private func startSweep() {
        sweepTask?.cancel()
        sweep = 0
        guard let percent, isSectionVisible else { return }

        sweepTask = Task { @MainActor in
            // Let the rewind render before animating. Set back to back, the
            // two updates coalesce and the bar eases from wherever it was
            // left instead of growing the whole way up from 0.
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 1.2)) {
                sweep = Double(percent)
            }
        }
    }
}

/// The animating half of ``CrowdMeter``. Conforming the view itself to
/// `Animatable` means SwiftUI re-runs `body` on every frame of the fill, so
/// the bar, its color, and the readout all track the same in-flight value.
@Animatable
private struct CrowdMeterGauge: View {
    var sweep: Double
    @AnimatableIgnored var isLoading: Bool
    @AnimatableIgnored var title: String
    @AnimatableIgnored var subtitle: String

    private var fraction: Double { min(max(sweep, 0), 100) / 100 }

    var body: some View {
        let color = Self.color(at: sweep)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text("\(Int(sweep.rounded()))%")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(color)
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.10))
                    Capsule()
                        .fill(color)
                        .overlay { DiagonalStripes().clipShape(Capsule()) }
                        .frame(width: max(geo.size.width * fraction, fraction > 0 ? 16 : 0))
                }
            }
            .frame(height: 16)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(isLoading ? "Loading" : "\(Int(sweep.rounded())) percent full")
    }

    /// The color the bar passes through on its way up: calm green while the
    /// room is quiet, then yellow, orange, and red once it's packed. Stops are
    /// bunched low so even a middling reading like 50% crosses two of them —
    /// the color visibly travels with the bar rather than settling on one hue.
    private static let stops: [(mark: Double, color: Color)] = [
        (0,   Color(red: 0.13, green: 0.78, blue: 0.44)),
        (30,  Color(red: 0.85, green: 0.86, blue: 0.20)),
        (55,  Color(red: 0.98, green: 0.62, blue: 0.15)),
        (80,  Color(red: 0.94, green: 0.32, blue: 0.20)),
        (100, Color(red: 0.86, green: 0.15, blue: 0.28))
    ]

    /// The point on that scale for a given reading, interpolated between the
    /// surrounding stops so the hue slides continuously instead of snapping.
    static func color(at percent: Double) -> Color {
        let value = min(max(percent, 0), 100)
        guard let upper = stops.firstIndex(where: { $0.mark >= value }), upper > 0 else {
            return stops[0].color
        }
        let low = stops[upper - 1], high = stops[upper]
        return low.color.mix(with: high.color,
                             by: (value - low.mark) / (high.mark - low.mark))
    }
}

/// Light diagonal stripes laid over the bar's fill, drifting slowly sideways
/// like a barber pole. They hold still with Reduce Motion on.
private struct DiagonalStripes: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    /// Distance between one stripe and the next.
    private static let spacing: CGFloat = 10

    var body: some View {
        StripesShape(spacing: Self.spacing)
            .fill(Color.white.opacity(0.22))
            .offset(x: drift ? Self.spacing : 0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 0.8).repeatForever(autoreverses: false)) {
                    drift = true
                }
            }
            .allowsHitTesting(false)
    }
}

/// Parallelogram stripes leaning 45°, starting one stripe before the leading
/// edge so the drift never shows a gap.
private struct StripesShape: Shape {
    let spacing: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let width = spacing / 2
        var x = rect.minX - spacing - rect.height
        while x < rect.maxX + spacing {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            path.addLine(to: CGPoint(x: x + rect.height + width, y: rect.minY))
            path.addLine(to: CGPoint(x: x + width, y: rect.maxY))
            path.closeSubpath()
            x += spacing
        }
        return path
    }
}

// MARK: - Screen

struct GymView: View {
    @State private var reloadCount = 0
    /// Bumped by the app's refresh control.
    @Environment(\.refreshToken) private var refreshToken

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Text("Gym")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .accessibilityAddTraits(.isHeader)

                    CrowdMeterCard(badge: "RSF",
                                   title: "RSF Weight Room",
                                   subtitle: "Recreational Sports Facility",
                                   url: RSF.weightRoomMeter,
                                   photoAsset: "RSFInterior",
                                   queueURL: RSF.weightRoomQueue,
                                   reloadCount: $reloadCount)
                    CrowdMeterCard(badge: "CMS",
                                   title: "Memorial Stadium Fitness Center",
                                   subtitle: "California Memorial Stadium",
                                   url: RSF.cmsMeter,
                                   photoURL: RSF.cmsPhoto,
                                   reloadCount: $reloadCount)
                    infoCard
                }
                .padding(.vertical, 16)
                .padding(.horizontal, 4)
            }
            .navigationTitle("RSF")
            .navigationBarTitleDisplayMode(.inline)
            // The app's top bar names the section and carries refresh.
            .toolbar(.hidden, for: .navigationBar)
            .refreshable {
                reloadCount += 1
            }
            .onChange(of: refreshToken) { _, _ in
                reloadCount += 1
            }
        }
    }

    // MARK: Links

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(icon: "figure.run", title: "Cardio Equipment Meter", url: RSF.cardioMeterPage)
            divider
            row(icon: "clock.fill", title: "RSF Hours", url: RSF.hoursPage)
            divider
            row(icon: "clock.fill", title: "Memorial Stadium Hours", url: RSF.cmsHoursPage)
            divider
            row(icon: "map.fill", title: "Directions to the RSF",
                detail: "\(RSF.address) · Apple Maps", url: RSF.maps)
            divider
            row(icon: "map.fill", title: "Directions to Memorial Stadium",
                detail: "\(RSF.cmsAddress) · Apple Maps", url: RSF.cmsMaps)
            divider
            row(icon: "building.2.fill", title: "About the RSF", url: RSF.facilityPage)
        }
        .padding(.vertical, 4)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// Inset to line up with the row titles, past the icon tile.
    private var divider: some View {
        Divider().padding(.leading, 58)
    }

    /// A link row: a gold icon on a soft tile, the title (with an optional
    /// one-line detail beneath), and a chevron. Plain-styled so the link
    /// tint doesn't turn every label blue.
    private func row(icon: String, title: String, detail: String? = nil, url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.californiaGold)
                    .frame(width: 32, height: 32)
                    .background(Theme.californiaGold.opacity(0.15),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    if let detail {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Crowd meter card

/// One facility's live crowd meter as a single card: the gym's photo with a
/// crowd-level badge over it, then the name, the live percentage and a
/// striped ``CrowdMeter`` bar. When the facility has a virtual line and the
/// meter reaches its threshold, a "Join the line" link appears below. Each
/// card owns its own scraper and reading, so the RSF and CMS meters load and
/// fail independently.
struct CrowdMeterCard: View {
    /// Short tag for the facility, e.g. "RSF" or "CMS".
    let badge: String
    let title: String
    let subtitle: String
    let url: URL
    var photoURL: URL? = nil
    /// A bundled photo, used instead of `photoURL` when given.
    var photoAsset: String? = nil
    /// The facility's virtual line, offered once the meter reaches
    /// `RSF.queueThreshold`.
    var queueURL: URL? = nil
    /// Shared with the screen, so pull-to-refresh reloads every meter.
    @Binding var reloadCount: Int

    @State private var meterState: MeterLoadState = .loading
    @State private var occupancy: Int?

    private var isUnavailable: Bool { meterState == .failed && occupancy == nil }

    /// The virtual line link, when there is one and the room is full enough
    /// for it to be open.
    private var openQueue: URL? {
        guard let queueURL, let occupancy, occupancy >= RSF.queueThreshold else { return nil }
        return queueURL
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DiningImage(url: photoURL, assetName: photoAsset, height: 170, cornerRadius: 18)
                .overlay(alignment: .topLeading) {
                    if let occupancy {
                        levelBadge(CrowdLevel(percent: occupancy))
                            .padding(10)
                            .transition(.opacity)
                    }
                }

            if isUnavailable {
                unavailableRow
            } else {
                CrowdMeter(percent: occupancy, title: title, subtitle: subtitle)
            }

            if let openQueue {
                queueLink(openQueue)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .animation(.easeInOut(duration: 0.3), value: occupancy)
        .background {
            // Offscreen data source: loads Density's widget and scrapes the
            // percentage. Kept in the hierarchy (opacity 0) so its JS runs.
            OccupancyScraper(url: url, reloadCount: reloadCount,
                             occupancy: $occupancy, loadState: $meterState)
                .frame(width: 240, height: 240)
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// "Busy", "Packed", … in a frosted pill over the photo.
    private func levelBadge(_ level: CrowdLevel) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(CrowdMeterGauge.color(at: Double(occupancy ?? 0)))
                .frame(width: 8, height: 8)
            Text(level.label)
        }
        .font(.caption.weight(.bold))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black.opacity(0.55), in: Capsule())
    }

    /// A prominent link into the facility's virtual line.
    private func queueLink(_ url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 10) {
                Image(systemName: "person.3.sequence.fill")
                VStack(alignment: .leading, spacing: 1) {
                    Text("Join the Weight Room Line")
                        .font(.subheadline.weight(.semibold))
                    Text("Virtual line is open at \(RSF.queueThreshold)%+ capacity")
                        .font(.caption)
                        .opacity(0.85)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.bold))
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Theme.californiaGold, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    /// Stands in for the meter when its page couldn't be reached.
    private var unavailableRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("Couldn't load the \(badge) crowd meter")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button("Retry") {
                reloadCount += 1
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.control)
        }
    }
}

#Preview {
    GymView()
}
