import SwiftUI

struct AppLaunchTransitionView<Content: View>: View {
    @Bindable var themeStore: ThemeStore
    let content: Content

    @State private var isShowingTransition = true

    init(
        themeStore: ThemeStore,
        @ViewBuilder content: () -> Content
    ) {
        self.themeStore = themeStore
        self.content = content()
    }

    var body: some View {
        ZStack {
            content
                .opacity(isShowingTransition ? 0 : 1)
            if isShowingTransition {
                ThemePreviewView(page: themeStore.resolvedPage(slot: .launch), showsSampleContent: false)
                    .overlay {
                        ProgressView()
                            .tint(.secondary)
                            .accessibilityLabel("正在加载主题")
                    }
                    .transition(.opacity)
            }
        }
        .task {
            try? await themeStore.load()
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                isShowingTransition = false
            }
        }
    }
}
