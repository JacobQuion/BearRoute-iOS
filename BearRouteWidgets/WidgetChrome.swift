//
//  WidgetChrome.swift
//  BearRouteWidgets
//
//  The shared look for every widget: the splash screen's pixel-art Bay at
//  dusk as the backdrop, dimmed so text reads over it, with faint CRT
//  scanlines on top.
//

import SwiftUI
import WidgetKit

/// The dusk Bay scene, drawn still (no twinkling — widgets don't animate),
/// darkened toward the top so the widget's text sits on a calm sky.
struct PixelSceneBackground: View {
    /// How much the scene is darkened under the text; 0 shows it untouched.
    var dimming: Double = 0.55

    /// The scene's tower and roof are a fixed number of pixels, sized for the
    /// full-screen splash. Drawing it at twice the widget's size and scaling
    /// down keeps the splash's proportions, with finer 2-pt pixels.
    private static let scale: CGFloat = 0.5

    var body: some View {
        GeometryReader { geo in
            let grid = PixelGrid(size: CGSize(width: geo.size.width / Self.scale,
                                              height: geo.size.height / Self.scale))
            ZStack {
                Canvas { ctx, _ in
                    ctx.scaleBy(x: Self.scale, y: Self.scale)
                    grid.drawScenery(in: ctx)
                    grid.drawLights(in: ctx, time: 0, animated: false)
                }
                LinearGradient(
                    colors: [PixelPalette.titleShadow.opacity(dimming + 0.3),
                             PixelPalette.titleShadow.opacity(dimming)],
                    startPoint: .top, endPoint: .bottom
                )
                Canvas { ctx, size in
                    var lines = Path()
                    for y in stride(from: CGFloat(3), to: size.height, by: 4) {
                        lines.addRect(CGRect(x: 0, y: y, width: size.width, height: 1))
                    }
                    ctx.fill(lines, with: .color(.black.opacity(0.14)))
                }
            }
        }
    }
}

/// Retro type for the widgets' data lines — a bold monospaced face that sits
/// comfortably beside the bitmap headings.
extension Font {
    static func pixelMono(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

/// A small square status light, like a pixel LED: green when open, red when not.
struct PixelLED: View {
    let isOn: Bool

    var body: some View {
        Rectangle()
            .fill(isOn ? PixelPalette.loadingGreen : PixelPalette.beacon)
            .frame(width: 6, height: 6)
            // A hard drop shadow, matching the pixel font's.
            .background(
                Rectangle()
                    .fill(PixelPalette.titleShadow)
                    .offset(x: 1, y: 1)
            )
    }
}

/// A widget's title bar: a pixel-font heading with an optional right-hand note.
struct PixelHeader: View {
    let title: String
    var trailing: String? = nil
    /// `.condensed` for long titles in a small widget.
    var style: PixelTextStyle = .caption

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            PixelText(text: title.uppercased(), color: .white, style: style)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing)
                    .font(.pixelMono(9))
                    .foregroundStyle(PixelPalette.starWarm)
                    .lineLimit(1)
            }
        }
    }
}

/// Shown when a fetch failed and there's nothing cached to fall back on.
struct PixelOfflineNote: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PixelText(text: "NO SIGNAL", color: PixelPalette.beacon, style: .caption)
            Text("Open Bear Route to retry")
                .font(.pixelMono(9, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
        }
    }
}

extension PixelTextStyle {
    /// The caption's height with narrower letters, so a long title fits a
    /// small widget. Still multiples of ⅓ pt, so the pixels stay crisp.
    static let condensed = PixelTextStyle(pixelWidth: 4.0 / 3, pixelHeight: 5.0 / 3, shadow: 1)
}
