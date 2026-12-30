import Foundation

/// A link the engine can open: an Ace Stream content ID, or an infohash from a magnet link.
struct StreamLink: Codable, Hashable, Identifiable {
    /// The engine's own selector: `cid:<hash>` or `ih:<hash>`.
    let id: String

    init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hash = /[0-9a-f]{40}/
        if let match = text.wholeMatch(of: /(?:acestream:(?:\/\/)?)?([0-9a-f]{40})\/?/) {
            id = "cid:\(match.1)"
        } else if text.hasPrefix("magnet:?") || text.hasPrefix("acestream:?") {
            let items = URLComponents(string: text)?.queryItems ?? []
            func value(_ name: String, prefix: String = "") -> String? {
                items.lazy.filter { $0.name == name }.compactMap(\.value)
                    .filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
                    .first { $0.wholeMatch(of: hash) != nil }
            }
            if let found = value("content_id") ?? value("id") {
                id = "cid:\(found)"
            } else if let found = value("infohash") ?? value("xt", prefix: "urn:btih:") {
                id = "ih:\(found)"
            } else {
                return nil
            }
        } else {
            return nil
        }
    }

    /// Saved data can be damaged, and `hash` relies on the exact form.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let text = try container.decode(String.self, forKey: .id)
        guard text.wholeMatch(of: /(?:cid|ih):[0-9a-f]{40}/) != nil else {
            throw DecodingError.dataCorruptedError(
                forKey: .id,
                in: container,
                debugDescription: "Not a stream link")
        }
        id = text
    }

    var hash: String { String(id.split(separator: ":")[1]) }

    /// The shareable form.
    var url: String {
        id.hasPrefix("cid:") ? "acestream://\(hash)" : "magnet:?xt=urn:btih:\(hash)"
    }
}
