import Foundation
import Testing
@testable import SciRoo

/// Responses captured from the live site on 2026-12-06 (hianime.at → hianime.fm, ZokoAnime player),
/// trimmed. If the site changes its markup, these show exactly which step broke.
@Suite("live site shapes (captured 2026-12-06)")
struct LiveShapeTests {
    nonisolated static let searchPage = #"""
<div class="film_list-wrap">
    <div class="flw-item">
    <div class="film-poster">
        <a href="https://hianime.fm/watch/frieren-beyond-journeys-end-481" class="film-poster-ahref item-qtip"
            aria-label="Watch Frieren: Beyond Journey&#039;s End"
            data-id="481">
            <i class="fas fa-play" aria-hidden="true"></i>
        </a>
    </div>
    <div class="film-detail">
        <h3 class="film-name">
            <a href="https://hianime.fm/frieren-beyond-journeys-end-481"
                title="Frieren: Beyond Journey&#039;s End"
                class="dynamic-name"
                data-jname="Sousou no Frieren">
                Frieren: Beyond Journey&#039;s End
            </a>
        </h3>
        <div class="fd-infor">
            <span class="fdi-item">TV</span>
        </div>
    </div>
    </div>
    <div class="flw-item">
    <div class="film-detail">
        <h3 class="film-name">
            <a href="https://hianime.fm/frieren-beyond-journeys-end-season-2-808"
                title="Frieren: Beyond Journey&#039;s End Season 2"
                class="dynamic-name"
                data-jname="Sousou no Frieren 2nd Season">
                Frieren: Beyond Journey&#039;s End Season 2
            </a>
        </h3>
    </div>
    </div>
</div>
"""#

    nonisolated static let episodeList = #"""
{"status":true,"totalItems":1,"html":"<div class=\"ss-list\">\n                                                            <a title=\"The Journey&#039;s End\"\n                       class=\"ssl-item ep-item\"\n                       data-number=\"1\"\n                       data-id=\"9227\"\n                       href=\"https:\/\/hianime.fm\/watch\/frieren-beyond-journeys-end-481?ep=9227\">\n                        <div class=\"ssli-order\">1<\/div>\n                        <div class=\"ssli-detail\">\n                            <div class=\"ep-name dynamic-name\"\n                                 data-jname=\"B\u014dken no Owari\"\n                                 title=\"The Journey&#039;s End\">\n                                The Journey&#039;s End\n                            <\/div>\n                        <\/div>\n                        <div class=\"ssli-btn\"><div class=\"btn btn-circle\"><i class=\"fas fa-play\"><\/i><\/div><\/div>\n                                                <div class=\"clearfix\"><\/div>\n                    <\/a>\n                                                            <a title=\"It Didn&#039;t Have to Be Magic...\"\n                       class=\"ssl-item ep-item\"\n                       data-number=\"2\"\n                       data-id=\"9228\"\n                       href=\"https:\/\/hianime.fm\/watch\/frieren-beyond-journeys-end-481?ep=9228\">\n                        <div class=\"ssli-order\">2<\/div>\n                        <div class=\"ssli-detail\">\n                            <div class=\"ep-name dynamic-name\"\n                                 data-jname=\"Betsuni Mah\u014d Janakutatte...\"\n                                 title=\"It Didn&#039;t Have to Be Magic...\">\n                                It Didn&#039;t Have to Be Magic...\n                            <\/div>\n                        <\/div>\n                        <div class=\"ssli-btn\"><div class=\"btn btn-circle\"><i class=\"fas fa-play\"><\/i><\/div><\/div>\n                                                <div class=\"clearfix\"><\/div>\n                    <\/a>\n                                                            <a title=\"Killing Magic\"\n                       class=\"ssl-item ep-item\"\n                       data-number=\"3\"\n                       data-id=\"9229\"\n                       href=\"https:\/\/hianime.fm\/watch\/frieren-beyond-journeys-end-481?ep=9229\">\n                        <div class=\"ssli-order\">3<\/div>\n                        <div class=\"ssli-detail\">\n                            <div class=\"ep-name dynamic-name\"\n                                 data-jname=\"Hito o Korosu Mah\u014d\"\n                                 title=\"Killing Magic\">\n                                Killing Magic\n                            <\/div>\n                        <\/div>\n                        <div class=\"ssli-btn\"><div class=\"btn btn-circle\"><i class=\"fas fa-play\"><\/i><\/div><\/div>\n                                                <div class=\"clearfix\"><\/div>\n                    <\/a><\/div>"}
"""#

    static let servers = #"""
{"status":true,"html":"<div class=\"ps_-status\">\n    <div class=\"content\">\n        <div class=\"server-notice\">\n            <strong>You are watching <b>Episode 1<\/b><\/strong>\n            If current server doesn't work please try other servers beside.\n        <\/div>\n    <\/div>\n<\/div>\n\n<div class=\"ps_-block ps_-block-sub servers-sub\">\n    <div class=\"ps__-title\"><i class=\"fas fa-closed-captioning mr-2\"><\/i>SUB:<\/div>\n    <div class=\"ps__-list\">\n                        <div class=\"item server-item\" data-type=\"sub\"\n            data-server-name=\"ZokoAnime\"\n            data-hash=\"aHR0cHM6Ly96b2tvYW5pbWUudmlkZW8vc3RyZWFtL21hbC81Mjk5MS8xL3N1Yg==\">\n            <a href=\"javascript:;\" class=\"btn\">ZokoAnime<\/a>\n        <\/div>\n                        <div class=\"item server-item\" data-type=\"sub\"\n            data-server-name=\"HD-1\"\n            data-hash=\"aHR0cHM6Ly9tZWdhcGxheS5idXp6L3N0cmVhbS9zLTIvMTA3MjU3L3N1Yj9zPXRjZG4=\">\n            <a href=\"javascript:;\" class=\"btn\">HD-1<\/a>\n        <\/div>\n                        <div class=\"item server-item\" data-type=\"sub\"\n            data-server-name=\"ZokoStream\"\n            data-hash=\"aHR0cHM6Ly96b2tvYW5pbWUudmlkZW8vc3RyZWFtL21hbC81Mjk5MS8xL3N1Yj9zPWJhY2t1cA==\">\n            <a href=\"javascript:;\" class=\"btn\">ZokoStream<\/a>\n        <\/div>\n            <\/div>\n    <div class=\"clearfix\"><\/div>\n<\/div>\n<div class=\"ps_-block ps_-block-sub servers-dub\">\n    <div class=\"ps__-title\"><i class=\"fas fa-microphone-alt mr-2\"><\/i>DUB:<\/div>\n    <div class=\"ps__-list\">\n                        <div class=\"item server-item\" data-type=\"dub\"\n            data-server-name=\"ZokoAnime\"\n            data-hash=\"aHR0cHM6Ly96b2tvYW5pbWUudmlkZW8vc3RyZWFtL21hbC81Mjk5MS8xL2R1Yg==\">\n            <a href=\"javascript:;\" class=\"btn\">ZokoAnime<\/a>\n        <\/div>\n                        <div class=\"item server-item\" data-type=\"dub\"\n            data-server-name=\"HD-1\"\n            data-hash=\"aHR0cHM6Ly9tZWdhcGxheS5idXp6L3N0cmVhbS9zLTIvMTA3MjU3L2R1Yj9zPXRjZG4=\">\n            <a href=\"javascript:;\" class=\"btn\">HD-1<\/a>\n        <\/div>\n                        <div class=\"item server-item\" data-type=\"dub\"\n            data-server-name=\"ZokoStream\"\n            data-hash=\"aHR0cHM6Ly96b2tvYW5pbWUudmlkZW8vc3RyZWFtL21hbC81Mjk5MS8xL2R1Yj9zPWJhY2t1cA==\">\n            <a href=\"javascript:;\" class=\"btn\">ZokoStream<\/a>\n        <\/div>\n            <\/div>\n    <div class=\"clearfix\"><\/div>\n<\/div>\n\n"}
"""#

    /// `window.__P` from https://zokoanime.video/stream/mal/52991/1/sub, as served.
    static let embedPage = #"""
<!doctype html><html lang="en"><head><title>Player</title></head><body><div id="player"></div>
<script>window.__P="FFYFBAJDCQIDATtYBF1NTkNEEUISAw4KBUlZXA4YTl5HFFxcTVRLXgNTTVhDGAdOR1dADRBZBkJVW04DGV5LCRAECUweXhtaFQQFAhVCEQYcXB9SFltUXhBHER0KCAoUWVRcTABaRBgAFwBKAEMQWAEZFRlGWgEPAx1LQBdCGxETRRgeEFVdE1lOQ1JcRlheExVcT05HAUkRVBxWWxBXSAsMAAkBSVQLGwYUDlkPABUWR14PHEEIVk1JHUIWGRFHXnYNEwQRGElPD1RPTkcGTAVUTU5DAwFZFR5YSktFGkJeWgUZFEAEXEwGAklUTEMPQwAQVEdXQApGAVRTDgcESU8PDRkWFRcXWR4HGBJFEV8EAAMNC1lYRQAEQxYoAUcGDAoTQ1QLNFYJHwFdFldNSgxBBQBBEBMKGExUQwEDAA9aEwcAFRsGF0pCCgkXAxJDDhkAAxpZSxkNFUZwCx1NFgAIHlgVMhEXBw9ME01YQxgATxEEFgkBXlQLNA9DBxRDAk9YRwFDVB1NGAAJEEFHV0AgCkoaWBwcQ0dXSQALAxAIWVQLGwYUDlkPFh8BR14PHkUbBBJRWgINARFLAF8XXA4cDh9bWQodTRNLXhVJHh0CEloYUAgIERRFG19WWwRYTUxUXFcAHk9ZVQESCAUYWRdeFQEGTA4eHAEDGFpDHwJbD1BeRgYOTVkaHkFUQxQREA8LbENWEQQGWQAfQF9GD1oTHAQTAgFIOhsWEUYXVBNDVgIDFF0RCBAWRhctbENWBQ4TTBABFjoFWBJYAFZbBQBBCUFAEw1JE14wHQVJTxxRXltVVQFURwYRFklPVkcACws7WhdFDBxDUUYdSU8GAABYBlQwHA4eB15HV1BRGQFUQQMVGA4HD18WQAEBSxdEAwA+GgBMCQQWHEYXVFAaAA5JWQ8EDgEACllUC01XWFJMFFxUQElGQRlWACsVDg1ZR1dAPwtGGXABHQwOVwFHCw0XE0wEVTAHBAgaQwEeQF9VHVoTChoGAhtIR1dADxNdGlAWERNJWQ8WBgsLRhdUVQoSAB4ZWUdBQBYMQgFuCxsWBRlCBAlAXxBfA1RDVgAeAUI6HgkMFA9MVw4YEg5ZDxYGCxU7TwNFGxsPSU9ZFxgHGEgPF1IMEQ8fVxdHTltcXRRPCE1YQwoAWQodDgQdD0xFHQEER1dAEBkHAUYXEFADBwRHV18AHhcIAQ9MRR0BBEdXXhEMEBE7WR9cClZbW1kPFgYLFUYXGEQDGE1JFFgRAj0WD0QGE1USAAcGSElPAxAQQilfCgwVSU9LBAERAEgPBVoGBD4JAFkRAgxHXlkERApYQwkHTAsJQF8QXwNUEg==";</script>
<script type="module" src="/player.js?v=29"></script></body></html>
"""#

    @Test func searchUsesAbsoluteLinksOnTheNewDomain() {
        let results = HiAnime.parseSearchResults(Self.searchPage)
        #expect(results.map(\.id) == ["frieren-beyond-journeys-end-481", "frieren-beyond-journeys-end-season-2-808"])
        #expect(results.map(\.title) == ["Frieren: Beyond Journey's End", "Frieren: Beyond Journey's End Season 2"])
        // the romanized name, for matching the show on other sources
        #expect(results.map(\.altTitles) == [["Sousou no Frieren"], ["Sousou no Frieren 2nd Season"]])
    }

    @Test func episodeListWithMultilineAnchors() {
        let episodes = HiAnime.parseEpisodes(Self.episodeList, slug: "frieren-beyond-journeys-end-481")
        #expect(episodes.map(\.number) == ["1", "2", "3"])
        #expect(episodes.map(\.id) == ["9227", "9228", "9229"])
    }

    @Test func serversGiveZokoAnimeThenZokoStream() {
        #expect(HiAnime.embedURLs(fromServers: Self.servers, mode: .sub).map(\.absoluteString) == [
            "https://zokoanime.video/stream/mal/52991/1/sub",
            "https://zokoanime.video/stream/mal/52991/1/sub?s=backup",
        ])
        #expect(HiAnime.embedURLs(fromServers: Self.servers, mode: .dub).map(\.absoluteString) == [
            "https://zokoanime.video/stream/mal/52991/1/dub",
            "https://zokoanime.video/stream/mal/52991/1/dub?s=backup",
        ])
        // HD-1 (megaplay) uses a different player and is never picked
        #expect(!HiAnime.embedURLs(fromServers: Self.servers, mode: .sub).contains { $0.host() == "megaplay.buzz" })
    }

    @Test func realEmbedBlobDecodesWithTheAniCliKey() throws {
        let embed = try #require(URL(string: "https://zokoanime.video/stream/mal/52991/1/sub"))
        let config = try #require(HiAnime.parseEmbedPage(Self.embedPage, relativeTo: embed))
        #expect(config.master.host() == "hls.dramahot.top")
        #expect(config.master.path().hasSuffix("/master.m3u8"))
        #expect(config.backup == nil)
        #expect(config.subtitles.count == 1)
        #expect(config.subtitles.first?.label == "English")
        #expect(config.subtitles.first?.isDefault == true)
        #expect(config.subtitles.first?.url.pathExtension == "vtt")
    }

    @Test func backupSourceResolvesAgainstTheEmbedHost() throws {
        // ZokoStream's config: same shape, plus a relative backup playlist
        let json = #"{"download_url":"/download/mal/52991/1/sub","src":"https://hls.dramahot.top/p/a/b/master.m3u8?v=1","edges":{"enabled":true,"ext":"jpg","hosts":[{"key":"1","base":"https://hls1.drama1.cfd"}]},"backup_src":"/api/stream/backup/83064/sub/master.m3u8?fb=https%3A%2F%2Fhls.dramahot.top%2Fp%2Fa%2Fb%2Fmaster.m3u8","subtitles":[{"lang":"en","label":"English","default":true,"src":"https://hls.dramahot.top/v/a/b/subs/x.vtt"}],"poster":"","sprite_vtt":"","chapters":[],"skip":null}"#
        let page = "<script>window.__P=\"\(Obfuscation.obfuscate(json))\";</script>"
        let embed = try #require(URL(string: "https://zokoanime.video/stream/mal/52991/1/sub?s=backup"))
        let config = try #require(HiAnime.parseEmbedPage(page, relativeTo: embed))
        #expect(config.master.absoluteString == "https://hls.dramahot.top/p/a/b/master.m3u8?v=1")
        #expect(config.backup?.host() == "zokoanime.video")
        #expect(config.backup?.path() == "/api/stream/backup/83064/sub/master.m3u8")
        // the thumbnail sprite / edge hosts aren't mistaken for subtitles
        #expect(config.subtitles.map(\.label) == ["English"])
    }

    @Test func playlistWithDisguisedSegments() throws {
        let master = "#EXTM3U\n#EXT-X-VERSION:4\n#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=640x360\n360/index.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720\n720/index.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=5300000,RESOLUTION=1920x1080\n1080/index.m3u8\n"
        let base = try #require(URL(string: "https://hls.dramahot.top/p/a/b/master.m3u8?v=1"))
        let variants = HLSMasterPlaylist.parse(master, baseURL: base).variants
        #expect(variants.map(\.label) == ["1080p", "720p", "360p"])
        #expect(variants.first?.url.absoluteString == "https://hls.dramahot.top/p/a/b/1080/index.m3u8")
    }

    @Test func subtitlesWithShortTimestampsAndBoldTags() {
        let vtt = "WEBVTT\n\n00:20.240 --> 00:29.210\n<b>Beyond Journey's End</b>\n\n01:29.980 --> 01:39.740\n<b>At the northernmost end of the continent,\nI arrived at the place that</b>\n"
        let cues = WebVTT.parse(vtt)
        #expect(cues.count == 2)
        #expect(cues.first?.text == "Beyond Journey's End")
        #expect(abs((cues.last?.start ?? 0) - 89.98) < 0.001)
        #expect(WebVTT.text(at: 95, in: cues) == "At the northernmost end of the continent,\nI arrived at the place that")
        #expect(WebVTT.text(at: 50, in: cues) == nil)
    }
}

@Suite("AniSkip selection")
struct AniSkipSelectionTests {
    /// api.aniskip.com/v2/skip-times/52991/1 on 2026-12-06: the "mixed-op" was submitted for a
    /// 1470 s cut; the stream hianime serves is 1559.92 s, which matches the plain "op".
    static let response = #"{"found":true,"results":[{"interval":{"startTime":3.221,"endTime":93.221},"skipType":"op","skipId":"c2cacbe5","episodeLength":1559.949},{"interval":{"startTime":1417.135,"endTime":1507.135},"skipType":"ed","skipId":"92965d0e","episodeLength":1510.102},{"interval":{"startTime":58.713,"endTime":148.713},"skipType":"mixed-op","skipId":"6d856a3b","episodeLength":1470}],"message":"Successfully found skip times","statusCode":200}"#

    @Test func picksTheSubmissionMatchingTheStreamLength() {
        let all = AniSkip.decode(Data(Self.response.utf8))
        #expect(all.count == 3)
        let picked = AniSkip.select(all, duration: 1559.92)
        #expect(picked.map(\.kind) == [.opening, .ending])
        #expect(picked.first?.start == 3.221)
    }

    @Test func prefersPlainKindsBeforeTheDurationIsKnown() {
        let picked = AniSkip.select(AniSkip.decode(Data(Self.response.utf8)), duration: 0)
        #expect(picked.map(\.kind) == [.opening, .ending])
    }

    @Test func dropsCutsThatDontMatch() {
        // a 46-minute double episode shouldn't use 24-minute timestamps
        let picked = AniSkip.select(AniSkip.decode(Data(Self.response.utf8)), duration: 2760)
        #expect(picked.isEmpty)
        // intervals missing a source length are kept
        let unknown = [AniSkip.Interval(kind: .recap, start: 0, end: 60)]
        #expect(AniSkip.select(unknown, duration: 2760) == unknown)
    }
}

@Suite("site address", .serialized)
struct SiteAddressTests {
    @Test func normalizesWhatPeopleType() {
        #expect(SiteAddress.normalized("hianime.fm")?.absoluteString == "https://hianime.fm")
        #expect(SiteAddress.normalized(" https://HiAnime.fm/home?x=1 ")?.absoluteString == "https://hianime.fm")
        #expect(SiteAddress.normalized("hianime.fm:8443")?.absoluteString == "https://hianime.fm:8443")
        #expect(SiteAddress.normalized("") == nil)
        #expect(SiteAddress.normalized("not a host") == nil)
    }

    @Test func followsAMoveFromTheCurrentHostOnly() throws {
        for source in Source.allCases { SiteAddress.reset(source) }
        defer { for source in Source.allCases { SiteAddress.reset(source) } }
        #expect(SiteAddress.currentHost(for: .hianime) == "hianime.fm")
        #expect(SiteAddress.currentHost(for: .miruro) == "miruro.cx")

        // a CDN redirect elsewhere doesn't move any source
        let cdn = try #require(URL(string: "https://cdn.example.com/a"))
        let otherCDN = try #require(URL(string: "https://cdn2.example.com/a"))
        SiteAddress.follow(from: cdn, to: otherCDN)
        #expect(SiteAddress.currentHost(for: .hianime) == "hianime.fm")

        // the site moving on again (as hianime.at did to hianime.fm)
        let old = try #require(URL(string: "https://hianime.fm/search?keyword=x"))
        let moved = try #require(URL(string: "https://hianime.example/search?keyword=x"))
        SiteAddress.follow(from: old, to: moved)
        #expect(SiteAddress.current(for: .hianime).absoluteString == "https://hianime.example")
        #expect(HiAnime.base.host() == "hianime.example")
        // only the source that moved
        #expect(SiteAddress.currentHost(for: .miruro) == "miruro.cx")

        SiteAddress.set("https://miruro.example:8443/home", for: .miruro)
        #expect(Miruro.base.absoluteString == "https://miruro.example:8443")
        SiteAddress.set("", for: .miruro)
        #expect(Miruro.base.absoluteString == "https://miruro.cx")
    }
}
