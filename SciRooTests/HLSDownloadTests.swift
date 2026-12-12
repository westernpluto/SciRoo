import Foundation
import Testing
@testable import SciRoo

/// SciRoo's own HLS downloader: which playlists it keeps, how it rewrites them to local files,
/// and how politely it fetches (backing off when a server says "too many requests").
@Suite("HLS downloads")
struct HLSDownloadTests {
    static let base = URL(string: "https://cdn.example/show/ep8/master.m3u8")!

    static let master = """
    #EXTM3U
    #EXT-X-VERSION:6
    #EXT-X-INDEPENDENT-SEGMENTS
    #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="English",LANGUAGE="en",DEFAULT=YES,AUTOSELECT=YES,URI="audio/en.m3u8"
    #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Japanese",LANGUAGE="ja",DEFAULT=NO,AUTOSELECT=YES,URI="audio/ja.m3u8"
    #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="English",LANGUAGE="en",URI="subs/en.m3u8"
    #EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=640x360,CODECS="avc1.4d401e,mp4a.40.2",AUDIO="aud",SUBTITLES="subs"
    360/index.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2",AUDIO="aud",SUBTITLES="subs"
    1080/index.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720,CODECS="avc1.64001f,mp4a.40.2",AUDIO="aud",SUBTITLES="subs"
    https://other.example/720/index.m3u8
    #EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=100000,URI="iframes.m3u8"
    """

    @Test func choosesTheQualityAndTheModesAudio() throws {
        let best = try HLSDownloadPlan.choose(Self.master, url: Self.base, preferredHeight: 0, mode: .sub)
        #expect(best.video.absoluteString == "https://cdn.example/show/ep8/1080/index.m3u8")
        #expect(best.audio?.absoluteString == "https://cdn.example/show/ep8/audio/ja.m3u8") // Sub: the Japanese
        let dub = try HLSDownloadPlan.choose(Self.master, url: Self.base, preferredHeight: 720, mode: .dub)
        #expect(dub.video.absoluteString == "https://other.example/720/index.m3u8")
        #expect(dub.audio?.absoluteString == "https://cdn.example/show/ep8/audio/en.m3u8")
        let low = try HLSDownloadPlan.choose(Self.master, url: Self.base, preferredHeight: 240, mode: .sub)
        #expect(low.video.absoluteString.hasSuffix("/360/index.m3u8")) // nothing under: the lowest

        // the local master keeps just that: the one audio (local, the default), no subtitles or I-frames
        let master = try #require(best.master)
        #expect(master.contains("#EXT-X-VERSION:6") && master.contains("#EXT-X-INDEPENDENT-SEGMENTS"))
        #expect(master.contains(#"NAME="Japanese",LANGUAGE="ja",DEFAULT=YES,AUTOSELECT=YES,URI="audio.m3u8""#))
        #expect(!master.contains("English") && !master.contains("SUBTITLES") && !master.contains("I-FRAME"))
        #expect(master.contains(#"#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2",AUDIO="aud""#))
        #expect(master.hasSuffix("video.m3u8\n"))
    }

    @Test func audioInsideTheVideoNeedsNoRendition() throws {
        let master = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=1400000,RESOLUTION=1280x720,CLOSED-CAPTIONS=NONE
        720.m3u8
        """
        let choice = try HLSDownloadPlan.choose(master, url: Self.base, preferredHeight: 0, mode: .dub)
        #expect(choice.audio == nil)
        #expect(choice.master?.contains("CLOSED-CAPTIONS") == false)
        // a media playlist is played as it is
        let media = try HLSDownloadPlan.choose("#EXTM3U\n#EXTINF:4,\na.ts\n", url: Self.base, preferredHeight: 0, mode: .sub)
        #expect(media == HLSDownloadPlan.Choice(video: Self.base, audio: nil, master: nil))
        #expect(throws: HLSDownloadPlan.Problem.notAPlaylist) {
            try HLSDownloadPlan.choose("<html>blocked</html>", url: Self.base, preferredHeight: 0, mode: .sub)
        }
    }

    @Test func rewritesSegmentsKeysAndInitSectionsToLocalFiles() throws {
        let playlist = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:10
        #EXT-X-MEDIA-SEQUENCE:0
        #EXT-X-KEY:METHOD=AES-128,URI="https://keys.example/k1",IV=0x0000000000000000000000000000000A
        #EXTINF:9.009,
        seg-1.jpg?token=abc
        #EXTINF:9.009,
        https://cdn2.example/seg-2.ts
        #EXT-X-DISCONTINUITY
        #EXT-X-KEY:METHOD=AES-128,URI="https://keys.example/k1"
        #EXTINF:4.5,
        seg-3.html
        """
        let url = URL(string: "https://cdn.example/show/ep8/1080/index.m3u8")!
        let (text, parts) = try HLSDownloadPlan.media(playlist, url: url, prefix: "v")
        #expect(parts.map(\.file) == ["v-key0.key", "v00001.ts", "v00002.ts", "v00003.ts"]) // the key once
        #expect(parts[1].url.absoluteString == "https://cdn.example/show/ep8/1080/seg-1.jpg?token=abc")
        #expect(parts[2].url.absoluteString == "https://cdn2.example/seg-2.ts")
        #expect(parts.map(\.duration) == [0, 9.009, 9.009, 4.5])
        #expect(text.contains(#"#EXT-X-KEY:METHOD=AES-128,URI="v-key0.key",IV=0x0000000000000000000000000000000A"#))
        #expect(text.contains("#EXT-X-DISCONTINUITY\n"))
        #expect(!text.contains("https://") && !text.contains("seg-"))
        #expect(text.hasSuffix("#EXT-X-ENDLIST\n")) // added: the server's left it out
    }

    @Test func fragmentedMP4AndByteRanges() throws {
        let playlist = """
        #EXTM3U
        #EXT-X-MAP:URI="main.mp4",BYTERANGE="720@0"
        #EXTINF:6,
        #EXT-X-BYTERANGE:1000@720
        main.mp4
        #EXTINF:6,
        #EXT-X-BYTERANGE:1200
        main.mp4
        #EXT-X-ENDLIST
        """
        let (text, parts) = try HLSDownloadPlan.media(playlist, url: Self.base, prefix: "a")
        #expect(parts.map(\.file) == ["a-init0.mp4", "a00001.mp4", "a00002.mp4"])
        #expect(parts.map(\.range) == [.init(length: 720, offset: 0), .init(length: 1000, offset: 720), .init(length: 1200, offset: 1720)])
        #expect(parts[2].range?.header == "bytes=1720-2919")
        #expect(text.contains(#"#EXT-X-MAP:URI="a-init0.mp4""#) && !text.contains("BYTERANGE"))
        #expect(text.components(separatedBy: "#EXT-X-ENDLIST").count == 2) // once

        #expect(throws: HLSDownloadPlan.Problem.protected) {
            try HLSDownloadPlan.media("#EXTM3U\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"skd://x\"\n#EXTINF:4,\na.ts\n", url: Self.base, prefix: "v")
        }
        #expect(throws: HLSDownloadPlan.Problem.noSegments) {
            try HLSDownloadPlan.media("#EXTM3U\n#EXT-X-ENDLIST\n", url: Self.base, prefix: "v")
        }
    }

    @Test func videoAndAudioComeSideBySideAndResume() throws {
        let video = "#EXTM3U\n" + (1...4).map { "#EXTINF:6,\nv\($0).ts" }.joined(separator: "\n")
        let audio = "#EXTM3U\n" + (1...2).map { "#EXTINF:12,\na\($0).aac" }.joined(separator: "\n")
        let choice = try HLSDownloadPlan.choose(Self.master, url: Self.base, preferredHeight: 0, mode: .sub)
        var plan = try HLSDownloadPlan.plan(choice: choice, video: video, audio: audio)
        #expect(plan.entry == "index.m3u8")
        #expect(Set(plan.playlists.keys) == ["index.m3u8", "video.m3u8", "audio.m3u8"])
        #expect(plan.parts.map(\.file) == ["v00001.ts", "a00001.aac", "v00002.ts", "v00003.ts", "a00002.aac", "v00004.ts"])
        #expect(plan.fraction == 0 && !plan.isComplete)

        plan.parts[0].done = true
        plan.parts[0].bytes = 1_000
        plan.parts[1].done = true
        #expect(abs(plan.fraction - 18.0 / 48) < 0.001)

        // a fresh copy of the same stream (newly signed addresses) keeps what's done
        var again = try HLSDownloadPlan.plan(choice: choice, video: video.replacingOccurrences(of: ".ts", with: ".ts?sig=2"), audio: audio)
        again.resume(from: plan)
        #expect(again.parts.filter(\.done).count == 2 && again.bytes == 1_000)
        // another stream entirely starts over
        var other = try HLSDownloadPlan.plan(choice: choice, video: "#EXTM3U\n#EXTINF:5,\nx.ts\n", audio: audio)
        other.resume(from: plan)
        #expect(other.parts.allSatisfy { !$0.done })

        // a test's short copy: the first segments, with what they need, ending there
        let short = plan.truncated(toSegments: 3)
        #expect(short.parts.map(\.file) == ["v00001.ts", "a00001.aac", "v00002.ts"])
        let shortVideo = try #require(short.playlists["video.m3u8"])
        #expect(shortVideo.contains("v00002.ts") && !shortVideo.contains("v00003.ts") && shortVideo.hasSuffix("#EXT-X-ENDLIST\n"))
    }

    @Test func attributeListsRoundTrip() {
        var attributes = HLSAttributes(#"METHOD=AES-128,URI="https://k.example/a,b",IV=0x1F"#)
        #expect(attributes["URI"] == "https://k.example/a,b")
        attributes["URI"] = "k.key"
        attributes["KEYFORMAT"] = "identity"
        #expect(attributes.text == #"METHOD=AES-128,URI="k.key",IV=0x1F,KEYFORMAT="identity""#)
        attributes.remove("IV")
        #expect(attributes.text == #"METHOD=AES-128,URI="k.key",KEYFORMAT="identity""#)
    }

    // MARK: Disguised segments

    /// A segment as TikTok's CDN serves this stream's (2026-12-11): a 70-byte PNG, a cut-off
    /// 182-byte packet, then the real packets.
    static func disguised(packets: Int) -> Data {
        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        png.append(Data(repeating: 0x11, count: 62))
        var cutOff = Data([0x47, 0x40, 0x11, 0x11])
        cutOff.append(Data(repeating: 0xFF, count: 178))
        var stream = Data()
        for index in 0..<packets {
            var packet = Data([0x47, 0x40, 0x00, UInt8(0x10 | (index & 0x0F))])
            packet.append(Data(repeating: UInt8(index & 0xFF), count: 184))
            stream.append(packet)
        }
        return png + cutOff + stream
    }

    @Test func disguisedSegmentsKeepJustThePackets() {
        let segment = Self.disguised(packets: 20)
        #expect(TransportStream.start(of: segment) == 252)
        let clean = TransportStream.cleaned(segment)
        #expect(clean.count == 20 * 188 && clean.first == 0x47)
        // a clean segment, and things that aren't transport streams, stay as they are
        #expect(TransportStream.start(of: clean) == 0)
        #expect(TransportStream.cleaned(clean) == clean)
        let adts = Data("ID3".utf8) + Data(repeating: 0xFF, count: 4000)
        #expect(TransportStream.start(of: adts) == 0)
        #expect(TransportStream.start(of: Data(repeating: 0x47, count: 100)) == 0) // too short to tell
    }

    /// This episode's stream (2026-12-11): playlists on one host, every segment on TikTok's
    /// CDN named as a picture.
    static let disguisedMaster = """
    #EXTM3U
    #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aac",NAME="Japanese",DEFAULT=YES,AUTOSELECT=YES,LANGUAGE="ja",CHANNELS="2",URI="p0.m3u8"
    #EXT-X-STREAM-INF:BANDWIDTH=5500000,RESOLUTION=1920x1080,CODECS="avc1.4d401f,mp4a.40.2",AUDIO="aac",NAME="1080p"
    p2.m3u8
    """
    static let disguisedMedia = """
    #EXTM3U
    #EXT-X-VERSION:3
    #EXT-X-TARGETDURATION:4
    #EXT-X-KEY:METHOD=NONE
    #EXTINF:4.004000,
    https://p19-ad-site-sign-sg.tiktokcdn.com/ad-site-i18n-sg/2026a~tplv-d5opwmad15-ttam-origin.image?x-expires=1827076109&x-signature=3uJ3
    #EXTINF:4.004000,
    https://p16-ad-site-sign-sg.tiktokcdn.com/ad-site-i18n-sg/2026b~tplv-d5opwmad15-ttam-origin.image?x-expires=1827076111&x-signature=UJm0
    #EXT-X-ENDLIST
    """

    @Test func spotsDisguisedStreams() throws {
        let master = URL(string: "https://zokoanime.video/api/stream/backup/152138/sub/master.m3u8?fb=x")!
        let media = try #require(DisguisedSegments.firstMediaPlaylist(Self.disguisedMaster, url: master))
        #expect(media.absoluteString == "https://zokoanime.video/api/stream/backup/152138/sub/p2.m3u8")
        #expect(DisguisedSegments.areDisguised(Self.disguisedMedia, url: media))
        // named as media (or not named at all): played as they are
        #expect(!DisguisedSegments.areDisguised("#EXTM3U\n#EXTINF:4,\nseg-1.ts\n#EXTINF:4,\nseg-2.ts\n", url: media))
        #expect(!DisguisedSegments.areDisguised("#EXTM3U\n#EXTINF:4,\nhttps://cdn.example/segment/1\n", url: media))
        #expect(DisguisedSegments.firstMediaPlaylist(Self.disguisedMedia, url: media) == nil)
    }

    @Test func rewritesStreamsThroughTheLoopback() throws {
        let master = URL(string: "https://zokoanime.video/api/stream/backup/152138/sub/master.m3u8")!
        func route(_ url: URL, _ kind: DisguisedSegments.Kind) -> URL {
            switch kind {
            case .playlist: URL(string: "http://127.0.0.1:9/p/s1/\(DisguisedSegments.encode(url)).m3u8")!
            case .segment where DisguisedSegments.isDisguised(url): URL(string: "http://127.0.0.1:9/p/s1/\(DisguisedSegments.encode(url)).ts")!
            default: url
            }
        }
        let rewrittenMaster = DisguisedSegments.rewrite(Self.disguisedMaster, url: master, route: route)
        let audio = "https://zokoanime.video/api/stream/backup/152138/sub/p0.m3u8"
        #expect(rewrittenMaster.contains("URI=\"http://127.0.0.1:9/p/s1/\(DisguisedSegments.encode(URL(string: audio)!)).m3u8\""))
        #expect(rewrittenMaster.contains("\nhttp://127.0.0.1:9/p/s1/"))
        #expect(!rewrittenMaster.contains("\np2.m3u8"))

        let rewrittenMedia = DisguisedSegments.rewrite(Self.disguisedMedia, url: master, route: route)
        let proxied = rewrittenMedia.split(separator: "\n").filter { $0.hasPrefix("http://127.0.0.1:9/") }
        #expect(proxied.count == 2 && proxied.allSatisfy { $0.hasSuffix(".ts") })
        #expect(rewrittenMedia.contains("#EXT-X-KEY:METHOD=NONE") && rewrittenMedia.contains("#EXT-X-ENDLIST"))
        // the address comes back whole, query and all
        let piece = String(proxied[0].split(separator: "/").last!.dropLast(3))
        #expect(DisguisedSegments.decode(piece)?.absoluteString.hasSuffix("origin.image?x-expires=1827076109&x-signature=3uJ3") == true)

        // relative addresses become absolute; keys and init sections stay with their host
        let fmp4 = "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"k.key\"\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:4,\nseg1.m4s\n"
        let plain = DisguisedSegments.rewrite(fmp4, url: master, route: route)
        #expect(plain.contains("URI=\"https://zokoanime.video/api/stream/backup/152138/sub/k.key\""))
        #expect(plain.contains("URI=\"https://zokoanime.video/api/stream/backup/152138/sub/init.mp4\""))
        #expect(plain.contains("\nhttps://zokoanime.video/api/stream/backup/152138/sub/seg1.m4s\n"))
    }

    // MARK: Uneven audio timestamps

    /// A transport stream with one AAC track (48 kHz, seven frames a PES), its PES headers
    /// stamped with `stamps`.
    static func transportStream(stamps: [Int64]) -> Data {
        func packet(_ pid: Int, _ counter: Int, _ payload: [UInt8]) -> Data {
            var bytes: [UInt8] = [0x47, UInt8(0x40 | ((pid >> 8) & 0x1F)), UInt8(pid & 0xFF), UInt8(0x10 | (counter & 0x0F))]
            bytes += payload
            bytes += [UInt8](repeating: 0xFF, count: 188 - bytes.count)
            return Data(bytes)
        }
        func stamp(_ value: Int64) -> [UInt8] {
            [UInt8(0x20 | ((value >> 29) & 0x0E) | 1), UInt8((value >> 22) & 0xFF), UInt8(((value >> 14) & 0xFE) | 1),
             UInt8((value >> 7) & 0xFF), UInt8(((value << 1) & 0xFE) | 1)]
        }
        let pat: [UInt8] = [0x00, 0x00, 0xB0, 0x0D, 0x00, 0x01, 0xC1, 0x00, 0x00, 0x00, 0x01, 0xF0, 0x00, 0, 0, 0, 0]
        let pmt: [UInt8] = [0x00, 0x02, 0xB0, 0x12, 0x00, 0x01, 0xC1, 0x00, 0x00, 0xE1, 0x00, 0xF0, 0x00,
                            0x0F, 0xE1, 0x00, 0xF0, 0x00, 0, 0, 0, 0]
        var data = packet(0, 0, pat) + packet(0x1000, 0, pmt)
        for (index, value) in stamps.enumerated() {
            data += packet(0x100, index, [0, 0, 1, 0xC0, 0, 0, 0x80, 0x80, 5] + stamp(value) + [0xFF, 0xF1, 0x4C, 0x80, 0x00, 0x1F, 0xFC])
        }
        return data
    }

    static func stamps(in data: Data) -> [Int64] {
        let bytes = [UInt8](data)
        return stride(from: 0, to: bytes.count, by: 188).filter { bytes[$0 + 2] == 0x00 && bytes[$0 + 1] & 0x1F == 0x01 }.map { base in
            let at = base + 4 + 9
            return (Int64(bytes[at] >> 1) & 0x07) << 30 | Int64(bytes[at + 1]) << 22 | (Int64(bytes[at + 2] >> 1) & 0x7F) << 15
                | Int64(bytes[at + 3]) << 7 | Int64(bytes[at + 4] >> 1)
        }
    }

    /// Miruro's "hop" streams (2026-12-12): made from files that kept whole milliseconds, an AAC
    /// frame's 21⅓ ms stamped 21 or 22, so the timestamps wander by 30 ticks either way and
    /// segments join a few samples apart. AVPlayer follows them, and the sound pops.
    @Test func unevenAudioTimestampsAreEvenedOut() {
        let base: Int64 = 4_177_155, step: Int64 = 7 * 1920
        let wander: [Int64] = [0, 30, -30, 0, -30, 30, 0, 30, 0, -30, 30, -30]
        let uneven = Self.transportStream(stamps: wander.indices.map { base + Int64($0) * step + wander[$0] })
        #expect(TransportStream.hasUnevenAudio(uneven))
        let evened = TransportStream.prepared(uneven)
        #expect(Self.stamps(in: evened) == wander.indices.map { base + Int64($0) * step })
        #expect(!TransportStream.hasUnevenAudio(evened))
        #expect(evened.count == uneven.count)

        // the next segment finds the same grid: they join exactly
        let next = Self.transportStream(stamps: wander.indices.map { base + Int64($0 + 12) * step + wander[(wander.count - 1 - $0)] })
        #expect(Self.stamps(in: TransportStream.prepared(next)).first == base + 12 * step)

        // even already, or not a transport stream: left as it is
        let even = Self.transportStream(stamps: (0..<12).map { base + Int64($0) * step })
        #expect(!TransportStream.hasUnevenAudio(even))
        #expect(TransportStream.prepared(even) == even)
        let notStream = Data("ID3".utf8) + Data(repeating: 0xFF, count: 5000)
        #expect(TransportStream.prepared(notStream) == notStream)
    }

    @Test func findsTheAudioToSample() {
        let master = URL(string: "https://bl.example/playlist/abc/master.m3u8")!
        let text = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="stereo",NAME="Japanese",DEFAULT=YES,AUTOSELECT=YES,LANGUAGE="jpn",URI="a1/playlist.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=2098611,RESOLUTION=1920x1080,AUDIO="stereo"
        v1/playlist.m3u8
        """
        #expect(DisguisedSegments.audioPlaylist(text, url: master)?.absoluteString == "https://bl.example/playlist/abc/a1/playlist.m3u8")
        #expect(DisguisedSegments.audioPlaylist("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nv.m3u8\n", url: master) == nil)
        let media = "#EXTM3U\n#EXTINF:5,\n//bl1.example/a/000.jpg\n#EXTINF:5,\n//bl1.example/a/001.jpg\n#EXTINF:5,\n//bl1.example/a/002.jpg\n"
        #expect(DisguisedSegments.sampleSegment(media, url: master)?.absoluteString == "https://bl1.example/a/001.jpg")
        #expect(DisguisedSegments.sampleSegment("#EXTM3U\n#EXTINF:5,\nonly.ts\n", url: master)?.lastPathComponent == "only.ts")
    }

    // MARK: Politeness

    @Test func tooManyRequestsWaitsAndSlowsDown() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        // the server's own word first: seconds, or a date
        #expect(DownloadRetry.verdict(status: 429, error: nil, retryAfter: "20", attempt: 1, now: now) == .retry(after: 20, slowDown: true))
        let date = "Mon, 12 Jan 1970 13:47:10 GMT" // 30 s after `now`
        #expect(DownloadRetry.verdict(status: 429, error: nil, retryAfter: date, attempt: 1, now: now) == .retry(after: 30, slowDown: true))
        // else 1, 2, 4… seconds (spread a little), at most a minute
        #expect(DownloadRetry.verdict(status: 503, error: nil, retryAfter: nil, attempt: 3, jitter: 0.5, now: now) == .retry(after: 4, slowDown: true))
        #expect(DownloadRetry.backoff(20, jitter: 0.5) == 60)
        #expect(DownloadRetry.backoff(1, jitter: 0) == 0.75 && DownloadRetry.backoff(1, jitter: 1) == 1.25)
        // until it's tried enough
        if case .fail(let message) = DownloadRetry.verdict(status: 429, error: nil, retryAfter: nil, attempt: DownloadRetry.attempts) {
            #expect(message.contains("slow down"))
        } else {
            Issue.record("should give up in the end")
        }
    }

    @Test func otherAnswers() {
        #expect(DownloadRetry.verdict(status: 206, error: nil, retryAfter: nil, attempt: 1) == .done)
        #expect(DownloadRetry.verdict(status: 403, error: nil, retryAfter: nil, attempt: 1) == .refresh) // expired link
        #expect(DownloadRetry.verdict(status: 410, error: nil, retryAfter: nil, attempt: 1) == .refresh)
        #expect(DownloadRetry.verdict(status: 502, error: nil, retryAfter: nil, attempt: 1, jitter: 0.5) == .retry(after: 1, slowDown: true))
        #expect(DownloadRetry.verdict(status: 400, error: nil, retryAfter: nil, attempt: 1) == .fail("The video server answered HTTP 400."))
        #expect(DownloadRetry.verdict(status: nil, error: .notConnectedToInternet, retryAfter: nil, attempt: 7) == .offline)
        #expect(DownloadRetry.verdict(status: nil, error: .timedOut, retryAfter: nil, attempt: 2, jitter: 0.5) == .retry(after: 2, slowDown: false))
    }

    @Test func paceHalvesOnThrottlingAndGrowsBack() {
        let now = Date(timeIntervalSince1970: 0)
        var pace = DownloadPace()
        #expect(pace.limit == DownloadPace.start && pace.wait(now: now) == 0)
        pace.slowDown(for: 10, now: now)
        #expect(pace.limit == 2 && pace.wait(now: now) == 10)
        pace.slowDown(for: 3, now: now) // a shorter wait doesn't cut the longer one
        #expect(pace.limit == 1 && pace.wait(now: now.addingTimeInterval(5)) == 5)
        pace.slowDown(for: 1, now: now)
        #expect(pace.limit == DownloadPace.least)
        for _ in 0..<(DownloadPace.growAfter * 10) { pace.succeeded() }
        #expect(pace.limit == DownloadPace.most)
    }

    @Test func speedOverTheLastSeconds() {
        let start = Date(timeIntervalSince1970: 0)
        var speed = DownloadSpeed()
        #expect(speed.rate(at: start) == nil)
        speed.add(1_000_000, at: start)
        speed.add(1_000_000, at: start.addingTimeInterval(1))
        speed.add(2_000_000, at: start.addingTimeInterval(2))
        #expect(speed.rate(at: start.addingTimeInterval(2)) == 2_000_000)
        #expect(speed.rate(at: start.addingTimeInterval(60)) == nil) // gone quiet
    }

    // MARK: The local server's HTTP

    @Test func readsRequestsAndRanges() {
        let request = LocalHTTP.request("GET /frieren_3_sub/v%2000001.ts?x=1 HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=100-\r\n")
        #expect(request == LocalHTTP.Request(method: "GET", path: "frieren_3_sub/v 00001.ts", range: "bytes=100-"))
        #expect(LocalHTTP.request("") == nil)
        #expect(LocalHTTP.safePath("show/../../etc/passwd") == nil)
        #expect(LocalHTTP.safePath("show/.hidden") == nil)
        #expect(LocalHTTP.safePath("show/index.m3u8") == "show/index.m3u8")

        #expect(LocalHTTP.range(nil, size: 1000) == .whole)
        #expect(LocalHTTP.range("bytes=0-1", size: 1000) == .part(0...1))
        #expect(LocalHTTP.range("bytes=900-", size: 1000) == .part(900...999))
        #expect(LocalHTTP.range("bytes=900-5000", size: 1000) == .part(900...999))
        #expect(LocalHTTP.range("bytes=-100", size: 1000) == .part(900...999))
        #expect(LocalHTTP.range("bytes=1000-", size: 1000) == .unsatisfiable)
        #expect(LocalHTTP.contentType("a/index.m3u8") == "application/vnd.apple.mpegurl")
        #expect(LocalHTTP.contentType("a/v00001.ts") == "video/mp2t")
        #expect(LocalHTTP.head(status: 206, headers: [("Content-Length", "2")]) == "HTTP/1.1 206 Partial Content\r\nContent-Length: 2\r\n\r\n")
    }
}
