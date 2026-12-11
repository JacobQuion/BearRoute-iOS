//
//  PostcardView.swift
//  Bear Route
//
//  A shareable pop-up card: the pixel-art Campanile scene with a glowing haze
//  border and an App Store QR code (the same link as the printable flyer on
//  the Bear Route website) set over the Golden Gate, so a friend can scan it.
//

import SwiftUI
import CoreImage.CIFilterBuiltins
import MessageUI
import UniformTypeIdentifiers

/// The app's App Store listing, as linked from the website's flyer.
enum AppStoreLink {
    static let string = "https://apps.apple.com/app/id6798888577"
    static let url = URL(string: string)
}

// MARK: - Haze

/// The app's accent glow (blue → violet → pink → orange, as in the tab bar's
/// status line), slowly drifting: the colors cycle through each other while
/// the gradient's direction turns, so the fill never sits still. Holds still
/// with Reduce Motion on.
struct HazeGradient: View {
    /// Seconds for the gradient's direction to make one full turn.
    var rotationPeriod: Double = 14
    /// Seconds for the colors to cycle once all the way around.
    var colorPeriod: Double = 20

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let palette: [Color] = [
        Color(red: 0.31, green: 0.66, blue: 1.0),
        Color(red: 0.71, green: 0.49, blue: 1.0),
        Color(red: 1.0, green: 0.44, blue: 0.71),
        Color(red: 1.0, green: 0.60, blue: 0.30),
    ]

    var body: some View {
        // A slow drift doesn't need every frame.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            let angle = t / rotationPeriod * 2 * .pi
            let phase = t / colorPeriod * Double(Self.palette.count)
            let dx = 0.5 * cos(angle), dy = 0.5 * sin(angle)
            LinearGradient(
                colors: (0..<3).map { Self.color(at: phase + Double($0)) },
                startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
                endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy)
            )
        }
    }

    /// The palette color at a fractional, wrapping position, blended between
    /// its two neighbors.
    private static func color(at position: Double) -> Color {
        let count = palette.count
        let wrapped = position.truncatingRemainder(dividingBy: Double(count))
        let base = Int(wrapped)
        let next = (base + 1) % count
        return palette[base].mix(with: palette[next], by: wrapped - Double(base))
    }
}

// MARK: - QR code

/// A crisp, black-on-white QR code for a string.
struct QRCodeImage: View {
    let text: String

    var body: some View {
        if let image = Self.render(text) {
            Image(uiImage: image)
                // Nearest-neighbor scaling keeps the modules sharp.
                .interpolation(.none)
                .resizable()
                .scaledToFit()
        }
    }

    /// Renders the code at one point per module; the view scales it up.
    private static func render(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let cgImage = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

// MARK: - Pop-up

/// The share pop-up. Present it with a full-screen cover whose own slide
/// animation is disabled: the dimmed backdrop fades in and the card springs
/// up into place. Return Home closes it.
struct PostcardView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Drives the entrance and exit animations.
    @State private var shown = false

    /// The Messages composer, opened automatically over the card. Cancel it
    /// to just show the card in person.
    @State private var showingMessages = false
    @State private var cardImage: Data?

    /// The system share sheet, used instead of Messages on devices that
    /// can't text.
    @State private var showingShareSheet = false

    /// The space available, so the card can shrink to fit small screens.
    @State private var available: CGSize = .zero

    private static let cardSize = CGSize(width: 380, height: 570)
    private static let buttonHeight: CGFloat = 48
    private static let buttonGap: CGFloat = 10
    /// The card plus the button row beneath it.
    private static var contentHeight: CGFloat { cardSize.height + buttonGap + buttonHeight }

    private var fitScale: CGFloat {
        guard available.height > 0 else { return 1 }
        return min(1, available.height / Self.contentHeight, available.width / Self.cardSize.width)
    }

    var body: some View {
        ZStack {
            // Only Return Home closes the card, so it can be held up to show
            // someone without a stray tap dismissing it.
            Color.black
                .opacity(shown ? 0.7 : 0)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            // Measures the space the card and buttons have to fit in.
            Color.clear
                .padding(10)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { available = $0 }
                .allowsHitTesting(false)

            VStack(spacing: Self.buttonGap) {
                card
                buttons
            }
            .scaleEffect(shown ? 1 : 0.85)
            .offset(y: shown ? 0 : 50)
            .opacity(shown ? 1 : 0)
            .scaleEffect(fitScale)
        }
        .accessibilityAction(.escape, close)
        .presentationBackground(.clear)
        .onAppear {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) {
                shown = true
            }
        }
        .task {
            // Devices that can't text (or the Simulator) just show the card.
            guard MFMessageComposeViewController.canSendText() else { return }
            cardImage = Self.cardImageData()
            // Let the card land before Messages slides up over it.
            try? await Task.sleep(for: .milliseconds(450))
            showingMessages = true
        }
        .sheet(isPresented: $showingMessages) {
            MessageComposer(body: Self.messageBody, imageData: cardImage) {
                showingMessages = false
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showingShareSheet) {
            CardShareSheet(items: shareItems)
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
        }
    }

    // MARK: Buttons

    /// Share on the left, Return Home on the right, in the Timber game's
    /// chunky pixel style, together as wide as the card.
    private var buttons: some View {
        HStack(spacing: 10) {
            PixelIconButton(title: "SHARE", icon: PixelIcon.people, action: shareWithContacts)
            PixelButton(title: "RETURN HOME", action: close)
        }
        .frame(width: Self.cardSize.width, height: Self.buttonHeight)
    }

    /// Opens Messages with the link and card attached, or the share sheet
    /// where texting isn't available.
    private func shareWithContacts() {
        if cardImage == nil { cardImage = Self.cardImageData() }
        if MFMessageComposeViewController.canSendText() {
            showingMessages = true
        } else {
            showingShareSheet = true
        }
    }

    /// The message text plus the card image, for the share sheet.
    private var shareItems: [Any] {
        var items: [Any] = [Self.messageBody]
        if let cardImage, let image = UIImage(data: cardImage) { items.append(image) }
        return items
    }

    private func close() {
        withAnimation(.easeIn(duration: 0.18)) {
            shown = false
        } completion: {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { dismiss() }
        }
    }

    // MARK: Card

    /// The card on screen: the art, edged in a soft haze halo and a shadow.
    private var card: some View {
        PostcardCard(size: Self.cardSize, animated: !reduceMotion)
            .background {
                HazeGradient()
                    .mask(Rectangle().stroke(lineWidth: 10))
                    .blur(radius: 14)
                    .opacity(0.9)
            }
            .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Bear Route. QR code to download Bear Route on the App Store.")
    }

    // MARK: Messages

    /// What the text message says.
    private static let messageBody = "Check out Bear Route: dining menus, library hours, gym crowds and campus events, all in one app. \(AppStoreLink.string)"

    /// The card as a PNG, attached to the message so the friend gets the art
    /// too. Rendered still (no animation, no halo, which would be clipped).
    @MainActor
    private static func cardImageData() -> Data? {
        let renderer = ImageRenderer(content: PostcardCard(size: cardSize, animated: false))
        renderer.scale = 3
        return renderer.uiImage?.pngData()
    }
}

/// The card's art: the Campanile at dusk standing tall on the right, the
/// wordmark up top on the left, and the QR code over the Golden Gate, edged
/// in a crisp haze border. Shared by the pop-up and the image attached to the
/// message.
struct PostcardCard: View {
    let size: CGSize
    let animated: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            PixelBayScene(animated: animated, towerHeight: 0.52)
            CRTOverlay()

            // Lowered to sit level with the tower's roof and belfry, and
            // nudged in from the edge.
            wordmark
                .padding(.leading, 34)
                .padding(.top, 70)

            // Centered on the bridge, which spans 6–56% of the width and
            // sits just above the horizon at 70% of the height.
            qrCode
                .position(x: size.width * 0.31, y: size.height * 0.70 - 10)

            // The splash screen's caption, centered along the bottom.
            PixelText(text: "Sather Tower (1913)", color: .white.opacity(0.8), style: .footer)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 22)
                .accessibilityHidden(true)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .overlay {
            HazeGradient()
                .mask(Rectangle().stroke(lineWidth: 3))
        }
    }

    /// "BEAR" over "ROUTE" in the splash screen's block font, shrunk to fit.
    private var wordmark: some View {
        let scale: CGFloat = 0.62
        return VStack(alignment: .leading, spacing: 12) {
            blockWord("BEAR")
            blockWord("ROUTE")
        }
        .scaleEffect(scale, anchor: .topLeading)
        // scaleEffect doesn't change layout size, so reserve the scaled size.
        .frame(width: 236 * scale, height: 128 * scale, alignment: .topLeading)
    }

    private func blockWord(_ word: String) -> some View {
        HStack(spacing: BlockGlyph.letterSpacing) {
            ForEach(Array(word.enumerated()), id: \.offset) { _, letter in
                BlockGlyph(letter: letter)
            }
        }
        .fixedSize()
    }

    /// The code on a square white tile — just enough white margin for
    /// cameras to read it — with a hard, offset pixel shadow like the pixel
    /// font's, instead of a soft blur.
    private var qrCode: some View {
        QRCodeImage(text: AppStoreLink.string)
            .frame(width: 112, height: 112)
            .padding(6)
            .background(Color.white)
            .background(
                PixelPalette.titleShadow
                    .offset(x: 4, y: 4)
            )
            // The caption hangs below as an overlay, so the code itself stays
            // centered on the bridge.
            .overlay(alignment: .bottom) {
                PixelText(text: "iOS QR Scan", color: .white, style: .caption)
                    .fixedSize()
                    .offset(y: 28)
            }
    }
}

/// A tiny bitmap icon drawn like the pixel font: square pixels with a hard
/// drop shadow.
struct PixelIcon: View {
    let rows: [String]
    var color: Color = .white
    var style: PixelTextStyle = .caption

    /// Two people side by side: heads over shoulders.
    static let people = [
        "00100000100",
        "01110001110",
        "00100000100",
        "00000000000",
        "01110001110",
        "11111011111",
        "11111011111",
    ]

    var body: some View {
        let columns = rows.first?.count ?? 0
        let pw = style.pixelWidth, ph = style.pixelHeight, s = style.shadow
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
        .frame(width: CGFloat(columns) * pw + s, height: CGFloat(rows.count) * ph + s)
        .accessibilityHidden(true)
    }
}

/// The Timber game's pixel button, led by a pixel icon.
struct PixelIconButton: View {
    let title: String
    let icon: [String]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                PixelIcon(rows: icon)
                PixelText(text: title, color: .white, style: .caption)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(PixelPanel())
            .contentShape(Rectangle())
        }
        .buttonStyle(SteadyButtonStyle())
        .accessibilityLabel(title.capitalized)
    }
}

/// The system share sheet.
struct CardShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The system Messages composer, prefilled with a body and an optional image.
struct MessageComposer: UIViewControllerRepresentable {
    let body: String
    var imageData: Data?
    var onFinish: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let controller = MFMessageComposeViewController()
        controller.messageComposeDelegate = context.coordinator
        controller.body = body
        if let imageData {
            controller.addAttachmentData(imageData, typeIdentifier: UTType.png.identifier, filename: "BearRoute.png")
        }
        return controller
    }

    func updateUIViewController(_ controller: MFMessageComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let onFinish: () -> Void

        init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }

        func messageComposeViewController(_ controller: MFMessageComposeViewController,
                                          didFinishWith result: MessageComposeResult) {
            onFinish()
        }
    }
}

#Preview {
    PostcardView()
        .background(Color(white: 0.15))
}
