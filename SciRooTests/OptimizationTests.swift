import Foundation
import Testing
import UIKit
@testable import SciRoo

@Suite("Timed cache")
struct TimedCacheTests {
    @Test func keepsValuesForItsLifetime() {
        let cache = TimedCache<Int>(lifetime: 60)
        let start = Date(timeIntervalSince1970: 1_000)
        cache.store(7, for: "a", now: start)
        #expect(cache.value(for: "a", now: start.addingTimeInterval(59)) == 7)
        #expect(cache.value(for: "a", now: start.addingTimeInterval(61)) == nil)
        // an expired entry is gone for good
        #expect(cache.value(for: "a", now: start) == nil)
    }

    @Test func removeAndMissingKeys() {
        let cache = TimedCache<String>()
        cache.store("x", for: "k")
        #expect(cache.value(for: "k") == "x")
        cache.remove("k")
        #expect(cache.value(for: "k") == nil)
        #expect(cache.value(for: "never") == nil)
    }

    @Test func staysWithinItsLimit() {
        let cache = TimedCache<Int>(lifetime: 600, limit: 8)
        let start = Date(timeIntervalSince1970: 1_000)
        for index in 0..<20 {
            cache.store(index, for: "k\(index)", now: start.addingTimeInterval(Double(index)))
        }
        let now = start.addingTimeInterval(30)
        let kept = (0..<20).filter { cache.value(for: "k\($0)", now: now) != nil }
        #expect(kept.count <= 8)
        // the newest always survives
        #expect(kept.contains(19))
        #expect(!kept.contains(0))
    }
}

@Suite("Parallel fallback")
struct FirstSuccessTests {
    struct Failure: Error {}

    @Test func earlierAttemptWinsEvenWhenSlower() async {
        let attempts: [@Sendable () async throws -> String?] = [
            {
                try await Task.sleep(for: .milliseconds(150))
                return "first"
            },
            { "second" },
        ]
        let result = await Catalog.firstSuccess(attempts)
        #expect(result.value == "first")
        #expect(result.errors.isEmpty)
    }

    @Test func skipsFailuresAndEmptyAnswers() async {
        let attempts: [@Sendable () async throws -> Int?] = [
            { throw Failure() },
            { nil },
            { 3 },
            { 4 },
        ]
        let result = await Catalog.firstSuccess(attempts)
        #expect(result.value == 3)
        #expect(result.errors.count == 1)
    }

    @Test func doesNotWaitForLaterAttempts() async {
        let attempts: [@Sendable () async throws -> Int?] = [
            { 1 },
            {
                // cancelled once the first has answered
                try await Task.sleep(for: .seconds(30))
                return 2
            },
        ]
        let clock = ContinuousClock()
        let started = clock.now
        let result = await Catalog.firstSuccess(attempts)
        #expect(result.value == 1)
        #expect(clock.now - started < .seconds(10))
    }

    @Test func nothingFoundReturnsEveryError() async {
        let attempts: [@Sendable () async throws -> Int?] = [
            { throw Failure() },
            { nil },
            { throw Failure() },
        ]
        let result = await Catalog.firstSuccess(attempts)
        #expect(result.value == nil)
        #expect(result.errors.count == 2)
        let none = await Catalog.firstSuccess([@Sendable () async throws -> Int?]())
        #expect(none.value == nil)
        #expect(none.errors.isEmpty)
    }
}

@Suite("Merging search results")
struct FastMergeTests {
    @Test func mergeMatchesPairwiseRule() {
        let hianime = [
            Anime(id: "one-piece-100", title: "One Piece", source: .hianime, path: "/one-piece-100", malID: 21),
            Anime(id: "frieren-18542", title: "Frieren: Beyond Journey's End", source: .hianime, path: "/frieren-18542"),
        ]
        let heaven = [
            Anime(id: "animeheaven:fr", title: "Frieren: Beyond Journey’s End", source: .animeheaven),
            Anime(id: "animeheaven:op", title: "One Piece", source: .animeheaven),
            Anime(id: "animeheaven:other", title: "Something Else", source: .animeheaven),
        ]
        let merged = Catalog.merge([hianime, heaven])
        #expect(merged.count == 3)
        #expect(merged.map(\.title).contains("Something Else"))
        let frieren = merged.first { $0.id == "frieren-18542" }
        #expect(frieren?.sources.contains(.animeheaven) == true)
        // two shows from the same source never merge
        let same = Catalog.merge([[Anime(id: "a", title: "Same", source: .hianime),
                                   Anime(id: "b", title: "Same", source: .hianime)]])
        #expect(same.count == 2)
    }
}

@Suite("Image sizes")
struct ImageBucketTests {
    @Test func sizesSnapToSteps() {
        #expect(ImagePipeline.bucket(forPixels: 0) == 160)
        #expect(ImagePipeline.bucket(forPixels: 100) == 160)
        #expect(ImagePipeline.bucket(forPixels: 161) == 320)
        #expect(ImagePipeline.bucket(forPixels: 336) == 480)
    }

    @Test func downsamplesToTheLongerSide() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600), format: format)
        let data = renderer.pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        }
        let image = try #require(ImagePipeline.downsample(data, maxPixels: 160))
        #expect(max(image.size.width, image.size.height) <= 160)
        #expect(ImagePipeline.downsample(Data("not an image".utf8), maxPixels: 160) == nil)
    }
}
