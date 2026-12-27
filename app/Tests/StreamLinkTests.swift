import Testing

@Test func acceptsEveryLinkForm() {
    let h = "0123456789abcdef0123456789abcdef01234567"
    #expect(StreamLink(h)?.id == "cid:\(h)")
    #expect(StreamLink("  acestream://\(h.uppercased())/\n")?.id == "cid:\(h)")
    #expect(StreamLink("acestream:?content_id=\(h)&x=1")?.id == "cid:\(h)")
    #expect(StreamLink("acestream:?infohash=\(h)")?.id == "ih:\(h)")
    #expect(StreamLink("magnet:?dn=a&xt=urn:btih:\(h)&tr=b")?.id == "ih:\(h)")
    #expect(StreamLink("magnet:?xt=urn%3Abtih%3A\(h)")?.id == "ih:\(h)")
    #expect(StreamLink(h).flatMap { StreamLink($0.url) } == StreamLink(h))
}

@Test func rejectsEverythingElse() {
    let h = "0123456789abcdef0123456789abcdef01234567"
    for bad in ["", "hello", h + "0", "https://example.com/\(h)", "acestream://\(h)&x=1", "magnet:?dn=\(h)", "magnet:?xt=urn:sha1:\(h)"] {
        #expect(StreamLink(bad) == nil, "\(bad)")
    }
}
