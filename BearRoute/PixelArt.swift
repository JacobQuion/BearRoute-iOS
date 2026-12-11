//
//  PixelArt.swift
//  Bear Route
//
//  The pixel-art building blocks behind the splash screen, the Timber! game,
//  and the home-screen widgets: the dusk Bay scene, its palette, the bitmap
//  fonts, and the CRT overlay. Shared with the widget extension, so keep it
//  free of app-only types.
//

import SwiftUI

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
struct BlockGlyph: View {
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
enum BlockFont {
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
        "c": ["00000", "00000", "01110", "10000", "10000", "10001", "01110"],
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
struct PixelBayScene: View {
    let animated: Bool
    /// The Campanile's shaft height as a fraction of the scene's height.
    /// Short scenes (the share ticket) raise it so the tower still stands tall.
    var towerHeight: Double = PixelGrid.defaultTowerHeight

    /// When the scene appeared, so timed effects (the shooting star) land
    /// inside the splash window.
    @State private var startDate = Date()

    var body: some View {
        GeometryReader { geo in
            let grid = PixelGrid(size: geo.size, towerHeight: towerHeight)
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
struct PixelGrid {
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

    /// The shaft's usual height, as a fraction of the scene's height.
    static let defaultTowerHeight = 0.27

    init(size: CGSize, towerHeight: Double = defaultTowerHeight) {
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
        towerTop = towerBase - Int(Double(rows) * towerHeight)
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
