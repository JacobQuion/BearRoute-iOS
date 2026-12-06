//
//  GameView.swift
//  Bear Route
//
//  A little easter egg: "Timber!" Oski takes the Axe to the Stanford Tree.
//  Tap the left or right side to hop to that side of the trunk and chop the
//  bottom log out. Boughs stick out of the redwood; walk into one, or let one
//  drop onto you, and Oski is flattened. An energy bar drains all the while
//  and each chop tops it back up, so keep swinging. Chop out every log and the
//  Tree comes crashing down — then a taller, faster one takes its place.
//
//  Drawn in the splash screen's pixel-art style: the same dusk sky, pixel
//  font, segmented bar, and CRT scanlines. Everything is drawn and every
//  sound synthesized in code.
//

import SwiftUI
import UIKit
import AVFoundation
import LinkPresentation

struct GameView: View {
    enum Side {
        case left, right
        var flipped: Side { self == .left ? .right : .left }
    }

    enum Phase: Equatable {
        /// Waiting for the first chop of a tree.
        case ready
        case playing
        /// A bough hit Oski.
        case squashed
        /// The energy bar ran dry.
        case outOfTime
        /// Every log is out and the Tree has fallen.
        case felled
    }

    /// One log of the trunk, with the bough (if any) sticking out of it.
    struct Segment: Identifiable {
        let id = UUID()
        let branch: Side?
        /// Varies the harmless leafy tufts from log to log.
        let seed = Int.random(in: 0..<1_000)
    }

    /// A chopped log tumbling away from the trunk.
    struct FlyingLog: Identifiable {
        let id = UUID()
        let segment: Segment
        let toward: Side
        let start: Date
    }

    /// How many logs of trunk fit on screen above the stump.
    static let visibleSegments = 7

    /// The trunk, bottom log first.
    @State private var segments: [Segment] = []
    @State private var player: Side = .left
    @State private var phase: Phase = .ready
    @State private var level = 1
    /// Chops across the whole run, carried from tree to tree.
    @State private var chops = 0
    /// 1 is full; the run ends at 0.
    @State private var energy = 1.0
    /// When the axe last swung, to draw it mid-chop for a beat.
    @State private var swingDate = Date.distantPast
    @State private var flying: [FlyingLog] = []
    /// When the last log came out, to time the Tree's fall.
    @State private var fellDate = Date.distantPast
    /// When the energy ran out, to time the Tree falling onto Oski.
    @State private var endDate = Date.distantPast
    /// True while that fall (and its dust) is still playing out.
    @State private var isTreeFalling = false

    @AppStorage("treeGameBestChops") private var bestChops = 0
    @AppStorage("treeGameBestTrees") private var bestTrees = 0

    /// The shareable score card for the run that just ended, and whether
    /// that run set a new best.
    @State private var shareCard: UIImage?
    @State private var isNewBest = false
    /// Briefly true after the card is copied, to confirm it.
    @State private var didCopyCard = false
    /// Presents the share sheet.
    @State private var isSharing = false

    /// Bear Route on the App Store — one tap from a shared score.
    private static let appStoreLink = URL(string: "https://apps.apple.com/us/app/bear-route/id6798888577")!

    /// The game pauses while another tab is showing.
    @Environment(\.isSectionVisible) private var isSectionVisible

    /// Logs in each tree: every new tree is taller than the last.
    private func treeHeight(for level: Int) -> Int { 25 + (level - 1) * 15 }
    /// Energy lost per second, rising with each tree.
    private var drainPerSecond: Double { 0.16 + Double(level - 1) * 0.05 }
    private let refillPerChop = 0.075

    /// Trees fully chopped down this run.
    private var treesFelled: Int { phase == .felled ? level : level - 1 }

    var body: some View {
        NavigationStack {
            withFeedback(content)
                .toolbar(.hidden, for: .navigationBar)
                // Drains energy while a round is on and this tab is showing.
                .task(id: isClockRunning) { await runClock() }
                .onAppear {
                    if segments.isEmpty { buildTree() }
                }
                // Release the audio engine while the game is put away.
                .onChange(of: isSectionVisible) { _, visible in
                    if !visible { TimberSounds.shared.stop() }
                }
        }
    }

    private var isClockRunning: Bool { phase == .playing && isSectionVisible }

    private var content: some View {
        ZStack {
            TimberBackdrop()
                .equatable()
                .ignoresSafeArea(edges: .top)

            board
                .ignoresSafeArea(edges: .top)

            CRTOverlay()
                .ignoresSafeArea(edges: .top)

            VStack(spacing: 10) {
                hud
                EnergyBar(energy: energy)
                Spacer(minLength: 0)
                boardMessage
                Spacer(minLength: 0)
                controls
            }
            // On iPad, keep the scoreboard, banners, and buttons in a
            // comfortable column over the scene.
            .frame(maxWidth: 640)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .background(PixelPalette.titleShadow)
    }

    /// A tap on every chop, a buzz when Oski goes down, a cheer when the
    /// Tree falls.
    private func withFeedback(_ view: some View) -> some View {
        view
            .sensoryFeedback(.impact(weight: .light), trigger: chops)
            .sensoryFeedback(.error, trigger: phase) { (_: Phase, new: Phase) -> Bool in
                new == .squashed || new == .outOfTime
            }
            .sensoryFeedback(.success, trigger: phase) { (_: Phase, new: Phase) -> Bool in
                new == .felled
            }
    }

    // MARK: HUD

    private var hud: some View {
        HStack(alignment: .top) {
            stat("TREE", level)
            Spacer()
            stat("LOGS", segments.count)
            Spacer()
            stat("CHOPS", chops)
            Spacer()
            stat("BEST", bestChops)
        }
        .padding(.horizontal, 4)
    }

    private func stat(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            PixelText(text: title, color: .white.opacity(0.75), style: .footer)
            PixelText(text: "\(value)", color: PixelPalette.lightYellow, style: .hud)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title.capitalized) \(value)")
    }

    // MARK: Board

    /// The moving parts — trunk, crown, flying logs, Oski — redrawn every
    /// frame while something's happening. Tapping a half chops from it.
    private var board: some View {
        GeometryReader { geo in
            let isStill = phase != .playing && phase != .felled && !isTreeFalling && flying.isEmpty
            TimelineView(.animation(paused: !isSectionVisible || isStill)) { context in
                Canvas { ctx, size in
                    TimberScene(size: size).draw(
                        in: ctx, now: context.date, segments: segments, player: player,
                        phase: phase, swingDate: swingDate, fellDate: fellDate,
                        endDate: endDate, flying: flying)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                chop(location.x < geo.size.width / 2 ? .left : .right)
            }

        }
        .accessibilityElement()
        .accessibilityLabel("The tree, \(segments.count) logs left")
        .accessibilityHint("Use the chop buttons below")
    }

    @ViewBuilder
    private var boardMessage: some View {
        switch phase {
        case .ready:
            banner(title: level == 1 ? "TIMBER!" : "TREE \(level)",
                   lines: ["TAP LEFT OR RIGHT TO CHOP", "DODGE THE BRANCHES!"],
                   button: nil)
                .allowsHitTesting(false)
                .transition(Self.bannerTransition(delay: 0))
        case .playing:
            EmptyView()
        case .squashed:
            banner(title: "SQUASHED!",
                   lines: ["A BRANCH GOT OSKI", runSummary],
                   button: ("TRY AGAIN", restart), sharing: true)
                .transition(Self.bannerTransition(delay: 0))
        case .outOfTime:
            banner(title: "TOO SLOW!",
                   lines: ["THE TREE FELL ON OSKI!", runSummary],
                   button: ("TRY AGAIN", restart), sharing: true)
                // Hold off until the Tree has landed.
                .transition(Self.bannerTransition(delay: 0.9))
        case .felled:
            banner(title: "TIMBER!",
                   lines: ["YOU CHOPPED THE TREE!"],
                   button: ("NEXT TREE", nextTree), sharing: true)
                .transition(Self.bannerTransition(delay: 0))
        }
    }

    /// "7 CHOPS - 1 TREE", with the plurals right.
    private var runSummary: String {
        let chopWord = chops == 1 ? "CHOP" : "CHOPS"
        let treeWord = treesFelled == 1 ? "TREE" : "TREES"
        return "\(chops) \(chopWord) - \(treesFelled) \(treeWord)"
    }

    /// Banners pop in, but vanish the instant they're done with, so an old
    /// banner never lingers on screen next to the next one.
    private static func bannerTransition(delay: Double) -> AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.9))
                .animation(.spring(response: 0.35, dampingFraction: 0.75).delay(delay)),
            removal: .identity
        )
    }

    /// A boxy pixel panel spanning most of the screen's width: white frame,
    /// hard shadow, wide pixel-font title.
    private func banner(title: String, lines: [String], button: (String, () -> Void)?,
                        sharing: Bool = false) -> some View {
        VStack(spacing: 12) {
            PixelText(text: title, color: PixelPalette.lightYellow, style: .title)
            if sharing && isNewBest {
                PixelText(text: "NEW HIGH SCORE!", color: PixelPalette.loadingGreen, style: .caption)
            }
            VStack(spacing: 6) {
                ForEach(lines, id: \.self) { line in
                    PixelText(text: line, color: .white, style: .caption)
                }
            }
            if let button {
                PixelButton(title: button.0, action: button.1)
                    .frame(width: 200)
                    .padding(.top, 4)
            }
            if sharing {
                shareButtons
            }
        }
        .padding(.vertical, 22)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .background(PixelPanel())
        .padding(.horizontal, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(([title] + lines).joined(separator: ". ").capitalized)
    }

    // MARK: Controls

    /// Two big buttons, one per side of the trunk, each with a chunky arrow
    /// pointing the way Oski will hop.
    private var controls: some View {
        HStack(spacing: 12) {
            PixelButton(title: "CHOP", arrow: .left) { chop(.left) }
                .accessibilityLabel("Chop left")
            PixelButton(title: "CHOP", arrow: .right) { chop(.right) }
                .accessibilityLabel("Chop right")
        }
        .disabled(phase != .ready && phase != .playing)
        .opacity(phase == .ready || phase == .playing ? 1 : 0.4)
    }

    // MARK: Game logic

    /// Builds a fresh tree. A bough is never followed directly by one on the
    /// opposite side, so there's always a safe side for the next chop.
    private func buildTree() {
        var result = [Segment(branch: nil), Segment(branch: nil)]
        var previous: Side? = nil
        while result.count < treeHeight(for: level) {
            let branch: Side?
            if let previous {
                branch = Bool.random() ? previous : nil
            } else {
                branch = Double.random(in: 0..<1) < 0.6 ? (Bool.random() ? .left : .right) : nil
            }
            result.append(Segment(branch: branch))
            previous = branch
        }
        segments = result
    }

    /// Hops Oski to `side` and swings: the bottom log flies out, the trunk
    /// drops a step, and a bough that lands on Oski's side ends the run.
    private func chop(_ side: Side) {
        switch phase {
        case .ready: phase = .playing
        case .playing: break
        default: return
        }

        player = side
        swingDate = Date()
        guard let bottom = segments.first else { return }

        // Stepped right into a bough.
        if bottom.branch == side { endRun(.squashed); return }

        TimberSounds.shared.chop()
        segments.removeFirst()
        flying.removeAll { Date().timeIntervalSince($0.start) > 1 }
        flying.append(FlyingLog(segment: bottom, toward: side.flipped, start: Date()))
        chops += 1
        energy = min(1, energy + refillPerChop)

        if segments.isEmpty {
            TimberSounds.shared.play(.fall)
            TimberSounds.shared.cheer(after: 0.8)
            fellDate = Date()
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { phase = .felled }
            recordBest()
        } else if segments[0].branch == side {
            // The next bough dropped onto Oski.
            endRun(.squashed)
        }
    }

    private func endRun(_ ending: Phase) {
        if ending == .outOfTime {
            // Oski stalls and the Tree comes down on top of him.
            TimberSounds.shared.play(.fall)
            endDate = Date()
            isTreeFalling = true
            withAnimation { phase = ending }
            Task {
                try? await Task.sleep(for: .seconds(3.5))
                isTreeFalling = false
            }
        } else {
            TimberSounds.shared.play(.squash)
            phase = ending
        }
        recordBest()
    }

    /// Saves any new best and renders the run's shareable score card.
    private func recordBest() {
        isNewBest = chops > bestChops
        bestChops = max(bestChops, chops)
        bestTrees = max(bestTrees, treesFelled)
        didCopyCard = false
        shareCard = renderShareCard()
    }

    // MARK: Sharing

    /// The score card as an image: the scene's dusk sky with the Bear Route
    /// logo and wordmark, the score, and where to get the app.
    @MainActor
    private func renderShareCard() -> UIImage? {
        let card = ScoreCard(chops: chops, trees: treesFelled, isNewBest: isNewBest)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        return renderer.uiImage
    }

    /// The headline that goes out with a shared score.
    private var shareTitle: String {
        isNewBest ? "New Timber High Score! Download Bear Route."
                  : "Beat my Timber score! Download Bear Route."
    }

    /// Share (text + image, to Messages or anywhere) and copy-image buttons
    /// for the end-of-run banners.
    @ViewBuilder
    private var shareButtons: some View {
        if let shareCard {
            HStack(spacing: 10) {
                Button {
                    isSharing = true
                } label: {
                    PixelText(text: "SHARE", color: .white, style: .caption)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(PixelPanel())
                        .contentShape(Rectangle())
                }
                .buttonStyle(SteadyButtonStyle())
                .accessibilityLabel("Share score")
                // The score image, the headline, and the App Store link go
                // out together, so a friend can tap once to get the app.
                .sheet(isPresented: $isSharing) {
                    ActivityView(items: [
                        ScoreImageItem(image: shareCard, title: shareTitle),
                        shareTitle,
                        Self.appStoreLink,
                    ])
                    .presentationDetents([.medium, .large])
                }

                Button {
                    UIPasteboard.general.image = shareCard
                    didCopyCard = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        didCopyCard = false
                    }
                } label: {
                    PixelText(text: didCopyCard ? "COPIED!" : "COPY IMAGE",
                              color: didCopyCard ? PixelPalette.loadingGreen : .white, style: .caption)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(PixelPanel())
                        .contentShape(Rectangle())
                }
                .buttonStyle(SteadyButtonStyle())
                .accessibilityLabel(didCopyCard ? "Copied" : "Copy score image")
            }
            .frame(maxWidth: 320)
        }
    }

    private func restart() {
        level = 1
        chops = 0
        startTree()
    }

    private func nextTree() {
        level += 1
        startTree()
    }

    private func startTree() {
        energy = 1
        player = .left
        flying = []
        buildTree()
        phase = .ready
    }

    /// Drains the energy bar about 30 times a second until the round ends or
    /// the tab is hidden (which cancels this task, pausing the game).
    private func runClock() async {
        guard phase == .playing, isSectionVisible else { return }
        var last = Date()
        while !Task.isCancelled, phase == .playing {
            try? await Task.sleep(for: .milliseconds(33))
            let now = Date()
            energy -= drainPerSecond * now.timeIntervalSince(last)
            last = now
            if energy <= 0 {
                energy = 0
                endRun(.outOfTime)
            }
        }
    }
}

// MARK: - Score card

/// The shareable score image, in the game's pixel style: the Bear Route
/// logo beside a white pixel wordmark, the run's score, and where friends
/// can get the app.
private struct ScoreCard: View {
    let chops: Int
    let trees: Int
    let isNewBest: Bool

    var body: some View {
        ZStack {
            TimberBackdrop()
            CRTOverlay()
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    Image("AppLogo")
                        .resizable()
                        .interpolation(.none)
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    PixelText(text: "BEAR ROUTE", color: .white, style: .hud)
                }
                Spacer(minLength: 0)
                PixelText(text: "TIMBER!", color: PixelPalette.lightYellow, style: .title)
                if isNewBest {
                    PixelText(text: "NEW HIGH SCORE!", color: PixelPalette.loadingGreen, style: .caption)
                }
                PixelText(text: "\(chops) CHOPS", color: .white, style: .title)
                PixelText(text: trees == 1 ? "1 TREE FELLED" : "\(trees) TREES FELLED",
                          color: .white, style: .caption)
                Spacer(minLength: 0)
                PixelText(text: "CAN YOU BEAT ME?", color: .white, style: .caption)
                PixelText(text: "GET BEAR ROUTE ON THE APP STORE",
                          color: .white.opacity(0.85), style: .footer)
            }
            .padding(.vertical, 22)
            .padding(.horizontal, 16)
            .background(PixelPanel().opacity(0.55).padding(10))
        }
        .frame(width: 360, height: 360)
    }
}

// MARK: - Share sheet

/// The system share sheet, for sending several items at once (the score
/// image, a headline, and the App Store link).
private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The score image as a share item, giving the share sheet's header the
/// headline and a thumbnail of the card.
private final class ScoreImageItem: NSObject, UIActivityItemSource {
    let image: UIImage
    let title: String

    init(image: UIImage, title: String) {
        self.image = image
        self.title = title
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any {
        image
    }

    func activityViewController(_ controller: UIActivityViewController,
                                itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        image
    }

    func activityViewController(_ controller: UIActivityViewController,
                                subjectForActivityType activityType: UIActivity.ActivityType?) -> String {
        title
    }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        metadata.imageProvider = NSItemProvider(object: image)
        metadata.iconProvider = NSItemProvider(object: image)
        return metadata
    }
}

// MARK: - Pixel chrome

/// The splash screen's segmented loading bar, repurposed as Oski's energy:
/// green while there's plenty left, then amber, then red.
private struct EnergyBar: View {
    let energy: Double
    private let segments = 20

    var body: some View {
        Canvas { ctx, size in
            let shadow: CGFloat = 3
            let frame = CGRect(x: 0, y: 0, width: size.width - shadow, height: size.height - shadow)
            ctx.fill(Path(frame.offsetBy(dx: shadow, dy: shadow)), with: .color(PixelPalette.titleShadow))
            ctx.fill(Path(frame), with: .color(.white))
            let inner = frame.insetBy(dx: 3, dy: 3)
            ctx.fill(Path(inner), with: .color(PixelPalette.titleShadow))

            let filled = Int((energy * Double(segments)).rounded(.up))
            let color = energy > 0.45 ? PixelPalette.loadingGreen
                : energy > 0.2 ? PixelPalette.lightYellow : PixelPalette.beacon
            let gap: CGFloat = 2
            let slots = inner.insetBy(dx: gap, dy: gap)
            let width = (slots.width - gap * CGFloat(segments - 1)) / CGFloat(segments)
            for index in 0..<segments {
                let rect = CGRect(x: slots.minX + CGFloat(index) * (width + gap), y: slots.minY,
                                  width: width, height: slots.height)
                ctx.fill(Path(rect), with: .color(index < filled ? color : .white.opacity(0.1)))
            }
        }
        .frame(height: 22)
        .accessibilityElement()
        .accessibilityLabel("Energy")
        .accessibilityValue("\(Int(energy * 100)) percent")
    }
}

/// A dark panel with a white pixel frame and a hard drop shadow.
private struct PixelPanel: View {
    var body: some View {
        ZStack {
            Rectangle().fill(PixelPalette.titleShadow).offset(x: 4, y: 4)
            Rectangle().fill(PixelPalette.titleShadow.opacity(0.92))
            Rectangle().strokeBorder(.white, lineWidth: 3)
        }
    }
}

/// A button style with no pressed highlight, so tapping fast doesn't make
/// the pixel buttons blink.
private struct SteadyButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

/// A chunky pixel button in the panel style, optionally led (or trailed) by
/// a big arrow.
private struct PixelButton: View {
    let title: String
    var arrow: GameView.Side? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if arrow == .left { arrowGlyph("<") }
                PixelText(text: title, color: .white, style: arrow == nil ? .caption : .hud)
                if arrow == .right { arrowGlyph(">") }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, arrow == nil ? 16 : 18)
            .background(PixelPanel())
            .contentShape(Rectangle())
        }
        .buttonStyle(SteadyButtonStyle())
        .accessibilityLabel(title.capitalized)
    }

    private func arrowGlyph(_ glyph: String) -> some View {
        PixelText(text: glyph, color: PixelPalette.loadingGreen, style: .title)
    }
}

// MARK: - Scene

/// The still backdrop: the splash's dithered dusk sky, a scatter of stars,
/// two rows of distant redwood silhouettes, and the forest floor. Equatable
/// with nothing to compare, so it's drawn once rather than on every frame.
private struct TimberBackdrop: View, Equatable {
    var body: some View {
        Canvas { ctx, size in
            TimberScene(size: size).drawBackdrop(in: ctx)
        }
    }
}

/// Lays the game out on a grid of chunky pixels and draws it. A phone gets
/// 4-pt pixels; wider screens get bigger ones, so the scene keeps about the
/// same number of pixels across and the tree and Oski stay in proportion.
private struct TimberScene {
    /// One pixel, in points.
    let u: CGFloat

    let cols: Int
    let rows: Int

    init(size: CGSize) {
        u = max(4, (size.width / 100).rounded(.down))
        cols = Int(size.width / u) + 1
        rows = Int(size.height / u) + 1
    }

    var groundTop: Int { rows * 79 / 100 }
    /// Room left at the top for the scoreboard and energy bar.
    var topMargin: Int { rows * 18 / 100 }
    var stumpHeight: Int { 3 }
    var trunkWidth: Int { max(12, cols * 19 / 100) }
    var trunkX: Int { (cols - trunkWidth) / 2 }
    var segmentHeight: Int { max(8, (groundTop - stumpHeight - topMargin) / GameView.visibleSegments) }
    var branchLength: Int { cols * 27 / 100 }

    func fill(_ ctx: GraphicsContext, _ x: Int, _ y: Int, _ w: Int = 1, _ h: Int = 1, _ color: Color) {
        guard w > 0, h > 0 else { return }
        ctx.fill(Path(CGRect(x: CGFloat(x) * u, y: CGFloat(y) * u,
                             width: CGFloat(w) * u, height: CGFloat(h) * u)),
                 with: .color(color))
    }

    /// A stable pseudo-random value in 0..<1, so the scenery never shimmers.
    static func noise(_ i: Int, _ salt: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: (i &* 73_856_093) ^ (salt &* 19_349_663))
        x ^= x >> 33
        x &*= 0xFF51AFD7ED558CCD
        x ^= x >> 33
        x &*= 0xC4CEB9FE1A85EC53
        x ^= x >> 33
        return Double(x % 10_000) / 10_000
    }

    // MARK: Backdrop

    func drawBackdrop(in ctx: GraphicsContext) {
        // Sky bands down to the forest line, checker-dithered between bands.
        let sky = PixelPalette.sky
        for y in 0..<groundTop {
            let t = Double(y) / Double(max(groundTop - 1, 1)) * Double(sky.count - 1)
            let base = Int(t)
            let next = min(base + 1, sky.count - 1)
            let fraction = t - Double(base)
            fill(ctx, 0, y, cols, 1, fraction > 0.75 ? sky[next] : sky[base])
            if fraction > 0.25 && fraction <= 0.75 {
                for x in stride(from: y % 2, to: cols, by: 2) {
                    fill(ctx, x, y, 1, 1, sky[next])
                }
            }
        }

        // Stars in the upper sky.
        for i in 0..<60 {
            let x = Int(Self.noise(i, 1) * Double(cols))
            let y = Int(Self.noise(i, 2) * Double(groundTop) * 0.45)
            fill(ctx, x, y, 1, 1, Self.noise(i, 3) < 0.25 ? PixelPalette.starWarm : .white.opacity(0.85))
        }

        // Low rolling hills: a far, hazy row and a nearer, darker one.
        drawHills(in: ctx, height: rows * 7 / 100, frequency: 0.09, phase: 1.3, color: PixelPalette.mountainFar)
        drawHills(in: ctx, height: rows * 4 / 100, frequency: 0.14, phase: 4.1, color: PixelPalette.mountainNear)

        // Forest floor.
        fill(ctx, 0, groundTop, cols, rows - groundTop, PixelPalette.hill)
        fill(ctx, 0, groundTop, cols, 1, PixelPalette.hillLight)
        for i in 0..<40 {
            let x = Int(Self.noise(i, 30) * Double(cols))
            let y = groundTop + 1 + Int(Self.noise(i, 31) * Double(rows - groundTop - 2))
            fill(ctx, x, y, 2, 1, Self.noise(i, 32) < 0.5 ? PixelPalette.hillLight : PixelPalette.hillDark)
        }
    }

    /// A band of gently rolling hills along the horizon, one pixel column at
    /// a time; two overlapping waves keep the skyline from looking regular.
    private func drawHills(in ctx: GraphicsContext, height: Int, frequency: Double, phase: Double, color: Color) {
        for x in 0..<cols {
            let wave = sin(Double(x) * frequency + phase) * 0.6
                + sin(Double(x) * frequency * 2.3 + phase * 1.7) * 0.4
            let columnHeight = Int(Double(height) * (0.55 + 0.45 * wave))
            fill(ctx, x, groundTop - columnHeight, 1, columnHeight, color)
        }
    }

    // MARK: Moving parts

    /// How long the Tree takes to come down on Oski when time runs out.
    static let fallDuration = 0.8

    func draw(in ctx: GraphicsContext, now: Date, segments: [GameView.Segment], player: GameView.Side,
              phase: GameView.Phase, swingDate: Date, fellDate: Date, endDate: Date,
              flying: [GameView.FlyingLog]) {
        // The stump the trunk stands on.
        fill(ctx, trunkX - 1, groundTop - stumpHeight, trunkWidth + 2, stumpHeight, Palette.barkDark)
        fill(ctx, trunkX - 1, groundTop - stumpHeight, trunkWidth + 2, 1, Palette.barkLight)

        // Out of time: the whole tree topples over, hinged at the stump,
        // straight down onto Oski's side.
        let sinceEnd = now.timeIntervalSince(endDate)
        var treeCtx = ctx
        if phase == .outOfTime {
            let t = min(sinceEnd / Self.fallDuration, 1)
            let sign: Double = player == .right ? 1 : -1
            let pivot = CGPoint(x: CGFloat(trunkX + trunkWidth / 2) * u,
                                y: CGFloat(groundTop - stumpHeight) * u)
            treeCtx.translateBy(x: pivot.x, y: pivot.y)
            treeCtx.rotate(by: .degrees(sign * 86 * t * t))
            treeCtx.translateBy(x: -pivot.x, y: -pivot.y)
        }

        let shown = min(segments.count, GameView.visibleSegments + 1)
        for index in 0..<shown {
            let y = groundTop - stumpHeight - (index + 1) * segmentHeight
            drawSegment(in: treeCtx, x: trunkX, y: y, segment: segments[index])
        }

        // The redwood's crown, once the top of the tree comes into view.
        let crownBase = groundTop - stumpHeight - segments.count * segmentHeight
        if crownBase > 0 {
            drawCrown(in: treeCtx, baseY: crownBase, lookingAt: player,
                      fallingAway: phase == .felled ? player.flipped : nil,
                      since: now.timeIntervalSince(fellDate))
        }

        for log in flying {
            drawFlying(log, in: ctx, now: now)
        }

        let crushed = phase == .outOfTime && sinceEnd >= Self.fallDuration
        drawOski(in: ctx, side: player, squashed: phase == .squashed || crushed,
                 swinging: now.timeIntervalSince(swingDate) < 0.12)

        if phase == .felled {
            drawCelebration(in: ctx, landingSide: player.flipped, since: now.timeIntervalSince(fellDate))
        } else if phase == .outOfTime {
            drawCelebration(in: ctx, landingSide: player, since: sinceEnd, confetti: false)
        }
    }

    /// When the Tree hits the ground (felled, or fallen on Oski when time
    /// runs out — then without the confetti): billowing gray pixel clouds of steam
    /// and dust boiling up out of the ground along its length and around the
    /// stump, and Cal blue-and-gold confetti raining down for the cheering
    /// crowd.
    private func drawCelebration(in ctx: GraphicsContext, landingSide: GameView.Side, since elapsed: TimeInterval,
                                 confetti: Bool = true) {
        let impact = 0.8
        guard elapsed > impact else { return }
        let t = elapsed - impact

        // Steam and dust: gray puffs bursting up from the ground along where
        // the Tree landed, swelling, drifting up, and fading over ~3.5 s.
        let stumpX = trunkX + trunkWidth / 2
        let landingDirection = landingSide == .right ? 1.0 : -1.0
        let grays = [Palette.steamLight, Palette.steam, Palette.steamDark]
        for i in 0..<34 {
            let delay = Self.noise(i, 70) * 0.6
            let life = t - delay
            guard life > 0, life < 3.5 else { continue }
            // Spread from the stump out along the fallen trunk's length.
            let along = Self.noise(i, 71) * Double(trunkWidth) * 5.5 - Double(trunkWidth) * 0.5
            let drift = (Self.noise(i, 72) - 0.5) * life * 12
            let x = stumpX + Int(landingDirection * along + drift)
            let y = groundTop - 1 - Int(life * (5 + Self.noise(i, 73) * 11))
            let radius = 2 + Int(life * (2.5 + Self.noise(i, 74) * 2.5))
            let fade = max(0, 1 - life / 3.5)
            let color = grays[i % grays.count]
            drawPuff(in: ctx, centerX: x, centerY: y, radius: radius, color: color.opacity(0.8 * fade))
        }

        // Confetti in Cal colors, fluttering down for ~4 s.
        guard confetti else { return }
        let width = Double(cols)
        for i in 0..<46 {
            let delay = Self.noise(i, 80) * 0.8
            let life = t - delay
            guard life > 0, life < 4 else { continue }
            let x = Int(Self.noise(i, 81) * width + sin(life * 4 + Double(i)) * 3)
            let y = Int(Double(rows) * 0.12 + life * (18 + Self.noise(i, 82) * 22))
            guard y < groundTop else { continue }
            let color = i % 3 == 0 ? Palette.calBlue : i % 3 == 1 ? Palette.calGold : Color.white
            fill(ctx, x, y, 1 + i % 2, 1 + (i + 1) % 2, color)
        }
    }

    /// A round pixel puff of steam or dust.
    private func drawPuff(in ctx: GraphicsContext, centerX: Int, centerY: Int, radius: Int, color: Color) {
        for dy in -radius...radius {
            let t = Double(dy) / Double(radius)
            let span = Int(Double(radius) * (1 - t * t).squareRoot())
            fill(ctx, centerX - span, centerY + dy, span * 2 + 1, 1, color)
        }
    }

    /// One log of redwood: fibrous vertical bark, a seam at the top, a small
    /// harmless leafy tuft, and — if it has one — a long, leafy bough.
    private func drawSegment(in ctx: GraphicsContext, x: Int, y: Int, segment: GameView.Segment) {
        let w = trunkWidth, h = segmentHeight
        fill(ctx, x, y, w, h, Palette.bark)
        // Bark fibers run unbroken from log to log, keyed to the column.
        for c in 0..<w {
            if c == 0 || c == w - 1 {
                fill(ctx, x + c, y, 1, h, Palette.barkShade)
            } else if Self.noise(c, 3) < 0.24 {
                fill(ctx, x + c, y + 1, 1, h - 2, Palette.barkDark)
            } else if Self.noise(c, 9) < 0.16 {
                fill(ctx, x + c, y + 2, 1, h - 4, Palette.barkLight)
            }
        }
        fill(ctx, x, y, w, 1, Palette.barkDark)

        // A little sprig of needles on one side, just for leafiness.
        let tuftSide: GameView.Side = segment.seed % 2 == 0 ? .left : .right
        if segment.branch != tuftSide {
            let tuftY = y + h / 3 + segment.seed % max(h / 3, 1)
            let tuftW = 4 + segment.seed % 3
            let tuftX = tuftSide == .left ? x - tuftW : x + w
            drawFoliage(in: ctx, centerX: tuftX + tuftW / 2, centerY: tuftY, halfWidth: tuftW / 2 + 1,
                        halfHeight: 2, salt: segment.seed)
        }

        guard let branch = segment.branch else { return }
        let length = branchLength
        let stickY = y + h / 2 - 1
        let stickX = branch == .left ? x - length : x + w
        fill(ctx, stickX, stickY, length, 2, Palette.barkDark)
        // A big, drooping spray of redwood needles toward the bough's end.
        let sprayCenter = branch == .left ? x - length * 6 / 10 : x + w + length * 6 / 10
        drawFoliage(in: ctx, centerX: sprayCenter, centerY: stickY - 1, halfWidth: length * 5 / 10,
                    halfHeight: max(4, h * 4 / 10), salt: segment.seed + 7)
        drawFoliage(in: ctx, centerX: sprayCenter + (branch == .left ? -length / 5 : length / 5),
                    centerY: stickY + h / 5, halfWidth: length * 3 / 10, halfHeight: max(3, h / 4),
                    salt: segment.seed + 13)
    }

    /// A pixel blob of needles: a dark base, lit along its top, shaded along
    /// its bottom, with a speckle of bright tips.
    private func drawFoliage(in ctx: GraphicsContext, centerX: Int, centerY: Int,
                             halfWidth: Int, halfHeight: Int, salt: Int) {
        guard halfWidth > 0, halfHeight > 0 else { return }
        for dy in -halfHeight...halfHeight {
            let t = Double(dy) / Double(halfHeight)
            let span = Int(Double(halfWidth) * (1 - t * t).squareRoot())
            guard span > 0 else { continue }
            let color = dy < -halfHeight / 3 ? Palette.needlesLight
                : dy > halfHeight / 2 ? Palette.needlesDark : Palette.needles
            fill(ctx, centerX - span, centerY + dy, span * 2 + 1, 1, color)
            // Bright needle tips scattered across the spray.
            for i in 0..<max(1, span / 3) {
                let tip = centerX - span + Int(Self.noise(i + dy * 31, salt) * Double(span * 2))
                if Self.noise(i, salt + dy) < 0.5 {
                    fill(ctx, tip, centerY + dy, 1, 1, Palette.needlesTip)
                }
            }
        }
    }

    /// The top of the redwood: stacked, drooping tiers narrowing to a spire,
    /// wearing the Stanford Tree's goofy face. Once felled, it topples away
    /// from Oski.
    private func drawCrown(in ctx: GraphicsContext, baseY: Int, lookingAt player: GameView.Side,
                           fallingAway direction: GameView.Side?, since elapsed: TimeInterval) {
        var ctx = ctx
        let centerX = trunkX + trunkWidth / 2
        if let direction {
            let t = min(elapsed / 0.9, 1)
            let sign: Double = direction == .right ? 1 : -1
            let pivot = CGPoint(x: CGFloat(centerX) * u, y: CGFloat(baseY) * u)
            ctx.translateBy(x: pivot.x, y: pivot.y)
            ctx.rotate(by: .degrees(sign * 88 * t * t))
            ctx.translateBy(x: -pivot.x, y: -pivot.y)
        }

        // A bit of bare trunk under the crown, then the tiers.
        let tiers = 6
        let tierHeight = max(6, segmentHeight * 9 / 10)
        fill(ctx, trunkX, baseY - tierHeight, trunkWidth, tierHeight, Palette.bark)
        for tier in 0..<tiers {
            let halfWidth = trunkWidth * (21 - tier * 2) / 10
            let centerY = baseY - tierHeight - tier * tierHeight * 7 / 10
            drawFoliage(in: ctx, centerX: centerX, centerY: centerY,
                        halfWidth: halfWidth, halfHeight: tierHeight / 2 + 1, salt: 100 + tier)
        }
        // The spire.
        let spireBase = baseY - tierHeight - tiers * tierHeight * 7 / 10
        for dy in 0..<tierHeight {
            let span = max(0, dy / 2)
            fill(ctx, centerX - span, spireBase - tierHeight + dy, span * 2 + 1, 1, Palette.needles)
        }

        drawFace(in: ctx, centerX: centerX, centerY: baseY - tierHeight - 26,
                 lookingAt: player, dazed: direction != nil)
    }

    /// The Stanford Tree at its ugliest, drawn big — every face pixel is a
    /// 2×2 block, so it spans most of the crown: a huge, bloodshot, yellowed
    /// eye and a beady half-shut squint, both with saggy bags, under a thick,
    /// hairy unibrow; a bulbous nose with flared nostrils and hairy warts;
    /// pimples and a hairy mole; and a gaping, lopsided mouth with crooked
    /// yellow teeth, a lolling tongue, and a drip of drool. Both eyes X out
    /// once the Tree has been felled.
    private func drawFace(in ctx: GraphicsContext, centerX: Int, centerY: Int,
                          lookingAt player: GameView.Side, dazed: Bool) {
        let scale = 2
        // Places a block in face units (each one `scale` grid pixels).
        func px(_ x: Int, _ y: Int, _ w: Int = 1, _ h: Int = 1, _ color: Color) {
            fill(ctx, centerX + x * scale, centerY + y * scale, w * scale, h * scale, color)
        }
        let look = player == .left ? -1 : 1
        let brow = Palette.barkDark
        let bag = Palette.eyeBag

        // A thick, crooked, hairy unibrow.
        px(-13, -7, 5, 1, brow)
        px(-9, -8, 8, 2, brow)
        px(-1, -9, 6, 2, brow)
        px(5, -8, 7, 1, brow)
        for (x, y) in [(-11, -8), (-6, -10), (2, -10), (8, -9), (11, -8)] {
            px(x, y, 1, 1, brow)
        }

        // The huge left eye: yellowed, veiny, with a bag sagging beneath.
        px(-11, -5, 6, 8, Palette.eyeWhite)
        px(-12, -4, 8, 6, Palette.eyeWhite)
        px(-11, 1, 1, 1, Palette.bloodshot)
        px(-10, 2, 2, 1, Palette.bloodshot)
        px(-6, -4, 1, 2, Palette.bloodshot)
        px(-7, -2, 1, 1, Palette.bloodshot)
        px(-12, 3, 8, 1, bag)
        px(-11, 4, 6, 1, bag)

        // The beady right eye, half shut under a droopy lid.
        px(4, -4, 5, 4, Palette.eyeWhite)
        px(4, -4, 5, 2, Palette.needlesDark)
        px(4, 0, 6, 1, bag)
        px(5, 1, 4, 1, bag)

        if dazed {
            for i in 0..<5 {
                px(-10 + i, -3 + i, 1, 1, .black)
                px(-6 - i, -3 + i, 1, 1, .black)
            }
            px(4, -2, 1, 1, .black); px(8, -2, 1, 1, .black)
            px(5, -1, 3, 1, .black)
        } else {
            // A tiny wandering pupil in the big eye; a beady one in the squint.
            px(-8 + look * 2, -1, 1, 1, .black)
            px(6 + max(look, 0), -2, 2, 2, .black)
        }

        // A bulbous nose with flared nostrils and two hairy warts.
        px(-2, -2, 5, 7, Palette.nose)
        px(-4, 0, 9, 5, Palette.nose)
        px(-3, 5, 7, 1, Palette.noseDark)
        px(-2, 4, 2, 1, .black)
        px(2, 4, 2, 1, .black)
        px(3, -1, 1, 1, Palette.wart)
        px(4, -2, 1, 1, brow)
        px(-4, 1, 1, 1, Palette.wart)
        px(-5, 0, 1, 1, brow)

        // Pimples and a hairy mole.
        for (x, y) in [(-12, 6), (-10, 7), (9, 4), (11, 6)] {
            px(x, y, 1, 1, Palette.bloodshot)
        }
        px(12, 2, 1, 1, brow)
        px(13, 1, 1, 1, brow)

        // A gaping, lopsided mouth sagging to one side.
        px(-10, 7, 4, 1, Palette.stanfordRed)
        px(-7, 8, 16, 1, Palette.stanfordRed)
        px(-9, 9, 19, 4, Palette.stanfordRedDark)
        px(-8, 13, 16, 1, Palette.stanfordRed)
        px(9, 10, 2, 3, Palette.stanfordRed)
        // Crooked, yellowed teeth with gaps, top and bottom.
        px(-7, 9, 2, 2, Palette.tooth)
        px(-3, 9, 1, 1, Palette.tooth)
        px(0, 9, 3, 2, .white)
        px(5, 9, 1, 2, Palette.tooth)
        px(-5, 12, 1, 1, Palette.tooth)
        px(3, 12, 2, 1, Palette.tooth)
        // A lolling tongue and a drip of drool.
        px(-2, 11, 5, 2, Palette.tongue)
        px(8, 14, 1, 2, Palette.drool)
        px(8, 16, 1, 1, Palette.drool.opacity(0.6))
    }

    /// A chopped log spinning off the side opposite Oski.
    private func drawFlying(_ log: GameView.FlyingLog, in ctx: GraphicsContext, now: Date) {
        let t = now.timeIntervalSince(log.start)
        guard t < 0.8 else { return }
        var ctx = ctx
        let sign: CGFloat = log.toward == .right ? 1 : -1
        let width = CGFloat(cols) * u
        let height = CGFloat(rows) * u
        let start = CGPoint(x: CGFloat(trunkX + trunkWidth / 2) * u,
                            y: CGFloat(groundTop - stumpHeight - segmentHeight / 2) * u)
        let x = start.x + sign * CGFloat(t) * width * 1.3
        let y = start.y - CGFloat(t) * height * 0.45 + CGFloat(t * t) * height * 1.2
        ctx.opacity = 1 - t / 0.8
        ctx.translateBy(x: x, y: y)
        ctx.rotate(by: .radians(Double(sign) * t * 9))
        drawSegment(in: ctx, x: -trunkWidth / 2, y: -segmentHeight / 2, segment: log.segment)
    }

    // MARK: Oski and the Axe

    /// Oski, 12×16 pixels, facing right: ears, brown head with a tan snout,
    /// a Cal-blue shirt with a gold belt, and dark legs. Mirrored to face
    /// left when standing on the right of the trunk.
    private static let oski: [String] = [
        "..k......k..",
        ".kbk....kbk.",
        ".kbbbbbbbbk.",
        "kbbbbbbbbbbk",
        "kbbbbbbbebbk",
        "kbbbbbbbblll",
        "kbbbbbbbbllx",
        ".kbbbbbbbbk.",
        "..uuuuuuuu..",
        ".uuuuuuuuuu.",
        "uuuuuuuuuuuu",
        "uuuuuuuuuubb",
        ".uuuuuuuuu..",
        ".gggggggggg.",
        "..kk...kk...",
        "..kk...kk...",
    ]

    private func drawOski(in ctx: GraphicsContext, side: GameView.Side, squashed: Bool, swinging: Bool) {
        let spriteWidth = 12, spriteHeight = 16
        let gap = 3
        let originX = side == .left ? trunkX - gap - spriteWidth : trunkX + trunkWidth + gap
        let originY = groundTop - spriteHeight
        let facingRight = side == .left

        var ctx = ctx
        if squashed {
            // Flattened under the bough.
            let feet = CGFloat(groundTop) * u
            ctx.translateBy(x: 0, y: feet)
            ctx.scaleBy(x: 1, y: 0.4)
            ctx.translateBy(x: 0, y: -feet)
        }

        // Places a run of pixels given in right-facing sprite coordinates.
        func cell(_ dx: Int, _ dy: Int, _ w: Int, _ h: Int, _ color: Color) {
            let x = facingRight ? originX + dx : originX + (spriteWidth - 1) - dx - (w - 1)
            fill(ctx, x, originY + dy, w, h, color)
        }

        for (dy, row) in Self.oski.enumerated() {
            for (dx, code) in row.enumerated() {
                let color: Color
                switch code {
                case "k": color = Palette.bearDark
                case "b": color = Palette.bear
                case "l": color = Palette.bearLight
                case "u": color = Palette.calBlue
                case "g": color = Palette.calGold
                case "x": color = .black
                case "e": color = squashed ? Palette.bearDark : .black
                default: continue
                }
                cell(dx, dy, 1, 1, color)
            }
        }
        if squashed {
            // X'd-out eye.
            cell(7, 3, 1, 1, .black); cell(9, 3, 1, 1, .black)
            cell(8, 4, 1, 1, .black)
            cell(7, 5, 1, 1, .black); cell(9, 5, 1, 1, .black)
        }

        drawAxe(cell: cell, swinging: swinging)
    }

    /// The Axe, after the Big Game trophy: a long wooden haft and a broad
    /// steel blade with a bright cutting edge. Raised overhead between chops,
    /// level and biting at the bark mid-swing.
    private func drawAxe(cell: (Int, Int, Int, Int, Color) -> Void, swinging: Bool) {
        let handX = 11, handY = 11
        if swinging {
            cell(handX, handY, 12, 1, Palette.haft)
            cell(handX, handY + 1, 12, 1, Palette.haftDark)
            // Blade at the haft's end, edge facing the trunk.
            let widths = [2, 3, 4, 5, 5, 5, 5, 4, 3, 2]
            for (i, width) in widths.enumerated() {
                let y = handY - 4 + i
                cell(handX + 10, y, width, 1, Palette.steel)
                cell(handX + 10 + width - 1, y, 1, 1, Palette.steelEdge)
            }
            cell(handX + 10, handY - 4, 1, 10, Palette.steelDark)
        } else {
            cell(handX - 1, handY - 13, 1, 15, Palette.haft)
            cell(handX, handY - 13, 1, 15, Palette.haftDark)
            // Blade near the top, flaring toward the trunk.
            let widths = [3, 4, 5, 6, 6, 5, 4, 3]
            for (i, width) in widths.enumerated() {
                let y = handY - 15 + i
                cell(handX + 1, y, width, 1, Palette.steel)
                cell(handX + width, y, 1, 1, Palette.steelEdge)
            }
            cell(handX + 1, handY - 15, 1, 8, Palette.steelDark)
        }
    }

    /// The tree, Oski, and the Axe. The sky, forest, and ground come from
    /// the splash screen's `PixelPalette`.
    enum Palette {
        static let bark = rgb(0x8A3B24)
        static let barkShade = rgb(0x6E2C1A)
        static let barkDark = rgb(0x5E2414)
        static let barkLight = rgb(0xB0532F)
        static let needles = rgb(0x2F6B3A)
        static let needlesLight = rgb(0x4E9A4F)
        static let needlesDark = rgb(0x1E4A2A)
        static let needlesTip = rgb(0x8FD07A)
        static let stanfordRed = rgb(0xC41E2A)
        static let stanfordRedDark = rgb(0x7A0E16)
        static let bloodshot = rgb(0xE0464F)
        static let nose = rgb(0x9C5A3C)
        static let noseDark = rgb(0x6B3826)
        static let wart = rgb(0x6F8F3A)
        static let tooth = rgb(0xE8D9A0)
        static let eyeWhite = rgb(0xF0E8C4)
        static let eyeBag = rgb(0x3E5A34)
        static let tongue = rgb(0xE87A8E)
        static let drool = rgb(0xCFE8F5)
        static let steamLight = rgb(0xC4C8CC)
        static let steam = rgb(0x9EA3A9)
        static let steamDark = rgb(0x767C84)
        static let bear = rgb(0x8B5A2B)
        static let bearDark = rgb(0x5C3A1C)
        static let bearLight = rgb(0xC79A6B)
        static let calBlue = rgb(0x1E3A8A)
        static let calGold = rgb(0xFDB515)
        static let haft = rgb(0x8A6038)
        static let haftDark = rgb(0x5E3F22)
        static let steel = rgb(0x9AA3AD)
        static let steelDark = rgb(0x5F6870)
        static let steelEdge = rgb(0xE4E9EE)

        private static func rgb(_ hex: Int) -> Color {
            Color(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
        }
    }
}

// MARK: - Sound

/// The game's sound effects. Most are synthesized on the fly like the splash
/// chime: a woody "thock" for each chop (pitched a little differently every
/// time), a falling buzz when Oski is squashed, and a creak-then-crash when
/// the Tree comes down. The applause when it falls is a real recording
/// bundled with the app. Uses
/// the ambient session category, so it mixes with other audio and stays
/// quiet when the ringer is switched to silent.
@MainActor
final class TimberSounds {
    static let shared = TimberSounds()

    enum Effect: CaseIterable { case chopLow, chopMid, chopHigh, squash, fall }

    private let engine = AVAudioEngine()
    /// A few players in rotation, so rapid chops overlap instead of cutting
    /// each other off.
    private let players = (0..<4).map { _ in AVAudioPlayerNode() }
    private var nextPlayer = 0
    private var buffers: [Effect: AVAudioPCMBuffer] = [:]

    /// A real recording of an audience applauding — "applause-2" by
    /// Sandermotions, recorded at De Doelen, Rotterdam (CC0, via Wikimedia
    /// Commons) — trimmed to five seconds of clapping.
    private lazy var cheer: AVAudioPlayer? = {
        guard let url = Bundle.main.url(forResource: "Applause", withExtension: "m4a") else { return nil }
        let player = try? AVAudioPlayer(contentsOf: url)
        player?.prepareToPlay()
        return player
    }()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)

    func chop() {
        play([.chopLow, .chopMid, .chopHigh].randomElement() ?? .chopMid)
    }

    /// A round of applause, starting `delay` seconds from now (timed to when
    /// the Tree hits the ground).
    func cheer(after delay: TimeInterval) {
        guard let format, startIfNeeded(format: format), let cheer else { return }
        cheer.stop()
        cheer.currentTime = 0
        cheer.volume = 1
        cheer.play(atTime: cheer.deviceCurrentTime + delay)
    }

    func play(_ effect: Effect) {
        guard let format, startIfNeeded(format: format), let buffer = buffers[effect] else { return }
        let player = players[nextPlayer]
        nextPlayer = (nextPlayer + 1) % players.count
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        player.play()
    }

    /// Shuts the engine down and hands the audio session back, e.g. when the
    /// game tab is put away.
    func stop() {
        cheer?.stop()
        guard engine.isRunning else { return }
        players.forEach { $0.stop() }
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startIfNeeded(format: AVAudioFormat) -> Bool {
        if engine.isRunning { return true }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient)
            try session.setActive(true)
            if buffers.isEmpty {
                for player in players {
                    engine.attach(player)
                    engine.connect(player, to: engine.mainMixerNode, format: format)
                }
                for effect in Effect.allCases {
                    buffers[effect] = Self.render(effect, format: format)
                }
            }
            try engine.start()
            return true
        } catch {
            return false
        }
    }

    // MARK: Synthesis

    private static func render(_ effect: Effect, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        switch effect {
        case .chopLow: chop(format: format, pitch: 0.88)
        case .chopMid: chop(format: format, pitch: 1)
        case .chopHigh: chop(format: format, pitch: 1.12)
        case .squash: squash(format: format)
        case .fall: fall(format: format)
        }
    }

    /// Fills a buffer of `duration` seconds from a sample function of time.
    private static func buffer(format: AVAudioFormat, duration: Double,
                               sample: (Double) -> Double) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(duration * format.sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let samples = buffer.floatChannelData?[0] else { return nil }
        for i in 0..<Int(frames) {
            samples[i] = Float(max(-1, min(1, sample(Double(i) / format.sampleRate))))
        }
        buffer.frameLength = frames
        return buffer
    }

    /// Low-passed white noise, for wood and crash textures. One-pole filter:
    /// higher `smoothing` means a duller, deeper rumble.
    private struct Noise {
        var state = 0.0
        var generator = SystemRandomNumberGenerator()
        mutating func next(smoothing: Double) -> Double {
            let white = Double.random(in: -1...1, using: &generator)
            state = state * smoothing + white * (1 - smoothing)
            return state
        }
    }

    /// The axe biting wood: a sharp click of bright noise, then a short,
    /// pitch-dropping knock with a dull woody body.
    private static func chop(format: AVAudioFormat, pitch: Double) -> AVAudioPCMBuffer? {
        var noise = Noise()
        var phase = 0.0
        let rate = format.sampleRate
        return buffer(format: format, duration: 0.16) { t in
            let frequency = (170 - 90 * min(t / 0.08, 1)) * pitch
            phase += frequency / rate
            let knock = sin(2 * .pi * phase) * exp(-t * 32)
            let click = noise.next(smoothing: 0.35) * exp(-t * 140) * 1.6
            let body = noise.next(smoothing: 0.92) * exp(-t * 45) * 2.2
            return (knock * 0.55 + click + body) * 0.55
        }
    }

    /// A falling, buzzy "bwomp" for a squash or running out of steam.
    private static func squash(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        var phase = 0.0
        let rate = format.sampleRate
        return buffer(format: format, duration: 0.45) { t in
            let frequency = 320 * pow(0.18, t / 0.45)
            phase += frequency / rate
            let square: Double = phase.truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : -1
            return square * min(t / 0.005, 1) * exp(-t * 4) * 0.14
        }
    }

    /// The Tree going over: a slow wooden creak, then a deep crash of leaves
    /// and timber hitting the ground — kept fairly soft, so the applause
    /// (a real recording, played separately) carries the moment.
    private static func fall(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        var noise = Noise()
        var phase = 0.0
        let rate = format.sampleRate
        let crashAt = 0.75
        let volume = 0.45
        return buffer(format: format, duration: 1.8) { t in
            var sample = 0.0
            if t < crashAt {
                // Creak: a rough, wobbling sawtooth that slows as it leans.
                let frequency = 95 + 25 * sin(t * 38) - 30 * t
                phase += frequency / rate
                let saw = phase.truncatingRemainder(dividingBy: 1) * 2 - 1
                let swell = min(t / 0.2, 1) * (1 - t / crashAt * 0.4)
                sample += saw * swell * 0.12
            } else {
                let c = t - crashAt
                sample += noise.next(smoothing: 0.97) * exp(-c * 3.2) * 4.5
                sample += sin(2 * .pi * 55 * c) * exp(-c * 6) * 0.5
            }
            return sample * volume
        }
    }
}

#Preview {
    GameView()
}
