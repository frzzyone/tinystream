import SwiftUI

struct ContentView: View {
    let player: Player

    var body: some View {
        NavigationStack {
            Group {
                switch player.state {
                case .idle: HomeView(player: player)
                case .connecting: connecting
                case .playing: playing
                case .failed(let message): failed(message)
                }
            }
            .navigationTitle(player.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(player.link == nil ? .large : .inline)
            #endif
            .toolbar {
                if player.link != nil {
                    ToolbarItem(placement: .navigation) {
                        Button("Back", systemImage: "chevron.backward") { player.stop() }
                            .keyboardShortcut(.cancelAction)
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 320)
        #else
        .onChange(of: player.link == nil) { _, isHome in rotate(to: isHome ? .portrait : .landscapeRight) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            if player.link != nil { rotate(to: .landscapeRight) } // iOS forgets it in the background
        }
        #endif
    }

    #if os(iOS)
    /// Streams open in landscape on iPhone; turning the phone still works as usual.
    private func rotate(to orientation: UIInterfaceOrientationMask) {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation))
        }
    }
    #endif

    private var connecting: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text(progress).font(.headline)
            Text("This can take up to a minute.").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var progress: String {
        guard let status = player.status, status.peers > 0 else { return "Looking for the stream…" }
        let peers = status.peers == 1 ? "1 viewer" : "\(status.peers) viewers"
        return "Buffering from \(peers)…"
    }

    private let silentNotice = "This stream’s sound uses a format that can’t be played here."

    #if os(macOS)
    private var playing: some View {
        VStack(spacing: 0) {
            PlayerView(player: player.av, isInterlaced: player.isInterlaced)
            if player.isSilent {
                Label(silentNotice, systemImage: "speaker.slash")
                    .font(.callout)
                    .foregroundStyle(.white)
                    .padding(8)
            }
        }
        .background(.black)
    }
    #else
    private var playing: some View {
        PlayerScreen(player: player, notice: player.isSilent ? silentNotice : nil)
            .toolbar(.hidden, for: .navigationBar)
    }
    #endif

    private func failed(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Can’t Play This Stream", systemImage: "play.slash")
        } description: {
            Text(message)
        } actions: {
            Button("Try Again") { player.retry() }.buttonStyle(.borderedProminent)
            ShareLink("Share Details", item: player.details(message))
        }
    }
}

struct HomeView: View {
    let player: Player
    @State private var text = ""
    @State private var invalid = false
    @State private var renaming: Player.Recent?
    @State private var newName = ""
    @AppStorage("share") private var share = false

    private static let licence = Bundle.main.url(forResource: "LICENSE", withExtension: nil)
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "https://www.gnu.org/licenses/agpl-3.0.txt"
    private static let version = ["CFBundleShortVersionString", "CFBundleVersion"]
        .compactMap { Bundle.main.object(forInfoDictionaryKey: $0) as? String }.joined(separator: " build ")

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Link", text: $text, prompt: Text("acestream:// or magnet link"))
                        .labelsHidden()
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                        .onSubmit(open)
                    PasteButton(payloadType: String.self) { strings in
                        Task { @MainActor in
                            text = strings.first ?? ""
                            open()
                        }
                    }
                    .labelStyle(.iconOnly)
                    Button("Play", action: open)
                        .buttonStyle(.borderedProminent)
                        .disabled(text.isEmpty)
                }
            } footer: {
                if invalid { Text("That isn’t an Ace Stream or magnet link.").foregroundStyle(.red) }
            }

            if !player.recents.isEmpty {
                Section("Recent") {
                    ForEach(player.recents) { recent in row(recent) }
                }
            }

            Section {
                Toggle("Upload to other viewers while watching", isOn: $share)
                    .onChange(of: share) { Task { try? await Engine.shared.restart() } }
            } footer: {
                Text("Off means Tinystream only downloads. Other viewers can see your IP address either way.")
            }

            Section {
                Link("Source Code", destination: URL(string: "https://github.com/frzzyone/tinystream")!)
                Link("Open-Source Components", destination: URL(string: "https://github.com/frzzyone/tinystream/blob/main/THIRD-PARTY-NOTICES.txt")!)
                DisclosureGroup("Licence") {
                    Text(Self.licence).font(.caption).textSelection(.enabled)
                }
            } header: {
                Text("About")
            } footer: {
                Text("Tinystream \(Self.version) is free software under the GNU AGPL, version 3 or later, and comes with no warranty. It is built on the Outpace engine.")
            }
        }
        .formStyle(.grouped)
        .onChange(of: text) { invalid = false }
        .alert("Rename Stream", isPresented: .init(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let renaming { player.rename(renaming, to: newName) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func open() {
        guard let link = StreamLink(text) else {
            invalid = !text.isEmpty
            return
        }
        player.play(link)
    }

    private func row(_ recent: Player.Recent) -> some View {
        Button { player.play(recent.link) } label: {
            Label(recent.title, systemImage: "play.circle")
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Rename…", systemImage: "pencil") { (newName, renaming) = (recent.name ?? "", recent) }
            ShareLink("Share Link", item: recent.link.url)
            Button("Remove", systemImage: "trash", role: .destructive) { player.remove(recent) }
        }
        .swipeActions {
            Button("Remove", systemImage: "trash", role: .destructive) { player.remove(recent) }
        }
    }
}
