import SwiftUI

struct ThemedSurface<Content: View>: View {
    let page: ResolvedThemePage
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            if page.isEnabled {
                ThemePreviewView(page: page, showsSampleContent: false)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            } else {
                WelcomePaper().ignoresSafeArea()
            }
            content()
                .tint(page.isEnabled ? Color(hex: page.accentColorHex) : WelcomePaper.ink)
        }
    }
}
