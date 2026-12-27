import SwiftUI

@main
struct TinystreamApp: App {
    @State private var player = Player()
    @State private var opened: StreamLink?

    var body: some Scene {
        #if os(macOS)
        Window("Tinystream", id: "main") { content }
            .defaultSize(width: 960, height: 600)
        #else
        WindowGroup { content }
        #endif
    }

    private var content: some View {
        ContentView(player: player)
            .onOpenURL { url in
                if let link = StreamLink(url.absoluteString) { opened = link }
            }
            // Any web page can open a link, and playing one shows our IP address to strangers.
            .alert("Play This Stream?", isPresented: .init(get: { opened != nil }, set: { if !$0 { opened = nil } }),
                   presenting: opened) { link in
                Button("Play") { player.play(link) }.keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {}
            } message: { link in
                Text("\(player.name(of: link))\n\nOnly play links you trust. Other viewers can see your IP address.")
            }
            .task { try? await Engine.shared.ensureRunning() }
    }
}
