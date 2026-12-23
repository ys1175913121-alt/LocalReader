import SwiftUI

/// Both pages stay mounted. Only these offsets follow the finger, leaving the
/// split view, scroll position and decoded covers intact between visits.
struct ShelfPager<Desk: View, Files: View>: View {
    let showDesk: Bool
    let canReturn: Bool
    let openFiles: () -> Void
    let openDesk: () -> Void
    @ViewBuilder let desk: Desk
    @ViewBuilder let files: Files

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var translation: CGFloat = 0
    @State private var eligible: Bool?
    @GestureState private var tracking = false

    private var settle: Animation {
        reduceMotion ? .easeOut(duration: 0.14) : .spring(duration: 0.34, bounce: 0)
    }

    var body: some View {
        GeometryReader { area in
            let height = max(1, area.size.height + area.safeAreaInsets.top + area.safeAreaInsets.bottom)
            let y = min(height, max(0, (showDesk ? 0 : height) + translation))
            ZStack {
                files
                    .offset(y: reduceMotion ? 0 : y - height)
                    .opacity(reduceMotion && showDesk ? 0 : 1)
                    .allowsHitTesting(!showDesk).accessibilityHidden(showDesk)
                desk
                    .offset(y: reduceMotion ? 0 : y)
                    .opacity(reduceMotion && !showDesk ? 0 : 1)
                    .allowsHitTesting(showDesk).accessibilityHidden(!showDesk)
            }
            // Keep a continuous paper surface beneath the moving pages. Safe
            // area expansion can otherwise disappear mid-drag on iPad.
            .background(WelcomePaper().ignoresSafeArea())
            .animation(settle, value: showDesk)
            .contentShape(Rectangle())
            .simultaneousGesture(pan(height: height))
            .onChange(of: tracking) { _, active in
                if !active { resetPan() }
            }
        }
    }

    private func pan(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($tracking) { _, isTracking, _ in isTracking = true }
            .onChanged { drag in
                let delta = drag.translation
                if eligible == nil {
                    // Latch the direction and scroll boundary at the start of a swipe.
                    eligible = abs(delta.height) > abs(delta.width) * 1.2 &&
                        (showDesk ? delta.height > 0 : canReturn && delta.height < 0)
                }
                guard eligible == true, !reduceMotion else { return }
                translation = showDesk ? max(0, delta.height) : min(0, delta.height)
            }
            .onEnded { drag in
                defer { resetPan() }
                guard eligible == true else { return }
                let direction: CGFloat = showDesk ? 1 : -1
                let distance = direction * drag.translation.height
                let predicted = direction * drag.predictedEndTranslation.height
                guard distance > min(height * 0.15, 104) || (distance > 36 && predicted > 140) else { return }
                if showDesk { openFiles() } else { openDesk() }
            }
    }

    private func resetPan() {
        eligible = nil
        if translation != 0 { withAnimation(settle) { translation = 0 } }
    }
}
