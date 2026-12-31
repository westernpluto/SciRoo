import Foundation
import Testing
@testable import SciRoo

/// SciRoo's subtitles as a track of the stream: the playlists, the file, and the stream's clock.
@Suite("Subtitle track")
struct SubtitleTrackFileTests {
    private func track(_ copy: Int) -> URL { URL(string: "http://127.0.0.1:9/c/t1/track-\(copy).m3u8")! }
    private let home = URL(string: "https://host.example/a/b/master.m3u8?v=1")!

    @Test func addedToAMaster() {
        let text = "#EXTM3U\n#EXT-X-VERSION:4\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"a\",NAME=\"Japanese\",URI=\"ja/audio.m3u8\"\n#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,CODECS=\"avc1.4d401e,mp4a.40.2\",AUDIO=\"a\"\n360/index.m3u8?t=2\n#EXT-X-STREAM-INF:BANDWIDTH=4000000,AUDIO=\"a\"\n/c/1080.m3u8\n"
        let lines = SubtitleTrackFile.master(text, url: home, track: track).split(separator: "\n").map(String.init)
        #expect(lines.first == "#EXTM3U")
        #expect(lines.filter { $0.contains("TYPE=SUBTITLES") }.count == SubtitleTrackFile.copies)
        #expect(lines.filter { $0.contains("TYPE=SUBTITLES") }.allSatisfy { $0.contains("DEFAULT=NO,AUTOSELECT=NO") && $0.contains("GROUP-ID=\"sciroo\"") })
        #expect(lines.filter { $0.hasPrefix("#EXT-X-STREAM-INF:") }.allSatisfy { $0.contains("SUBTITLES=\"sciroo\"") && $0.contains("AUDIO=\"a\"") })
        #expect(lines.contains("https://host.example/a/b/360/index.m3u8?t=2") && lines.contains("https://host.example/c/1080.m3u8"))
        #expect(lines.contains { $0.contains("https://host.example/a/b/ja/audio.m3u8") })
        #expect(lines.contains { $0.contains("CODECS=\"avc1.4d401e,mp4a.40.2\"") })
    }

    /// One with subtitles of its own keeps them: the track joins their group.
    @Test func besideTheStreamsOwn() {
        let text = "#EXTM3U\n#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID=\"s\",NAME=\"English\",LANGUAGE=\"en\",URI=\"en.m3u8\"\n#EXT-X-STREAM-INF:BANDWIDTH=1,SUBTITLES=\"s\"\nv.m3u8\n"
        let master = SubtitleTrackFile.master(text, url: home, track: track)
        #expect(master.contains("NAME=\"English\"") && master.contains("GROUP-ID=\"s\",NAME=\"SciRoo 1\"") && !master.contains("\"sciroo\""))
    }

    /// A single quality, whose address is its media playlist: it's given a master.
    @Test func aStreamWithoutAMaster() {
        let master = SubtitleTrackFile.master("#EXTM3U\n#EXTINF:6,\ns0.ts\n#EXT-X-ENDLIST\n", url: home, track: track)
        #expect(master.contains("#EXT-X-STREAM-INF:") && master.contains("\n" + home.absoluteString + "\n") && !master.contains("s0.ts"))
    }

    @Test func theFile() {
        var sign = SubtitleLook.standard
        sign.position = .init(x: 0.2, y: 0.3)
        var thought = SubtitleLook.standard
        thought.italic = true
        let cues = [WebVTT.Cue(start: 61.5, end: 63, text: "Tom & <Jerry>\nrun"), WebVTT.Cue(start: 61.5, end: 63, text: "Tom & <Jerry>\nrun"), WebVTT.Cue(start: 5, end: 7, text: "Hm.", look: thought),
                    WebVTT.Cue(start: 6, end: 9, text: "BAKERY", look: sign), WebVTT.Cue(start: 3700, end: 3701, text: "Late"), WebVTT.Cue(start: 0.2, end: 0.5, text: "Gone")]
        let file = SubtitleTrackFile.file(cues, delay: -0.5, clock: 126_000)
        #expect(file.hasPrefix("WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:126000,LOCAL:00:00:00.000\n\n00:00:04.500 --> 00:00:06.500\n<i>Hm.</i>\n\n"))
        #expect(file.contains("00:01:01.000 --> 00:01:02.500\nTom &amp; &lt;Jerry&gt;\nrun\n"))
        #expect(file.components(separatedBy: "Tom").count == 2) // drawn in two layers, said once
        #expect(!file.contains("BAKERY") && !file.contains("Gone") && file.contains("01:01:39.500 --> 01:01:40.500\nLate"))
        // a file of nothing but placed lines keeps them
        #expect(SubtitleTrackFile.file([WebVTT.Cue(start: 6, end: 9, text: "BAKERY", look: sign)], delay: 0, clock: 0).contains("BAKERY"))
        #expect(SubtitleTrackFile.playlist(file: "track-0.vtt", seconds: 1420.4).contains("#EXT-X-TARGETDURATION:1421\n"))
    }

    @Test func firstSegments() throws {
        let plain = try #require(StreamClock.firstSegment("#EXTM3U\n#EXTINF:6,\nseg-1.ts\n#EXTINF:6,\nseg-2.ts\n", url: home))
        #expect(plain.segment.absoluteString == "https://host.example/a/b/seg-1.ts" && plain.range == nil && plain.header == nil)
        let one = try #require(StreamClock.firstSegment("#EXTM3U\n#EXT-X-MAP:URI=\"i.mp4\"\n#EXTINF:6,\n#EXT-X-BYTERANGE:1000@500\nall.mp4\n", url: home))
        #expect(one.range == 500...1499 && one.header?.lastPathComponent == "i.mp4")
        #expect(StreamClock.firstSegment("#EXTM3U\n", url: home) == nil)
    }

    /// The earliest of the picture's and the sound's first timestamps.
    @Test func aTransportStreamsClock() {
        func packet(pid: Int, stream: UInt8, stamp: Int64) -> [UInt8] {
            var bytes: [UInt8] = [0x47, 0x40 | UInt8(pid >> 8), UInt8(pid & 0xFF), 0x10, 0, 0, 1, stream, 0, 0, 0x80, 0x80, 5]
            bytes += [0x21 | UInt8(stamp >> 29 & 0xE), UInt8(stamp >> 22 & 0xFF), UInt8(stamp >> 14 & 0xFE) | 1, UInt8(stamp >> 7 & 0xFF), UInt8(stamp << 1 & 0xFE) | 1]
            return bytes + Array(repeating: 0xFF, count: 188 - bytes.count)
        }
        let table: [UInt8] = [0x47, 0x40, 0, 0x10] + Array(repeating: 0, count: 184)
        let segment = Data(table + packet(pid: 256, stream: 0xE0, stamp: 5_900_007_200) + packet(pid: 257, stream: 0xC0, stamp: 5_900_000_000) + packet(pid: 256, stream: 0xE0, stamp: 5_900_003_600))
        #expect(StreamClock.start(of: segment, header: nil) == 5_900_000_000)
        #expect(StreamClock.start(of: Data(repeating: 7, count: 4000), header: nil) == nil) // encrypted, say
    }

    @Test func aFragmentsClock() {
        func box(_ kind: String, _ inside: [UInt8]) -> [UInt8] {
            let size = inside.count + 8
            return [UInt8(size >> 24 & 0xFF), UInt8(size >> 16 & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size & 0xFF)] + Array(kind.utf8) + inside
        }
        func four(_ value: Int) -> [UInt8] { [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)] }
        func track(_ id: Int, scale: Int) -> [UInt8] {
            box("trak", box("tkhd", four(0) + four(0) + four(0) + four(id) + four(0)) + box("mdia", box("mdhd", four(0) + four(0) + four(0) + four(scale) + four(0))))
        }
        let header = Data(box("ftyp", four(0)) + box("moov", track(1, scale: 24_000) + track(2, scale: 48_000)))
        func part(_ id: Int, at time: Int) -> [UInt8] { box("traf", box("tfhd", four(0) + four(id)) + box("tfdt", [1, 0, 0, 0] + four(0) + four(time))) }
        let segment = Data(box("styp", four(0)) + box("moof", box("mfhd", four(0) + four(1)) + part(1, at: 48_048) + part(2, at: 96_000)) + box("mdat", four(9)))
        #expect(StreamClock.start(of: segment, header: header) == 180_000)
        #expect(StreamClock.start(of: segment, header: Data()) == nil)
    }
}
