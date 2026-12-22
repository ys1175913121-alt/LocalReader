import SwiftUI
import UIKit

struct ThemePreviewView: View {
    let page: ResolvedThemePage
    var compact = false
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
            RoundedRectangle(cornerRadius: showsSampleContent ? (compact ? 12 : 18) : 0)
        )
        .overlay {
            if showsSampleContent {
                RoundedRectangle(cornerRadius: compact ? 12 : 18)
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
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            HStack {
                Circle()
                    .fill(Color(hex: page.accentColorHex))
                    .frame(width: compact ? 22 : 30, height: compact ? 22 : 30)
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(hex: page.foregroundColorHex).opacity(0.75))
                    .frame(width: compact ? 86 : 124, height: compact ? 8 : 11)
            }
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(hex: page.foregroundColorHex).opacity(0.28))
                .frame(height: compact ? 42 : 74)
            HStack(spacing: compact ? 6 : 10) {
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color(hex: page.accentColorHex).opacity(0.58))
                        .frame(height: compact ? 28 : 48)
                }
            }
        }
        .padding(compact ? 14 : 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Color(hex: page.foregroundColorHex))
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
        .padding(compact ? 10 : 18)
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
