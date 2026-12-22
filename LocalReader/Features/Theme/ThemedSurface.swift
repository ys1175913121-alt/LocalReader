import SwiftUI

struct ThemedSurface<Content: View>: View {
    let page: ResolvedThemePage
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            ThemePreviewView(page: page, showsSampleContent: false)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            content()
                .tint(Color(hex: page.accentColorHex))
        }
    }
}
