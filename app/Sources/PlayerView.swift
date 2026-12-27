import AVKit
import SwiftUI

#if os(macOS)
/// The system player, with its own controls, full screen and picture in picture.
struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    let isInterlaced: Bool

    func makeNSView(context: Context) -> AVPlayerView {
        let view = IdlePlayerView()
        view.player = player
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        deinterlace(isInterlaced, player, in: view.contentOverlayView) { [weak view] in view?.videoBounds ?? .zero }
    }
}

/// Hides the controls and the pointer once the mouse rests, which AVPlayerView doesn’t do reliably by itself.
/// It polls because in full screen the controls live in a window of AVKit’s own.
final class IdlePlayerView: AVPlayerView {
    private var timer: Timer?
    private var mouse = NSPoint.zero
    private var movedAt = Date.now

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = window == nil ? nil : .scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateControls() }
        }
    }

    private func updateControls() {
        let now = NSEvent.mouseLocation
        let isOurs = NSApp.window(withWindowNumber: NSWindow.windowNumber(at: now, belowWindowWithWindowNumber: 0)) != nil
        if isOurs, now != mouse || NSEvent.pressedMouseButtons != 0 { movedAt = .now }
        mouse = now
        let isShown = player?.timeControlStatus == .paused || movedAt.timeIntervalSinceNow > -3
        if !isShown, isOurs, NSApp.isActive { NSCursor.setHiddenUntilMouseMoves(true) }
        // The panel sits in the view above the overlay. Setting `controlsStyle` to none instead
        // leaves its empty glass on screen.
        guard let overlay = contentOverlayView, let panel = overlay.superview?.subviews.last, panel !== overlay
        else { return }
        let alpha: CGFloat = isShown ? 1 : 0
        if panel.alphaValue != alpha { panel.animator().alphaValue = alpha }
    }
}
#else
/// Without the system’s buttons: `PlayerScreen` draws its own.
struct PlayerView: UIViewControllerRepresentable {
    let player: AVPlayer
    let isInterlaced: Bool
    let fillsScreen: Bool

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = false
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        controller.videoGravity = fillsScreen ? .resizeAspectFill : .resizeAspect
        deinterlace(isInterlaced, player, in: controller.contentOverlayView) { [weak controller] in
            guard let controller else { return .zero }
            // AVKit reports the screen here when filling, not the larger picture it crops.
            let screen = controller.view.bounds, video = player.currentItem?.presentationSize ?? .zero
            guard controller.videoGravity == .resizeAspectFill, video.width > 0, video.height > 0
            else { return controller.videoBounds }
            let scale = max(screen.width / video.width, screen.height / video.height)
            return CGRect(x: screen.midX, y: screen.midY, width: 0, height: 0)
                .insetBy(dx: -video.width * scale / 2, dy: -video.height * scale / 2)
        }
    }
}
#endif

/// Adds or removes the deinterlaced picture that sits between the video and its controls.
@MainActor
private func deinterlace(_ on: Bool, _ player: AVPlayer, in parent: PlatformView?, bounds: @escaping () -> CGRect) {
    guard let parent else { return }
    let old = parent.subviews.first { $0 is DeinterlacedView }
    if !on { old?.removeFromSuperview() }
    guard on, old == nil, let view = DeinterlacedView(player: player, videoBounds: bounds) else { return }
    view.frame = parent.bounds
    #if os(macOS)
    view.autoresizingMask = [.width, .height]
    #else
    view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    #endif
    parent.addSubview(view)
}
