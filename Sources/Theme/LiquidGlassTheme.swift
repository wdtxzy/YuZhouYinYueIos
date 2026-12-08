import AVKit
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

// MARK: - Brand Color Palette

enum BrandTheme {
    static let accent = Color(red: 247 / 255, green: 30 / 255, blue: 97 / 255) // #F71E61
    static let accentSoft = Color(red: 247 / 255, green: 30 / 255, blue: 97 / 255).opacity(0.14)
    static let biliPink = Color(red: 251 / 255, green: 114 / 255, blue: 153 / 255)
    static let qqGreen = Color(red: 30 / 255, green: 206 / 255, blue: 118 / 255)
    static let neteaseRed = Color(red: 230 / 255, green: 0 / 255, blue: 38 / 255)

    static func color(hex: String) -> Color {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var intVal: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&intVal)
        let r = Double((intVal >> 16) & 0xFF) / 255.0
        let g = Double((intVal >> 8) & 0xFF) / 255.0
        let b = Double(intVal & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}

// MARK: - Adaptive Ambient Backdrop

struct AmbientBackdropView: View {
    var darkCanvas: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = darkCanvas || colorScheme == .dark
        ZStack {
            (isDark ? Color(red: 0.06, green: 0.06, blue: 0.08) : Color(red: 0.955, green: 0.96, blue: 0.975))
                .ignoresSafeArea()

            RadialGradient(
                colors: [
                    BrandTheme.accent.opacity(isDark ? 0.22 : 0.11),
                    Color.clear
                ],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 380
            )
            .ignoresSafeArea()

            RadialGradient(
                colors: [
                    Color.blue.opacity(isDark ? 0.16 : 0.07),
                    Color.clear
                ],
                center: .bottomLeading,
                startRadius: 30,
                endRadius: 420
            )
            .ignoresSafeArea()
        }
    }
}

// MARK: - Surface Card & Liquid Glass Capsule Styles

struct SurfaceCardModifier: ViewModifier {
    var radius: CGFloat = 18
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.90))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.06),
                        lineWidth: 0.6
                    )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.05), radius: 10, x: 0, y: 3)
    }
}

extension View {
    func surfaceCard(radius: CGFloat = 18) -> some View {
        modifier(SurfaceCardModifier(radius: radius))
    }
}

struct LiquidGlassCapsuleButtonStyle: ButtonStyle {
    var accent: Bool = false
    var dark: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(accent ? Color.white : (dark ? Color.white : Color.primary))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        accent
                            ? AnyShapeStyle(LinearGradient(
                                colors: [Color(red: 1.0, green: 0.26, blue: 0.48), BrandTheme.accent],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ))
                            : AnyShapeStyle(.ultraThinMaterial)
                    )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        accent
                            ? Color.white.opacity(0.32)
                            : (dark ? Color.white.opacity(0.24) : Color.black.opacity(0.09)),
                        lineWidth: 0.7
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

// MARK: - Async Artwork View

struct AsyncArtworkView: View {
    let urlString: String
    var cornerRadius: CGFloat = 12
    var placeholderSymbol: String = "music.note"

    var body: some View {
        Group {
            if let url = URL(string: urlString), !urlString.isEmpty {
                AsyncImage(url: url, transaction: Transaction(animation: .easeInOut(duration: 0.2))) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    case .failure, .empty:
                        placeholder
                    @unknown default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [BrandTheme.accent.opacity(0.18), Color.indigo.opacity(0.16)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: placeholderSymbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(BrandTheme.accent.opacity(0.8))
        }
    }
}

// MARK: - Native AirPlay Picker

struct AirPlayRoutePickerView: UIViewRepresentable {
    var tintColor: UIColor = .white

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = tintColor
        picker.activeTintColor = UIColor(BrandTheme.accent)
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
    }
}

// MARK: - Native CoreImage QR Code Renderer

struct QRCodeImageView: View {
    let content: String
    var size: CGFloat = 180

    private let context = CIContext()
    private let filter = CIFilter.qrCodeGenerator()

    var body: some View {
        if let image = generateQRCode(from: content) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            Image(systemName: "qrcode")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }

    private func generateQRCode(from string: String) -> UIImage? {
        guard !string.isEmpty else { return nil }
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let transform = CGAffineTransform(scaleX: 8, y: 8)
        let scaled = output.transformed(by: transform)
        guard let cgImg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImg)
    }
}
