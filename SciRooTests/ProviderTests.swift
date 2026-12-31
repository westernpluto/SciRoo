import Foundation
import Testing
@testable import SciRoo

@Suite("hianime scraping")
struct ScrapingTests {
    @Test func deobfuscationRoundTrips() throws {
        let json = #"{"src":"https://cdn.example.com/master.m3u8","subtitles":[]}"#
        let blob = Obfuscation.obfuscate(json)
        #expect(Obfuscation.deobfuscate(blob) == json)
    }

    @Test func deobfuscationMatchesAniCliKey() throws {
        // First byte of `{"` XOR 'o' (111) and 't' (116), base64-encoded, as ani-cli's od/printf loop computes it.
        let expected = Data([UInt8(ascii: "{") ^ 111, UInt8(ascii: "\"") ^ 116]).base64EncodedString()
        #expect(Obfuscation.obfuscate("{\"") == expected)
    }

    @Test func lenientBase64() throws {
        let url = "https://embed.example.org/e/mal/21/1/sub"
        let standard = Data(url.utf8).base64EncodedString()
        let unpadded = standard.replacingOccurrences(of: "=", with: "")
        let urlSafe = unpadded.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        for variant in [standard, unpadded, urlSafe, " \(standard)\n"] {
            let data = try #require(Obfuscation.base64Decode(variant))
            #expect(String(decoding: data, as: UTF8.self) == url)
        }
    }

    @Test func searchResultsSkipSidebarAndDecodeEntities() {
        let html = """
        <div class="film_list-wrap">
          <div class="flw-item"><div class="film-detail">
            <h3 class="film-name">
              <a href="/watch/one-piece-100" title="One Piece" class="dynamic-name">One Piece</a>
            </h3></div></div>
          <div class="flw-item"><div class="film-detail">
            <h3 class="film-name"><a href="/watch/kaguya-sama-love-is-war-123"
               title="Kaguya-sama: Love Is War &#039;Ultra Romantic&#039; &amp; More">x</a></h3></div></div>
          <div class="flw-item"><div class="film-detail">
            <h3 class="film-name"><a href="/watch/one-piece-100" title="One Piece">dupe</a></h3></div></div>
        </div>
        <div id="main-sidebar">
          <div class="film-detail"><h3 class="film-name"><a href="/watch/naruto-677" title="Naruto">x</a></h3></div>
        </div>
        """
        let results = HiAnime.parseSearchResults(html)
        #expect(results == [
            Anime(id: "one-piece-100", title: "One Piece"),
            Anime(id: "kaguya-sama-love-is-war-123", title: "Kaguya-sama: Love Is War 'Ultra Romantic' & More"),
        ])
    }

    @Test func episodesFromEscapedJSON() {
        let page = #"""
        {"status":true,"html":"<div class=\"ss-list\">\n<a title=\"Episode 2\" class=\"ssl-item  ep-item\" data-number=\"2\" data-id=\"2143\" href=\"\/watch\/one-piece-100?ep=2143\">2</a>\n<a title=\"Episode 1\" class=\"ssl-item  ep-item\" data-number=\"1\" data-id=\"2142\" href=\"\/watch\/one-piece-100?ep=2142\">1</a>\n<a title=\"Special\" class=\"ssl-item  ep-item\" data-number=\"1.5\" data-id=\"9001\" href=\"\/watch\/one-piece-100?ep=9001\">1.5</a>\n<a title=\"Other show\" class=\"ssl-item  ep-item\" data-number=\"3\" data-id=\"5555\" href=\"\/watch\/other-show-7?ep=5555\">3</a>\n<a title=\"Episode 2\" class=\"ssl-item  ep-item\" data-number=\"2\" data-id=\"2143\" href=\"\/watch\/one-piece-100?ep=2143\">dupe</a></div>"}
        """#
        let episodes = HiAnime.parseEpisodes(page, slug: "one-piece-100")
        #expect(episodes.map(\.number) == ["1", "1.5", "2"])
        #expect(episodes.map(\.id) == ["2142", "9001", "2143"])
    }

    @Test func embedURLPicksZokoAnimeForMode() throws {
        func hash(_ s: String) -> String { Data(s.utf8).base64EncodedString() }
        let sub = "https://zoko.example.com/embed/mal/21/1/sub?x=1"
        let dub = "https://zoko.example.com/embed/mal/21/1/dub"
        let servers = """
        {"html":"<div class=\\"item server-item\\" data-type=\\"sub\\" data-server-name=\\"OtherCDN\\" data-hash=\\"\(hash("https://nope.example"))\\"></div>\
        <div class=\\"item server-item\\" data-type=\\"sub\\" data-server-name=\\"ZokoAnime\\" data-hash=\\"\(hash(sub))\\"></div>\
        <div class=\\"item server-item\\" data-type=\\"dub\\" data-server-name=\\"ZokoAnime\\" data-hash=\\"\(hash(dub))\\"></div>"}
        """
        #expect(HiAnime.embedURL(fromServers: servers, mode: .sub)?.absoluteString == sub)
        #expect(HiAnime.embedURL(fromServers: servers, mode: .dub)?.absoluteString == dub)
        #expect(HiAnime.embedURL(fromServers: "<div class=\"server-item\" data-type=\"sub\"></div>", mode: .sub) == nil)
    }

    @Test func embedPageYieldsMasterAndDefaultSubtitle() throws {
        let json = #"{"title":"Ep 1","sources":[{"src":"https:\/\/cdn.example.com\/hls\/abc\/master.m3u8","type":"hls"}],"subtitles":[{"label":"Spanish","src":"https://cdn.example.com/subs/es.vtt"},{"label":"English","src":"/subs/en.vtt","default":true},{"kind":"thumbnails","src":"/thumbs.vtt"}]}"#
        let page = "<html><script>window.__P=\"\(Obfuscation.obfuscate(json))\";</script></html>"
        let config = try #require(HiAnime.parseEmbedPage(page, relativeTo: URL(string: "https://zoko.example.com/embed/1")))
        #expect(config.master.absoluteString == "https://cdn.example.com/hls/abc/master.m3u8")
        #expect(config.subtitles.count == 2)
        let info = StreamInfo(master: config.master, variants: [], referer: "https://zoko.example.com/",
                              subtitles: config.subtitles, malID: 21)
        #expect(info.subtitleURL?.absoluteString == "https://zoko.example.com/subs/en.vtt")
    }

    @Test func embedConfigFallsBackToRegexForAlmostJSON() throws {
        // Trailing comma: not valid JSON, still parseable the way ani-cli does it.
        let almost = #"{"src":"https:\/\/cdn.example.com\/m.m3u8?t=1","subtitles":[{"src":"https:\/\/cdn.example.com\/en.vtt","default":true,"label":"English"},],}"#
        let config = try #require(HiAnime.parseEmbedConfig(almost))
        #expect(config.master.absoluteString == "https://cdn.example.com/m.m3u8?t=1")
        #expect(config.subtitles.first?.isDefault == true)
        #expect(config.subtitles.first?.label == "English")
    }

    @Test func htmlEntities() {
        #expect("Tom &amp; Jerry &quot;S1&quot; &#039;99 &#x2764; &lt;3".htmlDecoded == "Tom & Jerry \"S1\" '99 ❤ <3")
        #expect("no entities".htmlDecoded == "no entities")
        #expect("AT&T & friends".htmlDecoded == "AT&T & friends")
    }
}

@Suite("HLS master playlists")
struct HLSTests {
    let master = """
    #EXTM3U
    #EXT-X-VERSION:3
    #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Japanese",DEFAULT=YES,URI="audio/ja.m3u8"
    #EXT-X-STREAM-INF:BANDWIDTH=2500000,AVERAGE-BANDWIDTH=2000000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1280x720,AUDIO="aud"
    720/index.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2"
    https://cdn.example.com/1080/index.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
    360/index.m3u8
    #EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=100000,RESOLUTION=1280x720,URI="iframe.m3u8"
    #EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720
    720b/index.m3u8
    """

    @Test func variantsSortedResolvedAndDeduplicated() throws {
        let base = try #require(URL(string: "https://stream.example.net/hls/abc/master.m3u8"))
        let variants = HLSMasterPlaylist.parse(master, baseURL: base).variants
        #expect(variants.map(\.height) == [1080, 720, 360])
        #expect(variants[0].url.absoluteString == "https://cdn.example.com/1080/index.m3u8")
        #expect(variants[1].url.absoluteString == "https://stream.example.net/hls/abc/720/index.m3u8")
        #expect(variants[1].bandwidth == 2_500_000)
        #expect(variants[1].width == 1280)
        #expect(variants.map(\.label) == ["1080p", "720p", "360p"])
    }

    @Test func attributeListsKeepQuotedCommas() {
        let attributes = HLSMasterPlaylist.attributes(#"BANDWIDTH=1,CODECS="avc1.64001f,mp4a.40.2",RESOLUTION=1280x720"#)
        #expect(attributes["CODECS"] == "avc1.64001f,mp4a.40.2")
        #expect(attributes["RESOLUTION"] == "1280x720")
        #expect(attributes["BANDWIDTH"] == "1")
    }

    @Test func mediaPlaylistHasNoVariants() throws {
        let media = "#EXTM3U\n#EXT-X-TARGETDURATION:10\n#EXTINF:10,\nseg0.ts\n#EXT-X-ENDLIST"
        let base = try #require(URL(string: "https://a.example/x.m3u8"))
        #expect(HLSMasterPlaylist.parse(media, baseURL: base).variants.isEmpty)
    }
}

@Suite("WebVTT")
struct WebVTTTests {
    let source = "\u{FEFF}WEBVTT\r\nX-TIMESTAMP-MAP=MPEGTS:900000,LOCAL:00:00:00.000\r\n\r\n1\r\n00:00:01.000 --> 00:00:03.500 align:center line:90%\r\n<i>Hello</i> &amp; welcome\r\n\r\n00:02.000 --> 00:04.000\r\n<c.yellow>Overlap</c> line\r\n\r\nNOTE a comment --> not a cue? no timing\r\n\r\n00:01:05.250 --> 00:01:07.000\r\nLine one\r\n<v Narrator>Line two\r\n"

    @Test func parsesCuesAndStripsMarkup() throws {
        let cues = WebVTT.parse(source)
        #expect(cues.count == 3)
        #expect(cues[0].start == 1)
        #expect(cues[0].end == 3.5)
        #expect(cues[0].text == "Hello & welcome")
        // its italics and placement kept: "Hello" in italics, near the bottom (line 90%), centred
        let spans = try #require(cues[0].look.spans)
        #expect(spans.map(\.text) == ["Hello", " & welcome"])
        #expect(spans.map(\.italic) == [true, false])
        #expect(cues[0].look.alignment == 2)
        #expect(cues[1].look.spans?.first?.color == SubtitleLook.Color(red: 1, green: 1, blue: 0)) // <c.yellow>
        #expect(cues[1].text == "Overlap line")
        #expect(cues[2].start == 65.25)
        #expect(cues[2].text == "Line one\nLine two")
    }

    @Test func activeTextHandlesOverlapAndGaps() {
        let cues = WebVTT.parse(source)
        #expect(WebVTT.text(at: 0.5, in: cues) == nil)
        #expect(WebVTT.text(at: 1.2, in: cues) == "Hello & welcome")
        #expect(WebVTT.text(at: 2.5, in: cues) == "Hello & welcome\nOverlap line")
        #expect(WebVTT.text(at: 3.9, in: cues) == "Overlap line")
        #expect(WebVTT.text(at: 10, in: cues) == nil)
        #expect(WebVTT.text(at: 66, in: cues) == "Line one\nLine two")
    }

    /// Subtitles converted from ASS with its tags left in (a SAKAMOTO DAYS episode, 2026-12-13,
    /// showed "{\an8}By the way, what was that…" along the bottom): applied, never shown.
    @Test func assTagsLeftInByAConversionAreAppliedNotShown() throws {
        let srt = """
        1
        00:05:01,000 --> 00:05:04,000
        {\\an8}By the way, what was that "family rule"
        Ms. Aoi was talking about?

        2
        00:05:05,000 --> 00:05:07,000
        {\\i1}Not now.{\\i0} Later{\\b1}!{\\b0}

        3
        00:05:08,000 --> 00:05:09,000
        {\\c&H00FFFF&\\fs20\\pos(192,40)}A sign{\\c}\\Nnext line {but this stays}

        4
        00:05:10,000 --> 00:05:11,000 line:0
        {\\an2}Back to the bottom
        """
        let cues = WebVTT.parse(srt)
        #expect(cues.count == 4)
        #expect(cues[0].text == "By the way, what was that \"family rule\"\nMs. Aoi was talking about?")
        #expect(cues[0].look.alignment == 8) // along the top
        #expect(cues[1].text == "Not now. Later!")
        let spans = try #require(cues[1].look.spans)
        #expect(spans.map(\.text) == ["Not now.", " Later", "!"])
        #expect(spans.map(\.italic) == [true, false, false])
        #expect(spans.map(\.bold) == [false, false, true])
        #expect(cues[2].text == "A sign\nnext line {but this stays}")
        #expect(cues[2].look.spans?.first?.color == SubtitleLook.Color(red: 1, green: 1, blue: 0)) // &H00FFFF& is yellow
        #expect(cues[2].look.position == nil) // \pos needs the original canvas
        #expect(cues[3].look.alignment == 2)
        #expect(cues[3].look.margin == nil) // the WebVTT line:0 (the top) gives way to \an2
        #expect(cues.allSatisfy { !$0.text.contains("{\\") })
    }

    @Test func timestamps() {
        #expect(WebVTT.timestamp("01:02:03.500") == 3723.5)
        #expect(WebVTT.timestamp("02:03,250") == 123.25)
        #expect(WebVTT.timestamp("garbage") == nil)
    }
}

@Suite("AniSkip and progress")
struct AniSkipTests {
    @Test func decodesIntervals() {
        let json = #"{"found":true,"results":[{"interval":{"startTime":1300,"endTime":1390},"skipType":"ed","skipId":"y","episodeLength":1420},{"interval":{"startTime":90.5,"endTime":180.2},"skipType":"op","skipId":"x","episodeLength":1420.0}],"message":"ok","statusCode":200}"#
        let intervals = AniSkip.decode(Data(json.utf8))
        #expect(intervals.map(\.kind) == [.opening, .ending])
        #expect(intervals[0].contains(100))
        #expect(!intervals[0].contains(180))
        #expect(intervals[0].label == "Skip Opening")
    }

    @Test func notFoundIsEmpty() {
        #expect(AniSkip.decode(Data(#"{"found":false,"results":[],"statusCode":404}"#.utf8)).isEmpty)
        #expect(AniSkip.decode(Data("not json".utf8)).isEmpty)
    }

    @Test func progressThresholds() {
        #expect(EpisodeProgress(position: 10, duration: 1400).isResumable == false)
        #expect(EpisodeProgress(position: 600, duration: 1400).isResumable)
        #expect(EpisodeProgress(position: 1350, duration: 1400).isFinished)
        #expect(EpisodeProgress(position: 700, duration: 1400).fraction == 0.5)
    }

    @Test func timeFormatting() {
        #expect(TimeFormat.string(5) == "0:05")
        #expect(TimeFormat.string(3725) == "1:02:05")
        #expect(TimeFormat.string(.nan) == "--:--")
    }
}

@Suite("History persistence")
@MainActor
struct HistoryStoreTests {
    @Test func persistsEntriesAndProgress() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "history-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let anime = Anime(id: "one-piece-100", title: "One Piece")
        let episode = Episode(id: "2142", number: "1")
        let store = HistoryStore(fileURL: url)
        store.record(anime, episode: episode, mode: .dub)
        store.updateProgress(for: anime, episode: episode, position: 321, duration: 1400)
        store.saveNow()

        let reloaded = HistoryStore(fileURL: url)
        #expect(reloaded.entry(for: anime)?.lastEpisode == "1")
        #expect(reloaded.entry(for: anime)?.mode == .dub)
        #expect(reloaded.progress(for: anime, episode: episode)?.position == 321)

        reloaded.remove(anime)
        #expect(reloaded.entries.isEmpty)
        #expect(reloaded.progress(for: anime, episode: episode) == nil)
    }
}

@Suite("What went wrong, said plainly")
struct ProviderErrorTests {
    @Test func oneFullStop() {
        let error = ProviderError(URLError(.timedOut, userInfo: [NSLocalizedDescriptionKey: "The request timed out."]))
        #expect(error.localizedDescription == "Connection error: The request timed out.")
    }

    /// A router's filter answering for a site: said as that, not as the site being down.
    @Test func aBlockedSiteIsNamed() {
        let error = ProviderError(URLError(.serverCertificateUntrusted, userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "https://site.example/x")!]))
        #expect(error.localizedDescription.hasPrefix("site.example couldn’t be reached securely. This network may be blocking it"))
        #expect(!ProviderError.isCertificateProblem(URLError(.timedOut)))
    }

    /// AniList asking to slow down isn't AniList having changed.
    @Test func busyIsNotBroken() {
        #expect(!ProviderError.busy("AniList").localizedDescription.contains("changed"))
    }
}
