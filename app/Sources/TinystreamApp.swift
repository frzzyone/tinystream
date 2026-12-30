import SwiftUI

@main
struct TinystreamApp: App {
    @State private var player = Player()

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
                if let link = StreamLink(url.absoluteString) { player.play(link, isFromOutside: true) }
            }
            // Any web page can open a link, and playing one shows our IP address to strangers.
            .alert(player.question?.isWatching == true ? "Keep Watching?" : "Play This Stream?",
                   isPresented: .init(get: { player.question != nil }, set: { if !$0 { player.question = nil } }),
                   presenting: player.question) { question in
                if question.isWatching {
                    Button("Keep Watching") {}.keyboardShortcut(.defaultAction)
                    Button("Stop", role: .cancel) { player.stop() }
                } else {
                    Button("Play") { player.start(question.link, agreedToMobile: question.usesMobileData) }.keyboardShortcut(.defaultAction)
                    Button("Cancel", role: .cancel) {}
                }
            } message: { question in
                Text(message(for: question))
            }
            .task { try? await Engine.shared.ensureRunning() }
    }

    private func message(for question: Player.Question) -> String {
        var paragraphs = [player.name(of: question.link)]
        if question.isFromOutside {
            paragraphs.append("Only play links you trust. Other viewers can see your IP address.")
        }
        if question.usesMobileData {
            paragraphs.append("You’re on mobile data. Live video can use several gigabytes an hour.")
        }
        return paragraphs.joined(separator: "\n\n")
    }
}
