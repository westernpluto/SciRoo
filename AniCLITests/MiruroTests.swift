import Foundation
import Testing
@testable import AniCLI

/// Miruro inlines its data as a JavaScript object literal (SvelteKit + devalue). These fixtures
/// follow the shape ani-cli 5.2.1's sed expressions read (`items:[…],entityItems:`,
/// `number:N`, `tracks:[{track:…{provider:…{server:…streams:[…]}}}],config:`). They were
/// written from that code, not captured: Miruro answers this build machine with a Cloudflare check.
@Suite("Miruro")
struct MiruroTests {
    static let pageURL = URL(string: "https://miruro.cx/watch/154587/x?ep=1")!

    static let searchPage = #"""
    <!doctype html><html><head><title>Search · Miruro</title></head><body>
    <script>__sveltekit_1x={base:"",env:{}};const data=[null,{type:"data",data:{
    trending:{items:[{id:"t1",external_ids:{anilist:["1"]},title:{english:"Trending Show"},format:"TV"}]},
    query:"frieren",page:1,items:[{id:"154587",slug:"sousou-no-frieren",external_ids:{anilist:["154587"],mal:["52991"],kitsu:["46474"]},title:{romaji:"Sousou no Frieren",english:"Frieren: Beyond Journey's End",native:"葬送のフリーレン"},format:"TV",episodes:28},{id:"182255",external_ids:{anilist:["182255"],mal:["59978"]},title:{romaji:"Sousou no Frieren 2nd Season",english:null},format:"TV"},{id:"x99",external_ids:{},title:{romaji:"Frieren & Friends",english:""},format:"ONA"},{id:"154587",external_ids:{anilist:["154587"]},title:{english:"Duplicate"}}],entityItems:[{id:"zzz",title:{english:"Not A Result"}}]},uses:{}}];</script>
    </body></html>
    """#

    static let watchPage = #"""
    <!doctype html><html><body><script>
    const data=(function(a,b){a[0]={language:"es",label:"Español",file:"https://subs.example/es.vtt"};a[1]={language:"en",label:"English",file:"https://subs.example/en.vtt",default:true};b.number=3;
    return [null,{type:"data",data:{anime:{id:"154587",totalEpisodes:28},episodes:[{number:1,title:"The Journey's End"},{number:2,title:"It Didn't Have to Be Magic..."},{number:2.5,title:"Recap"},{episode_number:99}],
    tracks:[{track:"ssub",providers:[]},{track:"sub",providers:[
      {provider:"zoro",subtitles:a,servers:[
        {server:"hd-1",headers:{Referer:"https://megacloud.example/",Origin:"https://megacloud.example"},streams:[{url:"https://cdn1.example/hls/abc/master.m3u8",format:"hls"}]},
        {server:"hd-2",headers:{Referer:"https://other.example/embed/"},streams:[{url:"//cdn2.example/v/master.m3u8",format:"hls"}]}]},
      {provider:"kiwi",subtitles:[{language:"en-US",label:"English",file:"/subs/kiwi-en.vtt"},{kind:"thumbnails",file:"/thumbs.vtt",label:"thumbs"}],servers:[
        {server:"kwik",headers:{Referer:"https://kwik.example/"},streams:[{url:"https://kwik.example/v/720.mp4",format:"mp4",quality:"720p"},{url:"https://kwik.example/v/1080.mp4",format:"mp4",quality:"1080p"}]}]}]},
     {track:"dub",providers:[{provider:"zoro",servers:[{server:"hd-1",headers:{Referer:"https://megacloud.example/"},streams:[{url:"https://cdn1.example/hls/dub/master.m3u8",format:"hls"}]}]}]}],
    config:{autoplay:true}},uses:{}}]}(Array(2),{}));
    </script></body></html>
    """#

    @Test func searchReadsTheResultListAndKeysOnAniList() {
        let results = Miruro.parseSearchResults(Self.searchPage)
        #expect(results.map(\.id) == ["miruro:154587", "miruro:182255", "miruro:x99"])
        #expect(results.map(\.title) == ["Frieren: Beyond Journey's End", "Sousou no Frieren 2nd Season", "Frieren & Friends"])
        #expect(results.map(\.path) == ["154587", "182255", "x99"])
        #expect(results.map(\.malID) == [52991, 59978, nil])
        #expect(results.allSatisfy { $0.source == .miruro })
    }

    @Test func episodesFromInlineAndHoistedNumbers() {
        let episodes = Miruro.parseEpisodes(Self.watchPage)
        #expect(episodes.map(\.number) == ["1", "2", "2.5", "3"])
        #expect(episodes.map(\.id) == episodes.map(\.number))
    }

    @Test func subSourcesSkipEmptySoftsubAndKeepPageOrder() throws {
        let sources = Miruro.parseSources(Self.watchPage, mode: .sub, pageURL: Self.pageURL, malID: 52991)
        #expect(sources.map(\.server) == ["zoro · hd-1", "zoro · hd-2", "kiwi · kwik", "kiwi · kwik"])
        #expect(sources.map(\.master.absoluteString) == [
            "https://cdn1.example/hls/abc/master.m3u8",
            "https://cdn2.example/v/master.m3u8",
            "https://kwik.example/v/720.mp4",
            "https://kwik.example/v/1080.mp4",
        ])
        #expect(sources.allSatisfy { $0.malID == 52991 })

        // HLS servers are verified later; direct files carry their quality
        #expect(sources[0].variants.isEmpty)
        #expect(sources[3].variants.first?.height == 1080)

        // headers: explicit Origin, or derived from the Referer
        #expect(sources[0].httpHeaders == ["Referer": "https://megacloud.example/", "Origin": "https://megacloud.example"])
        #expect(sources[1].httpHeaders == ["Referer": "https://other.example/embed/", "Origin": "https://other.example"])
    }

    @Test func hoistedSubtitlesPutEnglishFirstAsDefault() throws {
        let sources = Miruro.parseSources(Self.watchPage, mode: .sub, pageURL: Self.pageURL)
        let zoro = try #require(sources.first)
        #expect(zoro.subtitles.map(\.label) == ["English", "Español"])
        #expect(zoro.subtitles.map(\.isDefault) == [true, false])
        #expect(zoro.subtitleURL?.absoluteString == "https://subs.example/en.vtt")

        // inline list: relative file resolved against the page, thumbnails left out
        let kiwi = try #require(sources.last)
        #expect(kiwi.subtitles.map(\.url.absoluteString) == ["https://miruro.cx/subs/kiwi-en.vtt"])
        #expect(kiwi.subtitles.first?.isDefault == true)
    }

    @Test func dubTrack() {
        let sources = Miruro.parseSources(Self.watchPage, mode: .dub, pageURL: Self.pageURL)
        #expect(sources.map(\.master.absoluteString) == ["https://cdn1.example/hls/dub/master.m3u8"])
        #expect(sources.first?.subtitles.isEmpty == true)
    }

    @Test func noTracksMeansNoSources() {
        #expect(Miruro.parseSources("<html>nothing here</html>", mode: .sub, pageURL: Self.pageURL).isEmpty)
        #expect(Miruro.parseSearchResults("<html>nothing here</html>").isEmpty)
    }
}

@Suite("JavaScript literals")
struct JSLiteralTests {
    @Test func devalueStyleValues() throws {
        let value = try #require(JSLiteral.parse(#"{a:1,"b c":'x\'y',n:-2.5e1,t:true,u:void 0,nil:null,arr:[1,,3,],r:ref[0],d:new Date(1700000000000),s:"é😀\x41\/",nested:{deep:[{k:"v"}]}}"#))
        #expect(value["a"] == .number(1))
        #expect(value["b c"]?.string == "x'y")
        #expect(value["n"] == .number(-25))
        #expect(value["t"]?.bool == true)
        #expect(value["u"] == .null)
        #expect(value["nil"] == .null)
        #expect(value["arr"]?.array == [.number(1), .null, .number(3)])
        #expect(value["r"] == .reference("ref[0]"))
        #expect(value["d"] == .reference("new Date(1700000000000)"))
        #expect(value["s"]?.string == "é😀A/")
        #expect(value.first("k")?.string == "v")
        #expect(JSValue.number(52991).string == "52991")
    }

    @Test func valuesAfterAKeyRespectWordBoundaries() {
        let text = #"{entityitems:[9],items:[1,2],x:{items:[3]}}"#
        let found = JSLiteral.values(after: "items:", in: text)
        #expect(found.map { $0.value } == [.array([.number(1), .number(2)]), .array([.number(3)])])
        #expect(found.first?.following.hasPrefix(",x:") == true)
    }

    @Test func hoistedArrays() {
        let text = #"(function(a){a[1]={v:2};a[0]={v:1};aa[0]={v:9};return a}(Array(2)))"#
        #expect(JSLiteral.hoistedArray(named: "a", in: text) == [.object(["v": .number(1)]), .object(["v": .number(2)])])
    }

    @Test func malformedInputFailsQuietly() {
        #expect(JSLiteral.parse("{a:") == nil)
        #expect(JSLiteral.parse("[1,2") == nil)
        #expect(JSLiteral.parse(String(repeating: "[", count: 1000)) == nil)
    }
}

@Suite("Sources and stored shows")
struct SourceModelTests {
    @Test func historySavedBeforeSourcesExistedIsHiAnime() throws {
        let old = Data(#"{"id":"one-piece-100","title":"One Piece"}"#.utf8)
        let anime = try JSONDecoder().decode(Anime.self, from: old)
        #expect(anime.source == .hianime)
        #expect(anime.path == nil)
        #expect(anime.malID == nil)
    }

    @Test func miruroShowsRoundTrip() throws {
        let anime = Anime(id: "miruro:154587", title: "Frieren", source: .miruro, path: "154587", malID: 52991)
        let decoded = try JSONDecoder().decode(Anime.self, from: JSONEncoder().encode(anime))
        #expect(decoded == anime)
    }

    @Test func streamHeadersSkipEmptyValues() {
        let url = URL(string: "https://cdn.example/master.m3u8")!
        #expect(StreamInfo(master: url, variants: [], referer: "", subtitles: [], malID: nil).httpHeaders.isEmpty)
        #expect(StreamInfo(master: url, variants: [], referer: "https://a.example/", subtitles: [], malID: nil,
                           origin: "https://a.example").httpHeaders.count == 2)
    }
}
