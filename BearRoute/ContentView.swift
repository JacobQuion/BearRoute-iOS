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
                    withAnimation(.easeOut(duration: 0.2)) { showingSplash = false }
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
                withAnimation(.easeInOut(duration: 0.525)) {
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
                        reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.6)
                            .delay(Double(firstLetterIndex + index) * 0.03),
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
    private static let leadIn = 0.0
    /// How long each status line stays up. Kept brief so the splash is a
    /// quick flourish rather than a wait — the data loads in the background.
    private static let lineDuration = 0.3
    /// The part of each line's time spent filling; the rest is the hold.
    private static let fillFraction = 0.55

    /// When the bar is full and the final line appears.
    private static let finishTime = leadIn + lineDuration * Double(lines.count)
    /// How long "SUMMONING OSKI..." stays up before the splash is dismissed.
    private static let finalHold = 0.2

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

#Preview {
    ContentView()
}
#Preview("Splash") {
    SplashView()
}

