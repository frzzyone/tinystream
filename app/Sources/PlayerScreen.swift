#if os(iOS)
import AVFoundation
import SwiftUI

/// The iPhone and iPad player: the video with a few buttons that hide together.
struct PlayerScreen: View {
    let player: Player
    let notice: String?
    @AppStorage("fillsScreen") private var fillsScreen = false
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOver
    @State private var isShown = true
    @State private var status = AVPlayer.TimeControlStatus.waitingToPlayAtSpecifiedRate
    @State private var touches = 0

    var body: some View {
        ZStack {
            PlayerView(player: player.av, isInterlaced: player.isInterlaced, fillsScreen: fillsScreen)
                .ignoresSafeArea()
            Color.black.opacity(isShown ? 0.3 : 0)
                .ignoresSafeArea()
                .contentShape(.rect)
                .onTapGesture { touch { isShown.toggle() } }
                .accessibilityHidden(true)
            center.frame(maxWidth: .infinity, maxHeight: .infinity).ignoresSafeArea()
            if isShown { corners.transition(.opacity) }
            if let notice {
                Label(notice, systemImage: "speaker.slash")
                    .font(.callout)
                    .foregroundStyle(.white)
                    .padding(8)
                    .background(.black.opacity(0.6), in: .capsule)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)
            }
        }
        .background(.black)
        .statusBarHidden(!isShown)
        .persistentSystemOverlays(isShown ? .automatic : .hidden)
        .onReceive(player.av.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main)) { status = $0 }
        .task(id: [touches, status.rawValue]) {
            if status == .paused { return withAnimation { isShown = true } }
            guard status == .playing, !isVoiceOver, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            withAnimation { isShown = false }
        }
    }

    private var corners: some View {
        HStack {
            button("Back", "chevron.backward") { player.stop() }
            Spacer()
            button(fillsScreen ? "Show Whole Picture" : "Fill Screen",
                   fillsScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                fillsScreen.toggle()
            }
        }
        .padding()
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var center: some View {
        if status == .waitingToPlayAtSpecifiedRate {
            ProgressView().controlSize(.large).tint(.white)
        } else if isShown {
            let isPaused = status == .paused
            button(isPaused ? "Play" : "Pause", isPaused ? "play.fill" : "pause.fill", size: 76) {
                if isPaused { player.av.play() } else { player.av.pause() }
            }
            .transition(.opacity)
        }
    }

    private func button(_ title: String, _ image: String, size: CGFloat = 48,
                        action: @escaping () -> Void) -> some View {
        Button { touch(action) } label: {
            Image(systemName: image)
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .contentShape(.circle)
                .glass()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    /// Every touch starts the hiding delay again.
    private func touch(_ action: () -> Void) {
        touches += 1
        withAnimation(.easeInOut(duration: 0.2)) { action() }
    }
}

private extension View {
    @ViewBuilder func glass() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.clear.interactive(), in: .circle)
        } else {
            background(.ultraThinMaterial, in: .circle)
        }
    }
}
#endif
