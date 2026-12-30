import AVFoundation
import Network
import Observation

/// Opens one stream at a time and keeps the list of recent ones.
@MainActor @Observable
final class Player {
    enum State: Equatable {
        case idle
        case connecting
        case playing
        case failed(String)
    }

    struct Recent: Codable, Identifiable, Equatable {
        let link: StreamLink
        var name: String?
        var id: String { link.id }
        var title: String { name ?? "Stream \(link.hash.prefix(8))" }
    }

    /// A saved entry, or nil where it is damaged, so the others survive.
    private struct Saved: Decodable {
        let recent: Recent?
        init(from decoder: Decoder) { recent = try? Recent(from: decoder) }
    }

    /// A stream waiting for the user’s yes.
    struct Question {
        let link: StreamLink
        let isFromOutside: Bool
        let usesMobileData: Bool
        var isWatching = false // already playing: asks whether to go on
    }

    private(set) var state = State.idle
    private(set) var link: StreamLink?
    private(set) var isSilent = false
    private(set) var isInterlaced = false
    private(set) var status: Engine.Status?
    private(set) var recents: [Recent] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(recents), forKey: "recents") }
    }
    var question: Question?
    let av = AVPlayer()

    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var network: Task<Void, Never>?
    @ObservationIgnored private var agreedToMobile = false // or was already asked, for this stream
    @ObservationIgnored private var paused = 0 // seconds
    @ObservationIgnored private var stalled = 0
    @ObservationIgnored private var played = 0
    @ObservationIgnored private var reconnects = 0

    init() {
        let saved = UserDefaults.standard.data(forKey: "recents")
        let entries = saved.flatMap { try? JSONDecoder().decode([Saved].self, from: $0) } ?? []
        recents = entries.compactMap(\.recent)
        // The stream lives at a loopback address that an AirPlay receiver can’t fetch.
        av.allowsExternalPlayback = false
        av.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        #endif
    }

    var title: String { link.map(name(of:)) ?? "Tinystream" }

    func name(of link: StreamLink) -> String { (recents.first { $0.link == link } ?? Recent(link: link)).title }

    /// What to send when reporting a problem. It never names the stream.
    func details(_ message: String) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let engine = status.map { "Engine: \($0.phase), \($0.peers) viewers" } ?? "Engine: no active stream"
        #if os(macOS)
        let system = "macOS"
        #else
        let system = "iOS"
        #endif
        return [
            "Tinystream \(version) build \(build)",
            "System: \(system) \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Problem: \(message)",
            engine,
        ].joined(separator: "\n")
    }

    // MARK: Playback

    /// Play a stream, asking first if the link came from outside the app or would use mobile data.
    func play(_ link: StreamLink, isFromOutside: Bool = false) {
        Task {
            let usesMobileData = await Self.usesMobileData()
            if isFromOutside || usesMobileData {
                question = Question(link: link, isFromOutside: isFromOutside, usesMobileData: usesMobileData)
            } else {
                start(link)
            }
        }
    }

    func start(_ link: StreamLink, agreedToMobile: Bool = false) {
        if let old = self.link, old != link { stop() }
        self.agreedToMobile = agreedToMobile
        reconnects = 0
        remember(link)
        connect(link)
        watchNetwork(link)
    }

    /// True on a mobile connection or an iPhone’s hotspot.
    private static func usesMobileData() async -> Bool {
        let monitor = NWPathMonitor()
        for await path in monitor {
            return path.isExpensive
        }
        return false
    }

    /// Ask once if the connection is, or becomes, a mobile one the user hasn’t agreed to.
    private func watchNetwork(_ link: StreamLink) {
        network?.cancel()
        network = Task {
            let monitor = NWPathMonitor()
            for await path in monitor where path.status == .satisfied && path.isExpensive {
                guard !agreedToMobile, question == nil, state == .playing || state == .connecting else { continue }
                agreedToMobile = true
                question = Question(link: link, isFromOutside: false, usesMobileData: true, isWatching: true)
            }
        }
    }

    func retry() {
        guard let link else { return }
        start(link, agreedToMobile: agreedToMobile)
    }

    func stop() {
        work?.cancel()
        watch?.cancel()
        network?.cancel()
        av.replaceCurrentItem(with: nil)
        if let link { Task { await Engine.shared.close(link) } }
        (link, status, state, isSilent, isInterlaced) = (nil, nil, .idle, false, false)
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func connect(_ link: StreamLink, fresh: Bool = false) {
        work?.cancel()
        av.replaceCurrentItem(with: nil)
        (self.link, status, state) = (link, nil, .connecting)
        (paused, stalled, played) = (0, 0, 0)
        startWatching(link)
        work = Task {
            do {
                if fresh { await Engine.shared.close(link) }
                let stream = try await Engine.shared.open(link)
                try Task.checkCancellation()
                #if os(iOS)
                try AVAudioSession.sharedInstance().setActive(true)
                #endif
                (isSilent, isInterlaced) = (stream.isSilent, stream.isInterlaced)
                av.replaceCurrentItem(with: AVPlayerItem(url: stream.url))
                av.play()
                state = .playing
            } catch {
                if !Task.isCancelled { fail(error.localizedDescription) }
            }
        }
    }

    private func fail(_ message: String) {
        if question?.isWatching == true { (question, agreedToMobile) = (nil, false) } // it went unanswered
        watch?.cancel()
        av.replaceCurrentItem(with: nil)
        state = .failed(message)
    }

    /// Once a second: refresh the status, adopt the stream’s title, and recover a dead player.
    private func startWatching(_ link: StreamLink) {
        watch?.cancel()
        watch = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                let latest = await Engine.shared.status(link)
                guard !Task.isCancelled else { return }
                status = latest
                if let title = latest?.metadata?.title, !title.isEmpty { adopt(title, for: link) }
                if state == .playing { checkPlayer(link) }
            }
        }
    }

    private func checkPlayer(_ link: StreamLink) {
        guard let item = av.currentItem else { return }
        if item.status == .failed { return reconnect(link) }
        switch av.timeControlStatus {
        case .paused:
            paused += 1
        case _ where paused > 12:
            connect(link) // the live window has moved past where we paused
        case .playing:
            (paused, stalled, played) = (0, 0, played + 1)
            if played > 60 { reconnects = 0 }
        default:
            (paused, stalled) = (0, stalled + 1)
            if stalled > 15 { reconnect(link) }
        }
    }

    private func reconnect(_ link: StreamLink) {
        guard reconnects < 2 else { return fail("The stream stopped. It may have ended.") }
        reconnects += 1
        connect(link, fresh: true)
    }

    // MARK: Recents

    private func remember(_ link: StreamLink) {
        let known = recents.first { $0.link == link } ?? Recent(link: link)
        recents = [known] + recents.filter { $0.link != link }.prefix(49)
    }

    /// Use the stream’s own title unless the user already named it.
    private func adopt(_ title: String, for link: StreamLink) {
        guard let i = recents.firstIndex(where: { $0.link == link }), recents[i].name == nil else { return }
        recents[i].name = title
    }

    func rename(_ recent: Recent, to name: String) {
        guard let i = recents.firstIndex(where: { $0.id == recent.id }) else { return }
        let name = name.trimmingCharacters(in: .whitespaces)
        recents[i].name = name.isEmpty ? nil : name
    }

    func remove(_ recent: Recent) { recents.removeAll { $0.id == recent.id } }
}
