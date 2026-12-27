import Foundation
import TinystreamEngine

/// The streaming engine, running inside this app and reachable only from this device.
actor Engine {
    static let shared = Engine()
    private var port: UInt16 = 0
    /// Starts every address. Other programs on this device can reach the port, but not guess this.
    private var key = ""

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    struct Status: Decodable {
        struct Metadata: Decodable { let title: String? }
        let phase: String
        let peers: Int
        let download_bps: Int
        let metadata: Metadata?
    }

    struct Stream {
        let url: URL
        /// The stream only has sound in a format Apple's player rejects.
        let isSilent: Bool
        /// Frames hold two fields, which Apple's player shows as a double image.
        let isInterlaced: Bool
    }

    private struct ErrorBody: Decodable {
        struct Detail: Decodable { let code: String }
        let error: Detail
    }

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 70 // longer than the engine's own 45 s start limit
        return URLSession(configuration: config)
    }()

    /// Start the engine if it is not answering. iOS can close its socket while suspended.
    func ensureRunning() async throws {
        if port != 0, await isHealthy() { return }
        try restart()
    }

    func restart() throws {
        // The app’s old spelling: on iOS another case is another folder.
        let dir = URL.applicationSupportDirectory.appending(path: "TinyStream")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        key = UUID().uuidString
        port = tinystream_start(dir.path(percentEncoded: false), UserDefaults.standard.bool(forKey: "share"), key)
        if port == 0 { throw Failure("The streaming engine didn’t start. Quit Tinystream and open it again.") }
    }

    private func isHealthy() async -> Bool {
        var request = URLRequest(url: url("healthz"))
        request.timeoutInterval = 2
        return (try? await status(of: request)) == 200
    }

    private func status(of request: URLRequest) async throws -> Int {
        let (_, response) = try await session.data(for: request)
        return (response as? HTTPURLResponse)?.statusCode ?? 0
    }

    private func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(port)/\(key)/\(path)")! }

    /// Connect to a stream and wait until it can play.
    func open(_ link: StreamLink) async throws -> Stream {
        try await ensureRunning()
        let playlist = url("streams/ace/\(link.id).fmp4.m3u8")
        let (data, response) = try await session.data(from: playlist)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200:
            let text = String(decoding: data, as: UTF8.self)
            guard text.contains("#EXT-X-MAP") else {
                throw Failure("This stream’s video format isn’t supported. Tinystream plays H.264 video.")
            }
            return Stream(url: playlist, isSilent: text.contains("# audio-dropped"),
                          isInterlaced: text.contains("# interlaced"))
        case 503:
            throw Failure("No one is sharing this stream right now, or it’s too slow to play.")
        default:
            let code = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error.code
            throw Failure(Self.message(for: code))
        }
    }

    private static func message(for code: String?) -> String {
        switch code {
        case "protected": "This stream is encrypted, so Tinystream can’t play it."
        case "no_peers": "No one is sharing this stream right now."
        case "network": "The network can’t be reached. Check your connection and try again."
        case "no_space": "There isn’t enough free storage to play this stream."
        case "internal", "capacity": "The streaming engine had a problem. Try again."
        default: "This stream couldn’t be found. The link may be out of date."
        }
    }

    func close(_ link: StreamLink) async {
        guard port != 0 else { return }
        var request = URLRequest(url: url("streams/ace/\(link.id)"))
        request.httpMethod = "DELETE"
        _ = try? await status(of: request)
    }

    func status(_ link: StreamLink) async -> Status? {
        guard port != 0, let (data, _) = try? await session.data(from: url("streams/ace/\(link.id)/status"))
        else { return nil }
        return try? JSONDecoder().decode(Status.self, from: data)
    }
}
