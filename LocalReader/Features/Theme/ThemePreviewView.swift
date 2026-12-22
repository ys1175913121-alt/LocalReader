import SwiftUI
import UIKit

struct ThemePreviewView: View {
    let page: ResolvedThemePage
    var showsSampleContent = true

    var body: some View {
        ZStack {
            backgroundLayer
            Color.black.opacity(page.overlayOpacity)
            if showsSampleContent {
                previewContent
            }
        }
        .clipShape(
            RoundedRectangle(cornerRadius: showsSampleContent ? 18 : 0)
        )
        .overlay {
            if showsSampleContent {
                RoundedRectangle(cornerRadius: 18)
                    .stroke(.white.opacity(0.16), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("主题预览")
    }

    @ViewBuilder
    private var backgroundLayer: some View {
        switch page.backgroundKind {
        case .solid:
            Color(hex: page.baseColorHex)
        case .gradient:
            LinearGradient(
                colors: [
                    Color(hex: page.baseColorHex),
                    Color(hex: page.accentColorHex)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .texture:
            ZStack {
                Color(hex: page.baseColorHex)
                Canvas { context, size in
                    let spacing: CGFloat = 24
                    for x in stride(
                        from: -size.height,
                        through: size.width,
                        by: spacing
                    ) {
                        var path = Path()
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x + size.height, y: size.height))
                        context.stroke(
                            path,
                            with: .color(Color(hex: page.accentColorHex).opacity(0.14)),
                            lineWidth: 1
                        )
                    }
                }
            }
        case .image, .licensedAsset:
            if let imageURL = page.imageURL,
               let image = UIImage(contentsOfFile: imageURL.path)
            {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(
                        contentMode: page.cropMode == .fill ? .fill : .fit
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .blur(radius: page.blurRadius)
                    .brightness(page.brightness)
                    .opacity(page.backgroundOpacity)
            } else {
                Color(hex: page.baseColorHex)
            }
        }
    }

    private var previewContent: some View {
        ThemeBookStrip()
            .padding(12)
            .background {
                if page.usesMaterialCards {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(.regularMaterial)
                        .opacity(page.cardOpacity)
                } else {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(hex: page.baseColorHex).opacity(page.cardOpacity))
                }
            }
            .padding(18)
    }
}

/// An illustration only. Its size is determined by the preview, never by the books.
struct ThemeBookStrip: View {
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let width = min(size.width / 4.15, size.height / 2.05)
            HStack(spacing: width * 0.22) {
                ForEach([0, 5, 3], id: \.self) { cover in
                    WelcomeBooks.volume(cover, width: width)
                }
            }
            .position(x: size.width / 2, y: size.height * 0.47)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let red: UInt64
        let green: UInt64
        let blue: UInt64
        if cleaned.count == 3 {
            red = ((value >> 8) & 0xF) * 17
            green = ((value >> 4) & 0xF) * 17
            blue = (value & 0xF) * 17
        } else {
            red = (value >> 16) & 0xFF
            green = (value >> 8) & 0xFF
            blue = value & 0xFF
        }
        self.init(
            .sRGB,
            red: Double(red) / 255,
            green: Double(green) / 255,
            blue: Double(blue) / 255,
            opacity: 1
        )
    }
}
