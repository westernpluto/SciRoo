import Foundation
import Testing
@testable import SciRoo

@Suite("Sub is the original audio, Dub the English")
struct AudioLanguageTests {
    /// Sasaki and Peeps Season 2's dub stream (2026-12-10): both audio tracks, English the
    /// default. Played as it comes, Sub was English.
    static let dualAudio = """
    #EXTM3U
    #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Japanese",LANGUAGE="ja",DEFAULT=NO,AUTOSELECT=YES,URI="aud/a0/index.m3u8"
    #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="English",LANGUAGE="en",DEFAULT=YES,AUTOSELECT=YES,URI="aud/a1/index.m3u8"
    #EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1920x1080,AUDIO="aud"
    v1080/index.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=1280x720,AUDIO="aud"
    v720/index.m3u8
    """

    @Test func readsTheDeclaredAudio() {
        let master = HLSMasterPlaylist.parse(Self.dualAudio, baseURL: URL(string: "https://hls.example/p/1/master.m3u8")!)
        #expect(master.variants.map(\.height) == [1080, 720])
        #expect(master.audio.map(\.language) == ["ja", "en"])
        #expect(master.audio.map(\.name) == ["Japanese", "English"])
        #expect(master.audio.map(\.isDefault) == [false, true])
        // most streams carry their audio inside the video: nothing declared
        let plain = HLSMasterPlaylist.parse("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1,RESOLUTION=1280x720\nv.m3u8", baseURL: URL(string: "https://a.example/m.m3u8")!)
        #expect(plain.audio.isEmpty)
    }

    /// Whatever the stream's default, Sub takes the Japanese track and Dub the English one.
    @Test func eachModeTakesItsTrack() {
        let tracks = HLSMasterPlaylist.parse(Self.dualAudio, baseURL: URL(string: "https://hls.example/m.m3u8")!).audio
        #expect(AudioLanguage.pick(tracks, for: .sub) == 0)
        #expect(AudioLanguage.pick(tracks, for: .dub) == 1)
        let reversed = Array(tracks.reversed())
        #expect(AudioLanguage.pick(reversed, for: .sub) == 1)
        #expect(AudioLanguage.pick(reversed, for: .dub) == 0)
    }

    @Test func languagesByTagOrName() {
        func spoken(_ language: String?, _ name: String?) -> AudioLanguage.Spoken {
            AudioLanguage.spoken(.init(language: language, name: name))
        }
        #expect(spoken("ja", nil) == .japanese)
        #expect(spoken("jpn", nil) == .japanese)
        #expect(spoken("ja-JP", nil) == .japanese)
        #expect(spoken("en-US", nil) == .english)
        #expect(spoken("eng", "Track 2") == .english)
        #expect(spoken(nil, "Japanese") == .japanese)
        #expect(spoken("und", "日本語") == .japanese)
        #expect(spoken(nil, "English") == .english)
        #expect(spoken("zh", "Chinese") == .other)
        #expect(spoken(nil, "Spanish Dub") == .other)
        #expect(spoken(nil, "Track 1") == .unknown)
        #expect(spoken(nil, nil) == .unknown)
    }

    /// A donghua's Sub is its Chinese audio, not English; with nothing told apart, no choice.
    @Test func theShowsOwnLanguageAndNoGuessing() {
        let donghua = [AudioLanguage.Track(language: "en", name: "English"), .init(language: "zh", name: "Chinese")]
        #expect(AudioLanguage.pick(donghua, for: .sub) == 1)
        #expect(AudioLanguage.pick(donghua, for: .dub) == 0)
        let unnamed = [AudioLanguage.Track(name: "Track 1"), .init(name: "Track 2")]
        #expect(AudioLanguage.pick(unnamed, for: .sub) == nil)
        #expect(AudioLanguage.pick(unnamed, for: .dub) == nil)
        #expect(AudioLanguage.pick([AudioLanguage.Track(language: "ja")], for: .dub) == nil)
    }

    /// A server whose declared audio is only the other mode's is filed under the wrong one.
    @Test func mixedUpServersGiveThemselvesAway() {
        let english = [AudioLanguage.Track(language: "en", name: "English")]
        let japanese = [AudioLanguage.Track(language: "ja", name: "Japanese")]
        let both = japanese + english
        #expect(AudioLanguage.contradicts(english, mode: .sub))
        #expect(!AudioLanguage.contradicts(english, mode: .dub))
        #expect(AudioLanguage.contradicts(japanese, mode: .dub))
        #expect(!AudioLanguage.contradicts(japanese, mode: .sub))
        #expect(!AudioLanguage.contradicts(both, mode: .sub))
        #expect(!AudioLanguage.contradicts(both, mode: .dub))
        #expect(!AudioLanguage.contradicts([], mode: .sub)) // nothing declared says nothing
        #expect(!AudioLanguage.contradicts([AudioLanguage.Track(name: "Track 1")], mode: .dub))
    }

    @Test func linksThatNameTheirMode() {
        func named(_ link: String) -> AudioMode? { AudioLanguage.suggestedMode(of: URL(string: link)!) }
        #expect(named("https://cdn.example/anime/123/dub/1080/index.m3u8") == .dub)
        #expect(named("https://cdn.example/anime/123/sub/1080/index.m3u8") == .sub)
        #expect(named("https://cdn.example/watch/show-dubbed-ep-1.m3u8") == .dub)
        #expect(named("https://zokoanime.video/stream/mal/1/2/dub") == .dub)
        #expect(named("https://cdn.example/p/abc/master.m3u8?v=1") == nil)
        #expect(named("https://cdn.example/subtitles/dubai/master.m3u8") == nil) // not the words
        #expect(named("https://sub.example.com/v/master.m3u8") == nil) // the host isn't the link's path
    }

    /// Miruro: a "sub" server whose link is a dub's is left out of Sub (and kept for Dub).
    @Test func miruroLeavesOutServersFiledWrong() {
        let page = #"""
        <script>const data = {tracks:[{track:"sub",data:{provider:"kiwi",servers:[{server:"one",headers:{Referer:"https://kwik.example/"},streams:[{url:"https://cdn.example/a/dub/master.m3u8",format:"hls"}]},{server:"two",headers:{Referer:"https://kwik.example/"},streams:[{url:"https://cdn.example/a/sub/master.m3u8",format:"hls"}]}]}},{track:"dub",data:{provider:"kiwi",servers:[{server:"one",headers:{Referer:"https://kwik.example/"},streams:[{url:"https://cdn.example/a/dub/master.m3u8",format:"hls"}]}]}}],config:{}};</script>
        """#
        let sub = Miruro.parseSources(page, mode: .sub)
        #expect(sub.map(\.master.absoluteString) == ["https://cdn.example/a/sub/master.m3u8"])
        let dub = Miruro.parseSources(page, mode: .dub)
        #expect(dub.map(\.master.absoluteString) == ["https://cdn.example/a/dub/master.m3u8"])
    }

    @Test func noSourceWithTheAudioSaysSo() {
        #expect(ProviderError.noSources(.sub).localizedDescription == "No source has this episode subbed.")
        #expect(ProviderError.noSources(.dub).localizedDescription == "No source has this episode dubbed.")
    }
}
