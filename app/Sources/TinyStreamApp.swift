import SwiftUI

@main
struct TinyStreamApp: App {
    @State private var player = Player()

    var body: some Scene {
        #if os(macOS)
        Window("TinyStream", id: "main") { content }
            .defaultSize(width: 960, height: 600)
        #else
        WindowGroup { content }
        #endif
    }

    private var content: some View {
        ContentView(player: player)
            .onOpenURL { url in
                if let link = StreamLink(url.absoluteString) { player.play(link) }
            }
            .task { try? await Engine.shared.ensureRunning() }
    }
}
