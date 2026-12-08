//
//  ContentView.swift
//  Bear Route
//
//  Created by Jacob Quion on 7/30/26.
//

import SwiftUI
import AVFoundation

extension EnvironmentValues {
    /// Whether the section a view belongs to is the one currently on screen.
    /// Every section is kept alive in a stack, so `onAppear` fires only once
    /// per launch — screens that need to restart something each time they're
    /// opened (the RSF crowd ring's sweep) watch this instead.
    @Entry var isSectionVisible = true

    /// Bumped each time the top bar's refresh button is tapped for the
    /// section a view belongs to. Sections reload when it changes.i just want
    @Entry var refreshToken = 0
}

struct ContentView: View {
    /// Shows the branded launch screen briefly on startup, then reveals the app.
    @State private var showingSplash = true

    /// Owned here (not inside LibraryView) so its hours can start fetching during
    /// the splash — the Library tab is then already loaded when the user opens it.
    @StateObject private var libraryModel = LibraryViewModel()

    /// Owned here alongside the library model, so both survive tab switches.
    @StateObject private var diningModel = DiningViewModel()

    /// Owned here too, so loaded events survive tab switches.
    @StateObject private var eventsModel = EventsViewModel()

    /// How many times each section's refresh has been requested from the top
    /// bar, handed to that section as its `refreshToken`.
    @State private var refreshCounts: [AppSection: Int] = [:]

    /// The section currently on screen, chosen from the bottom tab bar.
    @State private var section: AppSection = .dining

    /// Drives the tab bar's status line into its "loading" state for a short
    /// beat whenever the section changes, so switching tabs reads as the new
    /// screen spinning up.
    @State private var isTabLoading = false

    @Namespace private var tabIndicator

    /// The window's width, so wide screens (iPad) can keep content in a
    /// readable centered column instead of stretching it edge to edge.
    @State private var windowWidth: CGFloat = 0

    /// The widest the scrolling content gets before it's centered.
    private static let readableWidth: CGFloat = 720

    /// Side margins for every screen's scroll content: nearly edge to edge on
    /// a phone, centered at `readableWidth` on anything wider.
    private var sideMargin: CGFloat {
        max(4, (windowWidth - Self.readableWidth) / 2)
    }

    /// The status bar shows loading while a tab switch settles, or while the
    /// current tab is fetching: Dining's menus (including the stand-in menus
    /// looked up afterwards) or the Library's hours.
    private var isSectionLoading: Bool {
        isTabLoading
            || (section == .dining && (diningModel.isLoading || diningModel.isLoadingFallbacks))
            || (section == .library && libraryModel.isLoading)
            || (section == .events && eventsModel.isLoading)
    }

    var body: some View {
        ZStack {
            main

            if showingSplash {
                // The splash dismisses itself once its loading sequence has
                // shown every message, rather than on a separate timer.
                SplashView {
                    withAnimation(.easeOut(duration: 0.45)) { showingSplash = false }
                }
                .transition(.opacity.combined(with: .scale(scale: 1.12)))
            }
        }
        // The app is always dark, whatever the system appearance.
        .preferredColorScheme(.dark)
        .task {
            // Prefetch library hours up front, while the splash is showing.
            await libraryModel.load()
        }
    }

    /// All sections are kept alive and stacked; only the chosen one is visible
    /// and interactive, so switching between them preserves each screen's state
    /// (scroll position, loaded data). The tab bar is stacked below the
    /// sections so it never covers content. (Not a safe-area inset: the
    /// sections' navigation bars ignore custom insets, so an inset bar would
    /// sit on top of them and hide their back buttons.)
    private var main: some View {
        VStack(spacing: 0) {
            ZStack {
                ForEach(AppSection.allCases) { item in
                    view(for: item)
                        .opacity(section == item ? 1 : 0)
                        .allowsHitTesting(section == item)
                        .zIndex(section == item ? 1 : 0)
                        .environment(\.isSectionVisible, section == item)
                        .environment(\.refreshToken, refreshCounts[item, default: 0])
                }
            }
            // Breathing room below the status bar, and slim side margins so
            // cards and photos run nearly to the screen edges. Scroll margins
            // (rather than padding) so the screens' own backgrounds still
            // fill the whole screen.
            .contentMargins(.top, 12, for: .scrollContent)
            .contentMargins(.horizontal, sideMargin, for: .scrollContent)

            tabBar
                .zIndex(2)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        .onChange(of: section) { _, _ in
            isTabLoading = true
            Task {
                try? await Task.sleep(for: .milliseconds(750))
                isTabLoading = false
            }
        }
    }

    @ViewBuilder
    private func view(for section: AppSection) -> some View {
        switch section {
        case .dining: DiningView(model: diningModel)
        case .library: LibraryView(model: libraryModel)
        case .gym: GymView()
        case .events: EventsView(model: eventsModel)
        case .game:
            GameView {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                    self.section = .dining
                }
            }
        }
    }

    /// The bottom navigation: the animated status line running flush along
    /// its top edge, then every section as an icon over a short label, with
    /// the selected one tinted and underlined by a small bar that slides
    /// between tabs. Its surface bleeds into the home-indicator area.
    private var tabBar: some View {
        VStack(spacing: 0) {
            TabLoadingBar(isLoading: isSectionLoading)
            tabButtons
                // On iPad, keep the tabs grouped in the middle rather than
                // spread across the whole width.
                .frame(maxWidth: 600)
        }
        .background(Theme.chrome.ignoresSafeArea(edges: .bottom))
    }

    private var tabButtons: some View {
        HStack(spacing: 0) {
            ForEach(AppSection.allCases) { item in
                let isSelected = section == item
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                        section = item
                    }
                } label: {
                    VStack(spacing: 4) {
                        TabIcon(section: item, isSelected: isSelected)
                            .frame(height: 26)
                        Text(item.tabTitle)
                            .font(.caption2.weight(isSelected ? .bold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)

                        ZStack {
                            if isSelected {
                                Capsule()
                                    .fill(Theme.readableBlue)
                                    .matchedGeometryEffect(id: "indicator", in: tabIndicator)
                            }
                        }
                        .frame(width: 34, height: 3)
                    }
                    .foregroundStyle(isSelected ? Theme.readableBlue : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 2)
    }
}

/// The app's top-level sections, surfaced through the bottom tab bar.
enum AppSection: String, CaseIterable, Identifiable {
    case dining, library, gym, events, game

    var id: String { rawValue }

    /// A shorter label that fits under the tab bar's icon.
    var tabTitle: String {
        switch self {
        case .library: "Library"
        case .gym: "Gym"
        case .game: "Timber"
        default: title
        }
    }

    var title: String {
        switch self {
        case .dining: "Dining"
        case .library: "Libraries"
        case .gym: "Exercise"
        case .events: "Events"
        case .game: "Timber"
        }
    }

    /// The SF Symbol for the tab, or nil for Timber, which draws a custom
    /// axe (SF Symbols has none).
    var icon: String? {
        switch self {
        case .dining: "pizza.slice"
        case .library: "books.vertical"
        case .gym: "figure.run"
        case .events: "laptopcomputer"
        case .game: nil
        }
    }
}

/// A tab's icon: its SF Symbol, or the hand-drawn axe for Timber. Either
/// way it takes the tab's tint.
struct TabIcon: View {
    let section: AppSection
    let isSelected: Bool

    var body: some View {
        if let symbol = section.icon {
            Image(systemName: symbol)
                .font(.system(size: 21, weight: isSelected ? .semibold : .regular))
        } else {
            // A touch larger than the symbols, since the tilted axe leaves
            // empty corners in its square.
            AxeShape()
                .fill()
                .frame(width: 29, height: 29)
        }
    }
}

/// Maps a point on a 24×24 design grid into the center square of `rect`, so
/// the custom tab icon can be laid out in the same units as SF Symbols.
private func gridTransform(for rect: CGRect) -> CGAffineTransform {
    let side = min(rect.width, rect.height)
    let scale = side / 24
    return CGAffineTransform(translationX: rect.midX - side / 2, y: rect.midY - side / 2)
        .scaledBy(x: scale, y: scale)
}

/// A woodcutter's axe held diagonally: a straight handle with a curved blade
/// at the top and a small poll on the back of the head.
struct AxeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        // Handle, drawn upright and tilted with the rest below.
        path.addRoundedRect(in: CGRect(x: 10.8, y: 3, width: 2.6, height: 19.5),
                            cornerSize: CGSize(width: 1.3, height: 1.3))
        // Blade: flares out from the handle into a curved cutting edge.
        path.move(to: CGPoint(x: 13, y: 4.2))
        path.addLine(to: CGPoint(x: 18, y: 2))
        path.addQuadCurve(to: CGPoint(x: 18, y: 13), control: CGPoint(x: 22.5, y: 7.5))
        path.addLine(to: CGPoint(x: 13, y: 10.2))
        path.closeSubpath()
        // Poll: the blunt back of the head.
        path.addRoundedRect(in: CGRect(x: 8.6, y: 4.6, width: 2.6, height: 5),
                            cornerSize: CGSize(width: 0.8, height: 0.8))
        // Lean the axe so its head sits up and to the right.
        let tilt = CGAffineTransform(translationX: 12, y: 12)
            .rotated(by: .pi / 7)
            .translatedBy(x: -12, y: -12)
        return path.applying(tilt).applying(gridTransform(for: rect))
    }
}

/// A slim status bar running flush along the top of the bottom tab bar. At
/// rest it "breathes" — a faint blue → violet → pink → orange rule gently
/// pulsing its opacity. When a tab starts loading a brighter segment in the same
/// gradient sweeps left → right once, reading as busy without a spinner.
struct TabLoadingBar: View {
    let isLoading: Bool

    /// Blue → violet → pink → orange, matching the app's accent glow.
    private static let gradient = LinearGradient(
        colors: [
            Color(red: 0.31, green: 0.66, blue: 1.0),
            Color(red: 0.71, green: 0.49, blue: 1.0),
            Color(red: 1.0, green: 0.44, blue: 0.71),
            Color(red: 1.0, green: 0.60, blue: 0.30),
        ],
        startPoint: .leading,
        endPoint: .trailing
    )

    /// Drives the idle breathing pulse (opacity), running while not loading.
    @State private var breathe = false

    /// Drives the loading sweep (horizontal offset): one pass per load.
    @State private var sweep = false

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let segment = width * 0.35
            ZStack(alignment: .leading) {
                // The idle/track rule, a subtle gradient that breathes when
                // not loading.
                Rectangle()
                    .fill(Self.gradient)
                    .opacity(isLoading ? 0.28 : (breathe ? 0.65 : 0.2))

                // The travelling gradient segment. It parks just off the
                // leading edge and finishes just off the trailing edge, so it's
                // only seen mid-pass — and a load that ends early doesn't cut
                // the pass short.
                Capsule()
                    .fill(Self.gradient)
                    .frame(width: segment)
                    .offset(x: sweep ? width : -segment)
            }
            .clipped()
        }
        .frame(height: 3)
        .animation(.easeInOut(duration: 0.3), value: isLoading)
        .onAppear { restartAnimation() }
        .onChange(of: isLoading) { _, _ in restartAnimation() }
    }

    /// Starts whichever animation matches the current state: a single
    /// left-to-right sweep when loading begins, or the gentle breathing pulse
    /// at rest.
    private func restartAnimation() {
        if isLoading {
            // Rewind to the start without animating, then make one pass.
            var rewind = Transaction()
            rewind.disablesAnimations = true
            withTransaction(rewind) { sweep = false }
            // Let the rewind render first; set back to back, the two updates
            // coalesce and the segment never moves on later loads.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(30))
                withAnimation(.easeInOut(duration: 0.7)) {
                    sweep = true
                }
            }
        } else {
            breathe = false
            withAnimation(.easeInOut(duration: 4.5).repeatForever(autoreverses: true)) {
                breathe = true
            }
        }
    }
}

/// The branded launch screen, styled like a video game's title/loading screen:
/// a full-screen pixel-art scene of the Bay at dusk — a dithered sunset sky,
/// the Golden Gate on the horizon, water, and the Campanile on the hill —
/// under a faint CRT scanline and vignette. The "BEAR / ROUTE" wordmark is set
/// in a matching pixel font; its letters drop in one by one, while a retro segmented bar loads and flips to "SUMMONING OSKI...". Stars
/// twinkle, lights flicker on the shore and water, a shooting star passes, and
/// the Campanile's beacon blinks. With Reduce Motion on, the scenery holds
/// still, but the loading messages still step through. Calls `onFinished`
/// once every message has been shown and "SUMMONING OSKI..." has had its beat.
struct SplashView: View {
    var onFinished: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Drives the wordmark letters dropping into place.
    @State private var titleIn = false

    var body: some View {
        ZStack {
            PixelBayScene(animated: !reduceMotion)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            CRTOverlay()
                .ignoresSafeArea()
                .accessibilityHidden(true)

            VStack(spacing: 0) {
                wordmark
                    .padding(.top, 72)
                Spacer()
                PixelLoadingBar(onFinished: onFinished)
                    .padding(.bottom, 28)
                PixelText(text: "Sather Tower (1913)", color: .white.opacity(0.8), style: .footer)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Sather Tower, 1913")
                    .padding(.bottom, 24)
            }
        }
        .onAppear(perform: start)
    }

    /// "BEAR" over "ROUTE" in the block font, all in white. Both lines share
    /// one glyph size.
    private var wordmark: some View {
        VStack(alignment: .leading, spacing: 12) {
            pixelWord("BEAR", firstLetterIndex: 0)
            pixelWord("ROUTE", firstLetterIndex: 4)
        }
        // 95% of the block font's natural size, pinned at the top so the
        // wordmark keeps its place under the status bar.
        .scaleEffect(0.95, anchor: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bear Route")
    }

    /// One word of the wordmark; each letter drops in a beat after the last,
    /// continuing the stagger across both lines.
    private func pixelWord(_ word: String, firstLetterIndex: Int) -> some View {
        HStack(spacing: BlockGlyph.letterSpacing) {
            ForEach(Array(word.enumerated()), id: \.offset) { index, letter in
                BlockGlyph(letter: letter)
                    .offset(y: titleIn ? 0 : -36)
                    .opacity(titleIn ? 1 : 0)
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.6)
                            .delay(0.1 + Double(firstLetterIndex + index) * 0.06),
                        value: titleIn
                    )
            }
        }
    }

    private func start() {
        titleIn = true
    }
}

// MARK: - Game-screen chrome

/// A retro segmented loading bar that fills in bright green under a caption
/// ending in "...". The caption steps through the status lines in order;
/// during each one the bar fills its share, then deliberately holds there for
/// a beat before moving on, like a game loading in stages. Once full it flips
/// to a steady "SUMMONING OSKI...".
private struct PixelLoadingBar: View {
    /// Called once the whole sequence, including the "SUMMONING OSKI..." beat, is done.
    let onFinished: () -> Void

    /// The status lines, in the order shown. Only use characters `PixelFont`
    /// has glyphs for.
    private static let lines = [
        "CHECKING MENUS",
        "WALKING TO MOFFITT",
    ]

    /// Shown once the bar is full, as the splash's last message.
    private static let finalLine = "SUMMONING OSKI..."

    /// A short pause before the first line starts filling.
    private static let leadIn = 0.2
    /// How long each status line stays up.
    private static let lineDuration = 0.9
    /// The part of each line's time spent filling; the rest is the hold.
    private static let fillFraction = 0.55

    /// When the bar is full and the final line appears.
    private static let finishTime = leadIn + lineDuration * Double(lines.count)
    /// How long "SUMMONING OSKI..." stays up before the splash is dismissed.
    private static let finalHold = 0.6

    @State private var startDate = Date()

    private let segments = 16
    /// Wide enough that the longest status line (plus its dots) fits above.
    private let width: CGFloat = 290

    var body: some View {
        // Always runs, even under Reduce Motion, so every message is shown.
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSince(startDate)
            let elapsed = max(t - Self.leadIn, 0)
            let index = min(Int(elapsed / Self.lineDuration), Self.lines.count - 1)
            let local = elapsed - Double(index) * Self.lineDuration
            let step = min(local / (Self.lineDuration * Self.fillFraction), 1)
            let progress = min((Double(index) + step) / Double(Self.lines.count), 1)
            let ready = t >= Self.finishTime
            let filled = ready ? segments : Int(progress * Double(segments))
            let line = Self.lines[index]

            VStack(alignment: .leading, spacing: 10) {
                PixelText(text: ready ? Self.finalLine : line + "...", color: .white, style: .caption)

                Canvas { ctx, size in
                    let shadow: CGFloat = 3
                    let frame = CGRect(x: 0, y: 0, width: size.width - shadow, height: size.height - shadow)
                    ctx.fill(Path(frame.offsetBy(dx: shadow, dy: shadow)), with: .color(PixelPalette.titleShadow))
                    ctx.fill(Path(frame), with: .color(.white))
                    let inner = frame.insetBy(dx: 3, dy: 3)
                    ctx.fill(Path(inner), with: .color(PixelPalette.titleShadow))

                    let gap: CGFloat = 2
                    let slots = inner.insetBy(dx: gap, dy: gap)
                    let segmentWidth = (slots.width - gap * CGFloat(segments - 1)) / CGFloat(segments)
                    for index in 0..<segments {
                        let rect = CGRect(
                            x: slots.minX + CGFloat(index) * (segmentWidth + gap),
                            y: slots.minY,
                            width: segmentWidth,
                            height: slots.height
                        )
                        let color = index < filled ? PixelPalette.loadingGreen : Color.white.opacity(0.1)
                        ctx.fill(Path(rect), with: .color(color))
                    }
                }
                .frame(width: width, height: 24)
            }
            .frame(width: width, alignment: .leading)
        }
        .accessibilityHidden(true)
        .task {
            // Timed from `startDate`, the same clock the messages run on, so
            // the splash can't leave before the last one has been shown.
            let untilReady = Self.finishTime - Date().timeIntervalSince(startDate)
            try? await Task.sleep(for: .seconds(max(untilReady, 0)))
            guard !Task.isCancelled else { return }
            RetroChime.shared.play()
            try? await Task.sleep(for: .seconds(Self.finalHold))
            guard !Task.isCancelled else { return }
            onFinished()
        }
    }
}

/// The "ready" sound for the splash: a quick, rising 8-bit arpeggio (C–E–G–C)
/// synthesized as a square wave, so there's no audio file to bundle. Uses the
/// ambient session category, so it mixes with other audio and stays quiet
/// when the ringer is switched to silent.
final class RetroChime {
    static let shared = RetroChime()

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var buffer: AVAudioPCMBuffer?

    func play() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.ambient)
            try session.setActive(true)

            if buffer == nil {
                guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1),
                      let made = Self.makeBuffer(format: format) else { return }
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: format)
                buffer = made
            }
            guard let buffer else { return }

            if !engine.isRunning { try engine.start() }
            player.scheduleBuffer(buffer, at: nil)
            player.play()
        } catch {
            return
        }

        // Shut the engine down once the chime has finished, and hand the
        // audio session back so anything we ducked can resume.
        Task {
            try? await Task.sleep(for: .seconds(1))
            player.stop()
            engine.stop()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    /// Renders the arpeggio: each note is a 25%-duty square wave with a fast
    /// attack and exponential decay; the last note rings longest.
    private static func makeBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let notes: [(frequency: Double, duration: Double)] = [
            (523.25, 0.07), (659.25, 0.07), (783.99, 0.07), (1046.50, 0.28),
        ]
        let sampleRate = format.sampleRate
        let totalFrames = AVAudioFrameCount(notes.reduce(0) { $0 + $1.duration } * sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames),
              let samples = buffer.floatChannelData?[0] else { return nil }

        var frame = 0
        for note in notes {
            let count = Int(note.duration * sampleRate)
            for i in 0..<count {
                let time = Double(i) / sampleRate
                let phase = (time * note.frequency).truncatingRemainder(dividingBy: 1)
                let square: Double = phase < 0.25 ? 1 : -1
                let attack = min(time / 0.003, 1)
                let decay = exp(-time * (note.duration > 0.1 ? 9 : 18))
                if frame < Int(totalFrames) {
                    samples[frame] = Float(square * attack * decay * 0.16)
                }
                frame += 1
            }
        }
        buffer.frameLength = AVAudioFrameCount(min(frame, Int(totalFrames)))
        return buffer
    }
}

/// Faint horizontal scanlines and a dark vignette, for a CRT/arcade feel.
struct CRTOverlay: View {
    var body: some View {
        ZStack {
            Canvas { ctx, size in
                var lines = Path()
                for y in stride(from: CGFloat(3), to: size.height, by: 4) {
                    lines.addRect(CGRect(x: 0, y: y, width: size.width, height: 1))
                }
                ctx.fill(lines, with: .color(.black.opacity(0.14)))
            }
            RadialGradient(
                colors: [.clear, .black.opacity(0.5)],
                center: .center,
                startRadius: 180,
                endRadius: 560
            )
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Pixel font

/// Sizing for pixel-font text: the width and height of one font pixel and
/// the offset of its hard drop shadow, in points. Pixels needn't be square,
/// so a style can stretch or squash its letters.
struct PixelTextStyle {
    let pixelWidth: CGFloat
    let pixelHeight: CGFloat
    let shadow: CGFloat

    /// The gap between letters is one font pixel; each glyph's frame already
    /// includes its shadow, so that much is taken back off.
    var letterSpacing: CGFloat { pixelWidth - shadow }

    // The small styles use multiples of ⅓ pt so each font pixel lands on
    // whole screen pixels on 3× displays; fractional sizes blur the letters.
    static let caption = PixelTextStyle(pixelWidth: 5.0 / 3, pixelHeight: 5.0 / 3, shadow: 1)
    static let footer = PixelTextStyle(pixelWidth: 4.0 / 3, pixelHeight: 4.0 / 3, shadow: 2.0 / 3)
    /// The game's scoreboard numbers.
    static let hud = PixelTextStyle(pixelWidth: 7.0 / 3, pixelHeight: 7.0 / 3, shadow: 1)
    /// The game's big banners ("TIMBER!"): wide, chunky letters.
    static let title = PixelTextStyle(pixelWidth: 5, pixelHeight: 4, shadow: 2)
}

/// A run of pixel-font text.
struct PixelText: View {
    let text: String
    let color: Color
    let style: PixelTextStyle

    var body: some View {
        HStack(spacing: style.letterSpacing) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, letter in
                PixelGlyph(letter: letter, color: color, style: style)
            }
        }
    }
}

/// A single letter drawn from the 7-row pixel font, with a hard drop shadow.
struct PixelGlyph: View {
    let letter: Character
    let color: Color
    let style: PixelTextStyle

    var body: some View {
        let rows = PixelFont.rows(for: letter)
        let columns = rows.first?.count ?? 5
        let pw = style.pixelWidth
        let ph = style.pixelHeight
        let s = style.shadow
        Canvas { ctx, _ in
            for pass in 0..<2 {
                let offset = pass == 0 ? s : 0
                let fill = pass == 0 ? PixelPalette.titleShadow : color
                for (y, row) in rows.enumerated() {
                    for (x, bit) in row.enumerated() where bit == "1" {
                        let rect = CGRect(x: CGFloat(x) * pw + offset, y: CGFloat(y) * ph + offset, width: pw, height: ph)
                        ctx.fill(Path(rect), with: .color(fill))
                    }
                }
            }
        }
        .frame(width: CGFloat(columns) * pw + s, height: 7 * ph + s)
    }
}

/// One letter of the wordmark in a chunky 5×5 block font: square tiles with
/// thin seams between them, trailed down-right by two thin outline "echoes"
/// of the letter's silhouette.
private struct BlockGlyph: View {
    let letter: Character
    var color: Color = .white

    /// Width of one tile. Sizes are multiples of ⅓ pt so tiles stay crisp on 3×.
    static let block: CGFloat = 8
    /// Height of one tile — taller than it is wide, so the letters stand tall.
    static let blockHeight: CGFloat = 32.0 / 3
    /// Offsets of the two echo outlines, and their line width.
    private static let echoOffsets: [CGFloat] = [2, 10.0 / 3]
    private static let echoWidth: CGFloat = 2.0 / 3
    /// How far each tile is inset from its cell, leaving a seam between tiles.
    private static let seam: CGFloat = 1.0 / 3
    static let letterSpacing: CGFloat = 2

    var body: some View {
        let rows = BlockFont.rows(for: letter)
        let columns = rows.first?.count ?? 5
        let cells = rows.map { $0.map { $0 == "1" } }
        let b = Self.block
        let h = Self.blockHeight
        let extra = (Self.echoOffsets.last ?? 0) + Self.echoWidth
        Canvas { ctx, _ in
            func filled(_ x: Int, _ y: Int) -> Bool {
                y >= 0 && y < cells.count && x >= 0 && x < cells[y].count && cells[y][x]
            }

            // The silhouette's outer edges: every tile side with no
            // neighbouring tile beyond it.
            var outline = Path()
            for y in cells.indices {
                for x in cells[y].indices where cells[y][x] {
                    let minX = CGFloat(x) * b, maxX = minX + b
                    let minY = CGFloat(y) * h, maxY = minY + h
                    if !filled(x, y - 1) { outline.move(to: CGPoint(x: minX, y: minY)); outline.addLine(to: CGPoint(x: maxX, y: minY)) }
                    if !filled(x, y + 1) { outline.move(to: CGPoint(x: minX, y: maxY)); outline.addLine(to: CGPoint(x: maxX, y: maxY)) }
                    if !filled(x - 1, y) { outline.move(to: CGPoint(x: minX, y: minY)); outline.addLine(to: CGPoint(x: minX, y: maxY)) }
                    if !filled(x + 1, y) { outline.move(to: CGPoint(x: maxX, y: minY)); outline.addLine(to: CGPoint(x: maxX, y: maxY)) }
                }
            }

            // Echoes first, so the tiles cover the parts that fall behind them.
            let style = StrokeStyle(lineWidth: Self.echoWidth, lineCap: .square)
            for offset in Self.echoOffsets {
                ctx.stroke(outline.offsetBy(dx: offset, dy: offset), with: .color(color.opacity(0.85)), style: style)
            }

            // A darker backing shows through the seams between tiles.
            for y in cells.indices {
                for x in cells[y].indices where cells[y][x] {
                    let cell = CGRect(x: CGFloat(x) * b, y: CGFloat(y) * h, width: b, height: h)
                    ctx.fill(Path(cell), with: .color(PixelPalette.titleShadow.opacity(0.35)))
                    ctx.fill(Path(cell.insetBy(dx: Self.seam, dy: Self.seam)), with: .color(color))
                }
            }
        }
        .frame(width: CGFloat(columns) * b + extra, height: CGFloat(cells.count) * h + extra)
    }
}

/// The wordmark's 5×5 block letters. Rounded corners are suggested by
/// dropping the corner tile, as in chunky arcade lettering.
private enum BlockFont {
    static func rows(for letter: Character) -> [String] {
        glyphs[letter] ?? Array(repeating: "00000", count: 5)
    }

    private static let glyphs: [Character: [String]] = [
        "A": ["01110", "10001", "11111", "10001", "10001"],
        "B": ["11110", "10001", "11110", "10001", "11110"],
        "E": ["11111", "10000", "11110", "10000", "11111"],
        "O": ["01110", "10001", "10001", "10001", "01110"],
        "R": ["11110", "10001", "11110", "10010", "10001"],
        "T": ["11111", "00100", "00100", "00100", "00100"],
        "U": ["10001", "10001", "10001", "10001", "01110"],
    ]
}

/// A tiny 7-row bitmap font holding just the characters the splash and the
/// Timber! game use.
/// Most letters are 5 columns wide; narrow ones are fewer.
enum PixelFont {
    static func rows(for letter: Character) -> [String] {
        glyphs[letter] ?? Array(repeating: "000", count: 7)
    }

    private static let glyphs: [Character: [String]] = [
        "C": ["01110", "10001", "10000", "10000", "10000", "10001", "01110"],
        "H": ["10001", "10001", "10001", "11111", "10001", "10001", "10001"],
        "M": ["10001", "11011", "10101", "10101", "10001", "10001", "10001"],
        "P": ["11110", "10001", "10001", "11110", "10000", "10000", "10000"],
        "S": ["01111", "10000", "10000", "01110", "00001", "00001", "11110"],
        "W": ["10001", "10001", "10001", "10101", "10101", "10101", "01010"],
        "X": ["10001", "10001", "01010", "00100", "01010", "10001", "10001"],
        "0": ["01110", "10001", "10011", "10101", "11001", "10001", "01110"],
        "5": ["11111", "10000", "11110", "00001", "00001", "10001", "01110"],
        "1": ["010", "110", "010", "010", "010", "010", "111"],
        "3": ["11110", "00001", "00001", "01110", "00001", "00001", "11110"],
        "9": ["01110", "10001", "10001", "01111", "00001", "00010", "01100"],
        "-": ["000", "000", "000", "111", "000", "000", "000"],
        " ": ["000", "000", "000", "000", "000", "000", "000"],
        "A": ["01110", "10001", "10001", "11111", "10001", "10001", "10001"],
        "B": ["11110", "10001", "10001", "11110", "10001", "10001", "11110"],
        "D": ["11110", "10001", "10001", "10001", "10001", "10001", "11110"],
        "E": ["11111", "10000", "10000", "11110", "10000", "10000", "11111"],
        "G": ["01110", "10001", "10000", "10111", "10001", "10001", "01111"],
        "I": ["111", "010", "010", "010", "010", "010", "111"],
        "L": ["10000", "10000", "10000", "10000", "10000", "10000", "11111"],
        "N": ["10001", "11001", "10101", "10011", "10001", "10001", "10001"],
        "O": ["01110", "10001", "10001", "10001", "10001", "10001", "01110"],
        "R": ["11110", "10001", "10001", "11110", "10100", "10010", "10001"],
        "T": ["11111", "00100", "00100", "00100", "00100", "00100", "00100"],
        "U": ["10001", "10001", "10001", "10001", "10001", "10001", "01110"],
        "F": ["11111", "10000", "10000", "11110", "10000", "10000", "10000"],
        "K": ["10001", "10010", "10100", "11000", "10100", "10010", "10001"],
        "Q": ["01110", "10001", "10001", "10001", "10101", "10010", "01101"],
        "Y": ["10001", "10001", "01010", "00100", "00100", "00100", "00100"],
        "2": ["01110", "10001", "00001", "00010", "00100", "01000", "11111"],
        "4": ["00010", "00110", "01010", "10010", "11111", "00010", "00010"],
        "6": ["00110", "01000", "10000", "11110", "10001", "10001", "01110"],
        "7": ["11111", "00001", "00010", "00100", "01000", "01000", "01000"],
        "8": ["01110", "10001", "10001", "01110", "10001", "10001", "01110"],
        "J": ["00111", "00010", "00010", "00010", "00010", "10010", "01100"],
        "V": ["10001", "10001", "10001", "10001", "10001", "01010", "00100"],
        "Z": ["11111", "00001", "00010", "00100", "01000", "10000", "11111"],
        "<": ["0001", "0010", "0100", "1000", "0100", "0010", "0001"],
        ">": ["1000", "0100", "0010", "0001", "0010", "0100", "1000"],
        "'": ["1", "1", "0", "0", "0", "0", "0"],
        "\"": ["101", "101", "000", "000", "000", "000", "000"],
        "?": ["01110", "10001", "00001", "00010", "00100", "00000", "00100"],
        "(": ["001", "010", "100", "100", "100", "010", "001"],
        ")": ["100", "010", "001", "001", "001", "010", "100"],
        // Lowercase, for the splash footer.
        "a": ["00000", "00000", "01110", "00001", "01111", "10001", "01111"],
        "e": ["00000", "00000", "01110", "10001", "11111", "10000", "01110"],
        "h": ["10000", "10000", "10110", "11001", "10001", "10001", "10001"],
        "i": ["010", "000", "110", "010", "010", "010", "111"],
        "k": ["10000", "10000", "10010", "10100", "11000", "10100", "10010"],
        "l": ["110", "010", "010", "010", "010", "010", "111"],
        "m": ["00000", "00000", "11010", "10101", "10101", "10101", "10101"],
        "n": ["00000", "00000", "10110", "11001", "10001", "10001", "10001"],
        "o": ["00000", "00000", "01110", "10001", "10001", "10001", "01110"],
        "p": ["00000", "11110", "10001", "10001", "11110", "10000", "10000"],
        "r": ["00000", "00000", "10110", "11001", "10000", "10000", "10000"],
        "t": ["01000", "01000", "11100", "01000", "01000", "01001", "00110"],
        "w": ["00000", "00000", "10001", "10001", "10101", "10101", "01010"],
        ".": ["0", "0", "0", "0", "0", "0", "1"],
        "!": ["1", "1", "1", "1", "1", "0", "1"],
    ]
}

// MARK: - Pixel scene

/// The full-screen pixel-art backdrop. The static scenery is drawn once; the
/// lights (stars, shore and water lights, shooting star, beacon) are drawn on
/// a separate layer that redraws every frame.
private struct PixelBayScene: View {
    let animated: Bool

    /// When the scene appeared, so timed effects (the shooting star) land
    /// inside the splash window.
    @State private var startDate = Date()

    var body: some View {
        GeometryReader { geo in
            let grid = PixelGrid(size: geo.size)
            ZStack {
                Canvas { ctx, _ in grid.drawScenery(in: ctx) }
                TimelineView(.animation(paused: !animated)) { context in
                    let time = animated ? context.date.timeIntervalSince(startDate) : 0
                    Canvas { ctx, _ in grid.drawLights(in: ctx, time: time, animated: animated) }
                }
            }
        }
    }
}

/// The scene's colors, in the warm dusk palette of a pixel-art sunset.
enum PixelPalette {
    /// Sky bands from the top of the screen down to the horizon.
    static let sky: [Color] = [
        0x120F33, 0x1D1747, 0x2B1F5C, 0x43296C, 0x633374,
        0x8B4373, 0xB5566B, 0xD8705F, 0xEE9160, 0xF7B477,
    ].map(rgb)

    static let mountainFar = rgb(0x4B3672)
    static let mountainNear = rgb(0x33264F)
    static let bridge = rgb(0xD4553C)
    static let water = rgb(0x251E48)
    static let waterLight = rgb(0x342A5E)
    static let waterGlow = rgb(0x6A3F6A)
    static let hill = rgb(0x1C3022)
    static let hillLight = rgb(0x2B4A31)
    static let hillDark = rgb(0x15251A)
    static let treeDark = rgb(0x13221A)
    static let stone = rgb(0xECE2C8)
    static let stoneShade = rgb(0xC4B597)
    static let stoneHighlight = rgb(0xF8F2E0)
    static let ledge = rgb(0xD8CBA9)
    static let opening = rgb(0x6E5C3C)
    static let slit = rgb(0x8F7F60)
    static let gold = rgb(0xD9B24A)
    static let clockFace = rgb(0xF3E9CC)
    static let clockHand = rgb(0x3A2E1E)
    static let roofLight = rgb(0x63B8A6)
    static let roofDark = rgb(0x3F8B80)
    static let roofLightBand = rgb(0x7FD0BC)
    static let roofDarkBand = rgb(0x34766C)
    static let stoneDeep = rgb(0xA4967A)
    static let openingDark = rgb(0x4A3D28)
    static let slitDark = rgb(0x6F6248)
    static let goldShade = rgb(0xA88A38)
    static let clockFaceShade = rgb(0xC9BEA0)
    static let starWarm = rgb(0xFFE6A8)
    static let lightYellow = rgb(0xFFD57A)
    static let lightOrange = rgb(0xF59A5A)
    /// Warning red (the game's low-energy bar).
    static let beacon = rgb(0xFF5A4A)
    /// The blinking light atop the Campanile.
    static let towerLightYellow = rgb(0xFFE14D)
    static let towerLightWhite = rgb(0xFFFBEA)
    static let loadingGreen = rgb(0x4CFF5A)
    static let titleShadow = rgb(0x0D0B24)

    nonisolated private static func rgb(_ hex: Int) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// Lays the scene out on a coarse grid of 4-point "pixels" and draws it. All
/// positions are in grid units and derived from the screen size, so the
/// scenery and the animated lights always line up.
private struct PixelGrid {
    static let pixel: CGFloat = 4

    let cols: Int
    let rows: Int
    /// The row where the sky meets the water.
    let horizon: Int
    /// The row where the water meets the hill.
    let waterEnd: Int
    /// The Campanile's center column (its front corner, seen corner-on), the
    /// bottom of its shaft, and the top of its shaft (just under the roof).
    let towerX: Int
    let towerBase: Int
    let towerTop: Int

    private let roofHeight = 16
    /// Each of the tower's two visible faces is this many pixels wide.
    private static let faceWidth = 10

    init(size: CGSize) {
        cols = max(Int((size.width / Self.pixel).rounded(.up)), 1)
        rows = max(Int((size.height / Self.pixel).rounded(.up)), 1)
        horizon = Int(Double(rows) * 0.70)
        waterEnd = horizon + max(Int(Double(rows) * 0.075), 6)
        towerX = Int(Double(cols) * 0.74)
        // Sit the tower on the lowest ground under its footprint, so neither
        // edge floats above the hill.
        let footprint = (towerX - Self.faceWidth - 1)...(towerX + Self.faceWidth)
        towerBase = footprint.map { [cols, waterEnd, towerX] in
            Self.hillTop(at: $0, cols: cols, waterEnd: waterEnd, towerX: towerX)
        }.max().map { $0 + 1 } ?? waterEnd
        towerTop = towerBase - Int(Double(rows) * 0.27)
    }

    /// The beacon at the very tip of the Campanile's spire (two pixels wide,
    /// starting at `x`).
    private var beacon: (x: Int, y: Int) { (towerX - 1, towerTop - roofHeight - 5) }

    // MARK: Shapes

    /// The top of the hill at a column: gently rolling, rising toward the
    /// Campanile.
    private static func hillTop(at x: Int, cols: Int, waterEnd: Int, towerX: Int) -> Int {
        let xd = Double(x)
        let spread = Double(cols) * 0.18
        let bump = 5 * exp(-pow((xd - Double(towerX)) / spread, 2))
        let roll = 1.5 + 1.5 * sin(xd * 0.07) + 1.2 * sin(xd * 0.19 + 0.5)
        return waterEnd + 2 - Int(roll + bump)
    }

    private func hillTop(at x: Int) -> Int {
        Self.hillTop(at: x, cols: cols, waterEnd: waterEnd, towerX: towerX)
    }

    private func farMountainTop(at x: Int) -> Int {
        let xd = Double(x)
        let height = 4 + 1.5 * sin(xd * 0.05) + 1 * sin(xd * 0.13 + 1) + 0.5 * sin(xd * 0.31)
        return horizon - max(Int(height), 1)
    }

    private func nearMountainTop(at x: Int) -> Int {
        let xd = Double(x)
        let height = 2 + 0.8 * sin(xd * 0.09 + 2) + 0.5 * sin(xd * 0.23)
        return horizon - max(Int(height), 0)
    }

    /// Whether a column is covered by the Campanile, so lights skip it.
    private func isTowerColumn(_ x: Int) -> Bool {
        x >= towerX - Self.faceWidth - 2 && x <= towerX + Self.faceWidth + 1
    }

    // MARK: Drawing helpers

    private func fill(_ ctx: GraphicsContext, _ x: Int, _ y: Int, w: Int = 1, h: Int = 1, color: Color) {
        guard w > 0, h > 0 else { return }
        let p = Self.pixel
        let rect = CGRect(x: CGFloat(x) * p, y: CGFloat(y) * p, width: CGFloat(w) * p, height: CGFloat(h) * p)
        ctx.fill(Path(rect), with: .color(color))
    }

    /// A 4×4 ordered-dither matrix, used to blend neighbouring sky bands the
    /// way pixel art does instead of with a smooth gradient.
    private static let bayer: [[Double]] = [
        [0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5],
    ].map { $0.map { ($0 + 0.5) / 16 } }

    /// Deterministic pseudo-random value in 0..<1, so the scattered details
    /// (stars, lights, hill texture) land in the same places every frame.
    private static func noise(_ i: Int, _ salt: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: (i &* 73_856_093) ^ (salt &* 19_349_663))
        x ^= x >> 33
        x &*= 0xFF51AFD7ED558CCD
        x ^= x >> 33
        x &*= 0xC4CEB9FE1A85EC53
        x ^= x >> 33
        return Double(x % 10_000) / 10_000
    }

    // MARK: Scenery

    func drawScenery(in ctx: GraphicsContext) {
        drawSky(ctx)
        drawMountains(ctx)
        drawWater(ctx)
        drawBridge(ctx)
        drawHill(ctx)
        drawCampanile(ctx)
    }

    /// Dithered sunset bands, merged into horizontal runs to keep the number
    /// of fills down.
    private func drawSky(_ ctx: GraphicsContext) {
        let stops = PixelPalette.sky
        for y in 0..<horizon {
            let position = Double(y) / Double(max(horizon - 1, 1)) * Double(stops.count - 1)
            let base = min(Int(position), stops.count - 1)
            let next = min(base + 1, stops.count - 1)
            let blend = position - Double(base)

            var runStart = 0
            var runIndex = -1
            for x in 0...cols {
                let index = x == cols ? -2 : (Self.bayer[y % 4][x % 4] < blend ? next : base)
                if index != runIndex {
                    if runIndex >= 0 {
                        fill(ctx, runStart, y, w: x - runStart, color: stops[runIndex])
                    }
                    runStart = x
                    runIndex = index
                }
            }
        }
    }

    private func drawMountains(_ ctx: GraphicsContext) {
        for x in 0..<cols {
            let far = farMountainTop(at: x)
            fill(ctx, x, far, h: horizon - far, color: PixelPalette.mountainFar)
            let near = nearMountainTop(at: x)
            fill(ctx, x, near, h: horizon - near, color: PixelPalette.mountainNear)
        }
    }

    /// The bay: a warm reflected glow at the horizon, then dark water with
    /// faint ripple dashes.
    private func drawWater(_ ctx: GraphicsContext) {
        // Runs a few rows past `waterEnd`, under the hill, so the hill's
        // lowest dips never leave an unpainted gap.
        fill(ctx, 0, horizon, w: cols, h: waterEnd - horizon + 4, color: PixelPalette.water)
        fill(ctx, 0, horizon, w: cols, color: PixelPalette.waterGlow)
        for y in horizon..<waterEnd where (y - horizon) % 3 == 2 {
            for x in stride(from: (y * 5) % 7, to: cols, by: 7) {
                fill(ctx, x, y, w: 3, color: PixelPalette.waterLight)
            }
        }
    }

    /// The Golden Gate low on the horizon: two short towers, a shallow main
    /// cable with suspenders, and a long flat deck.
    private func drawBridge(_ ctx: GraphicsContext) {
        let x0 = Int(Double(cols) * 0.06)
        let x1 = Int(Double(cols) * 0.56)
        let deck = horizon - 2
        let top = deck - 6
        let tower1 = x0 + (x1 - x0) * 22 / 100
        let tower2 = x0 + (x1 - x0) * 78 / 100
        let color = PixelPalette.bridge

        for x in x0...x1 {
            let cable: Int
            if x < tower1 {
                cable = top + (deck - top) * (tower1 - x) / max(tower1 - x0, 1)
            } else if x > tower2 {
                cable = top + (deck - top) * (x - tower2) / max(x1 - tower2, 1)
            } else {
                let mid = Double(tower1 + tower2) / 2
                let half = max(Double(tower2 - tower1) / 2, 1)
                let u = (Double(x) - mid) / half
                cable = top + Int(4.5 * (1 - u * u))
            }
            fill(ctx, x, cable, color: color)
            if x > tower1, x < tower2, x % 2 == 0, cable < deck - 1 {
                fill(ctx, x, cable + 1, h: deck - cable - 1, color: color.opacity(0.45))
            }
        }
        fill(ctx, x0, deck, w: x1 - x0 + 1, color: color)

        for tower in [tower1, tower2] {
            fill(ctx, tower, top - 1, h: deck - top + 4, color: color)
            fill(ctx, tower - 1, top + 1, w: 3, color: color)
            fill(ctx, tower - 1, top + 4, w: 3, color: color)
        }
    }

    /// The rolling green hill in the foreground, with a lit top edge, a
    /// scattering of darker pixels for texture, and a dithered fade to darker
    /// green toward the bottom of the screen. A few trees dot the ridge.
    private func drawHill(_ ctx: GraphicsContext) {
        let depth = Double(max(rows - waterEnd, 1))
        for x in 0..<cols {
            let top = hillTop(at: x)
            fill(ctx, x, top, h: rows - top, color: PixelPalette.hill)
            fill(ctx, x, top, color: PixelPalette.hillLight)
            for y in (top + 2)..<max(rows, top + 2) {
                let shade = Double(y - waterEnd) / depth * 0.9
                if Self.bayer[y % 4][x % 4] < shade || Self.noise(x * 1_000 + y, 7) < 0.06 {
                    fill(ctx, x, y, color: PixelPalette.hillDark)
                }
            }
        }

        for tree in trees {
            drawTree(ctx, x: tree.x, ground: hillTop(at: tree.x), size: tree.size)
        }
    }

    /// The pines dotting the ridge (center column and size), kept clear of
    /// the Campanile.
    private var trees: [(x: Int, size: Int)] {
        (0..<7).compactMap { i in
            let x = Int(Self.noise(i, 31) * Double(max(cols - 4, 1))) + 2
            guard abs(x - towerX) > Self.faceWidth + 5 else { return nil }
            return (x, 2 + Int(Self.noise(i, 32) * 2))
        }
    }

    /// Whether a column is covered by a tree, so the water lights skip it.
    private func isTreeColumn(_ x: Int) -> Bool {
        trees.contains { abs(x - $0.x) <= $0.size }
    }

    /// A small stepped pine standing on the ground at the given column.
    private func drawTree(_ ctx: GraphicsContext, x: Int, ground: Int, size: Int) {
        fill(ctx, x, ground - 2, h: 2, color: PixelPalette.hillDark)
        for level in 0..<(size * 2) {
            let half = size - level / 2
            fill(ctx, x - half, ground - 3 - level, w: half * 2 + 1, color: PixelPalette.treeDark)
            fill(ctx, x - half, ground - 3 - level, color: PixelPalette.hillLight)
        }
    }

    /// The Campanile, seen corner-on so two faces show: the left face catches
    /// the sunset light and the right falls into shade, which gives the tower
    /// depth while keeping it symmetrical. Each face carries matching belfry
    /// arched openings (three per face), a clock and a window slit; protruding ledges cast a row of
    /// shadow beneath them, the teal pyramid roof is lit to match, and the
    /// tower throws a short shadow across the hill.
    private func drawCampanile(_ ctx: GraphicsContext) {
        let face = Self.faceWidth
        let left = towerX - face   // first column of the lit face
        let right = towerX         // first column of the shaded face
        let height = towerBase - towerTop

        /// Draws a feature at the same offset on both faces, in each face's tone.
        func onBothFaces(_ dx: Int, _ y: Int, w: Int = 1, h: Int = 1, lit: Color, shaded: Color) {
            fill(ctx, left + dx, y, w: w, h: h, color: lit)
            fill(ctx, right + dx, y, w: w, h: h, color: shaded)
        }

        /// A ledge protruding one pixel past each face, with a shadow row
        /// beneath it.
        func ledge(at y: Int) {
            fill(ctx, left - 1, y, w: face + 1, color: PixelPalette.ledge)
            fill(ctx, right, y, w: face + 1, color: PixelPalette.stoneShade)
            onBothFaces(0, y + 1, w: face, lit: PixelPalette.stoneShade, shaded: PixelPalette.stoneDeep)
        }

        // Shaft: the front corner catches the light; the outer edges fall off.
        fill(ctx, left, towerTop, w: face, h: height, color: PixelPalette.stone)
        fill(ctx, right, towerTop, w: face, h: height, color: PixelPalette.stoneShade)
        fill(ctx, right - 1, towerTop, h: height, color: PixelPalette.stoneHighlight)
        fill(ctx, left, towerTop, h: height, color: PixelPalette.stoneShade)
        fill(ctx, right + face - 1, towerTop, h: height, color: PixelPalette.stoneDeep)

        // Cornice.
        ledge(at: towerTop)

        // Belfry: three tall openings per face, each 2px wide with a rounded
        // top. The cap is a circle spanning the opening's width whose upper
        // half fills the top row, so the arch reads as oval rather than square
        // at this resolution.
        let p = Self.pixel
        for dx in [1, 4, 7] {
            let openings: [(x: Int, color: Color)] = [
                (left + dx, PixelPalette.opening), (right + dx, PixelPalette.openingDark),
            ]
            for (x, color) in openings {
                let cap = CGRect(x: CGFloat(x) * p, y: CGFloat(towerTop + 3) * p, width: 2 * p, height: 2 * p)
                ctx.fill(Path(ellipseIn: cap), with: .color(color))
                fill(ctx, x, towerTop + 4, w: 2, h: 9, color: color)
            }
        }
        ledge(at: towerTop + 14)

        // Clock faces.
        onBothFaces(2, towerTop + 18, w: 6, h: 6, lit: PixelPalette.gold, shaded: PixelPalette.goldShade)
        onBothFaces(3, towerTop + 19, w: 4, h: 4, lit: PixelPalette.clockFace, shaded: PixelPalette.clockFaceShade)
        onBothFaces(4, towerTop + 19, h: 3, lit: PixelPalette.clockHand, shaded: PixelPalette.clockHand)
        onBothFaces(5, towerTop + 21, lit: PixelPalette.clockHand, shaded: PixelPalette.clockHand)

        // A thin dashed window slit down the middle of each face, centered
        // under the clock: one scene pixel wide, straddling the face's
        // center line, in dashes of `dash` pixels with `gap`-pixel breaks.
        let slitTop = towerTop + 28
        let slitBottom = towerBase - 6
        let dash = 3, gap = 2
        for y in stride(from: slitTop, to: slitBottom, by: dash + gap) {
            let length = CGFloat(min(dash, slitBottom - y))
            for (faceLeft, color) in [(left, PixelPalette.slit), (right, PixelPalette.slitDark)] {
                let rect = CGRect(x: (CGFloat(faceLeft) + 4.5) * p, y: CGFloat(y) * p,
                                  width: p, height: length * p)
                ctx.fill(Path(rect), with: .color(color))
            }
        }

        // Plinth.
        let plinth = towerBase - 4
        fill(ctx, left - 1, plinth, w: face + 1, h: 4, color: PixelPalette.stone)
        fill(ctx, right, plinth, w: face + 1, h: 4, color: PixelPalette.stoneShade)
        fill(ctx, left - 1, plinth, w: face + 1, color: PixelPalette.ledge)
        fill(ctx, right - 1, plinth, h: 4, color: PixelPalette.stoneHighlight)

        // Pyramid roof over the cornice, its two facets lit like the faces
        // below, with a lighter band every few rows for the tiles.
        for i in 0..<roofHeight {
            let span = Double(roofHeight - i) / Double(roofHeight) * Double(face + 1)
            let half = max(Int(span.rounded()), 1)
            let y = towerTop - 1 - i
            let band = i % 3 == 2
            fill(ctx, towerX - half, y, w: half, color: band ? PixelPalette.roofLightBand : PixelPalette.roofLight)
            fill(ctx, towerX, y, w: half, color: band ? PixelPalette.roofDarkBand : PixelPalette.roofDark)
        }

        // Spire.
        let spireTop = towerTop - roofHeight - 4
        fill(ctx, towerX - 1, spireTop, h: 4, color: PixelPalette.gold)
        fill(ctx, towerX, spireTop, h: 4, color: PixelPalette.goldShade)

        // Cast shadow, dithered and fading away from the tower.
        for x in (right + face + 1)...(right + face + 8) where x < cols {
            let ground = hillTop(at: x)
            let strength = 0.55 - Double(x - right - face) * 0.06
            for y in ground...(ground + 2) where Self.bayer[y % 4][x % 4] < strength {
                fill(ctx, x, y, color: PixelPalette.hillDark)
            }
        }
    }

    // MARK: Lights

    func drawLights(in ctx: GraphicsContext, time t: Double, animated: Bool) {
        drawStars(ctx, t)
        if animated { drawShootingStar(ctx, t) }
        drawShoreLights(ctx, t)
        drawWaterLights(ctx, t)
        drawBeacon(ctx, t)
    }

    /// Twinkling stars, fading toward the glow of the horizon. A few bigger
    /// ones get a cross-shaped sparkle.
    private func drawStars(_ ctx: GraphicsContext, _ t: Double) {
        let count = cols * horizon / 120
        for i in 0..<count {
            let x = Int(Self.noise(i, 1) * Double(cols))
            let y = Int(Self.noise(i, 2) * Double(horizon) * 0.75)
            let speed = 1.5 + 3 * Self.noise(i, 3)
            let phase = Self.noise(i, 4) * 2 * .pi
            let twinkle = 0.5 + 0.5 * sin(t * speed + phase)
            let fade = 1 - Double(y) / Double(max(horizon, 1)) * 0.6
            let alpha = (0.25 + 0.75 * twinkle) * fade
            let color = Self.noise(i, 5) < 0.2 ? PixelPalette.starWarm : .white

            fill(ctx, x, y, color: color.opacity(alpha))
            if Self.noise(i, 6) < 0.12 {
                let arm = color.opacity(alpha * 0.5)
                fill(ctx, x - 1, y, color: arm)
                fill(ctx, x + 1, y, color: arm)
                fill(ctx, x, y - 1, color: arm)
                fill(ctx, x, y + 1, color: arm)
            }
        }
    }

    /// A shooting star streaking down-left across the upper sky, shortly after
    /// launch and then every few seconds.
    private func drawShootingStar(_ ctx: GraphicsContext, _ t: Double) {
        guard t > 0.5 else { return }
        let cycle = (t - 0.5).truncatingRemainder(dividingBy: 4.5)
        guard cycle < 0.7 else { return }
        let progress = cycle / 0.7
        let headX = Int(Double(cols) * (0.95 - 0.6 * progress))
        let headY = Int(Double(rows) * (0.05 + 0.12 * progress))
        let strength = 1 - progress * 0.4
        for k in 0..<10 {
            let alpha = (1 - Double(k) / 10) * strength
            fill(ctx, headX + k * 2, headY - k, w: 2, color: Color.white.opacity(alpha))
        }
    }

    /// Flickering lights along the far shore.
    private func drawShoreLights(_ ctx: GraphicsContext, _ t: Double) {
        for i in 0..<(cols / 3) {
            let x = Int(Self.noise(i, 11) * Double(cols))
            guard !isTowerColumn(x) else { continue }
            let y = horizon - 1 - Int(Self.noise(i, 12) * 3)
            let flicker = 0.6 + 0.4 * sin(t * (2 + 4 * Self.noise(i, 13)) + Self.noise(i, 14) * 2 * .pi)
            let color = Self.noise(i, 15) < 0.5 ? PixelPalette.lightYellow : PixelPalette.lightOrange
            fill(ctx, x, y, color: color.opacity(flicker))
        }
    }

    /// Reflections of the shore lights, shimmering side to side on the water.
    private func drawWaterLights(_ ctx: GraphicsContext, _ t: Double) {
        let depth = max(waterEnd - horizon - 2, 1)
        for i in 0..<(cols / 4) {
            let y = horizon + 1 + Int(Self.noise(i, 21) * Double(depth))
            let drift = Int((2 * sin(t * 1.3 + Self.noise(i, 23) * 2 * .pi)).rounded())
            let x = Int(Self.noise(i, 22) * Double(cols)) + drift
            let width = 2 + Int(Self.noise(i, 24) * 3)
            guard !isTowerColumn(x), y < hillTop(at: x), y < hillTop(at: x + width - 1),
                  !(x..<(x + width)).contains(where: isTreeColumn) else { continue }
            let alpha = 0.35 + 0.45 * (0.5 + 0.5 * sin(t * 3 + Self.noise(i, 25) * 2 * .pi))
            
            fill(ctx, x, y, w: width, color: PixelPalette.lightOrange.opacity(alpha))
        }
    }

    /// The light atop the spire: blinks yellow, then white, then dims, with
    /// a soft halo in whichever color is lit.
    private func drawBeacon(_ ctx: GraphicsContext, _ t: Double) {
        let (x, y) = beacon
        let step = Int(t * 3) % 3
        guard step < 2 else {
            fill(ctx, x, y, w: 2, color: PixelPalette.towerLightYellow.opacity(0.3))
            return
        }
        let color = step == 0 ? PixelPalette.towerLightYellow : PixelPalette.towerLightWhite
        fill(ctx, x, y, w: 2, color: color)
        let halo = color.opacity(0.35)
        fill(ctx, x - 1, y, color: halo)
        fill(ctx, x + 2, y, color: halo)
        fill(ctx, x, y - 1, w: 2, color: halo)
        fill(ctx, x, y + 1, w: 2, color: halo)
    }
}

#Preview {
    ContentView()
}
#Preview("Splash") {
    SplashView()
}

