import Foundation
import Testing
@testable import SciRoo

/// AnimeHeaven and AnimeGG pages captured on 2026-12-07, trimmed (markup unchanged).
@Suite("AnimeHeaven")
struct AnimeHeavenTests {
    static let search = #"""
<div class='info3 bc1'><div class='similarimg'><div class='p1'><a href='anime.php?ak2gr'><img class='coverimg' src='image.php?z4mfi' alt='Frieren: Beyond Journey&#039;s End' loading='lazy'></a><div class='similarname c'><a href='anime.php?ak2gr' class='c'>Frieren: Beyond Journey&#039;s End</a></div></div></div><div class='similarimg'><div class='p1'><a href='anime.php?hgj3i'><img class='coverimg' src='image.php?neiap' alt='Frieren: Beyond Journey&#039;s End Season 2' loading='lazy'></a><div class='similarname c'><a href='anime.php?hgj3i' class='c'>Frieren: Beyond Journey&#039;s End Season 2</a></div></div></div></div></div>
"""#

    static let show = #"""
<div class='info bc1'>
<div class='infoimg'><img class='posterimg' src='https://animeheaven.me/image.php?wdjis' alt='Frieren: Beyond Journey&#039;s End Anime Poster' width='320' height='480'></div><div class='infodiv'>
<div class='infotitle c'>Frieren: Beyond Journey&#039;s End</div>
<div class='infotitlejp c'>Sousou no Frieren</div>
<div class='infodes c'>Elf mage Frieren and her courageous fellow adventurers have defeated the Demon King and brought peace to the land. With the great struggle over, they all go their separate ways to live a quiet life. But as an elf, Frieren, nearly immortal, will long outlive the rest of her former party. How will she come to terms with the mortality of her friends? How can she find fulfillment in her own life, and can she learn to understand what life means to the humans around her? Frieren begins a new journey to find the answer.</div><div class='infotags c'>Tags: <a href='tags.php?tag=Adventure'><div class='boxitem bc2 c1'>Adventure</div></a><a href='tags.php?tag=Death Of A Loved One'><div class='boxitem bc2 c1'>Death Of A Loved One</div></a><a href='tags.php?tag=Elves'><div class='boxitem bc2 c1'>Elves</div></a><a href='tags.php?tag=Fantasy'><div class='boxitem bc2 c1'>Fantasy</div></a><a href='tags.php?tag=Magic'><div class='boxitem bc2 c1'>Magic</div></a><a href='tags.php?tag=Medieval'><div class='boxitem bc2 c1'>Medieval</div></a><a href='tags.php?tag=Non-human Protagonists'><div class='boxitem bc2 c1'>Non-human Protagonists</div></a><a href='tags.php?tag=Shounen'><div class='boxitem bc2 c1'>Shounen</div></a><a href='tags.php?tag=Suicide'><div class='boxitem bc2 c1'>Suicide</div></a><a href='tags.php?tag=Violence'><div class='boxitem bc2 c1'>Violence</div></a><a href='tags.php?tag=Based On A Manga'><div class='boxitem bc2 c1'>Based On A Manga</div></a></div><div class='infoyear c'>Episodes: <div class='inline c2'>28</div> Year: <div class='inline c2'>2023-2024</div> Score: <div class='inline c2'>9.3/10</div></div>
</div></div><div class='boldtext'> <div class='linetitle2 c2'><a class='c' id ="47edc338ae59c34cc3ea427c7f6871df" onclick='gatea( "47edc338ae59c34cc3ea427c7f6871df")' onmouseover='gateh( "47edc338ae59c34cc3ea427c7f6871df")'    href= 'gate.php'   
				><div class='trackep0 watch bc2'><div class='trackep watchb bc'><div class='watch1 bc c'>Episode</div><div  class= ' watch2 bc '  >28</div><div class='watch1 bc c'>324 d ago</div></div></div></a><a class='c' id ="0437d20b317e2834760f61c83f8c973a" onclick='gatea( "0437d20b317e2834760f61c83f8c973a")' onmouseover='gateh( "0437d20b317e2834760f61c83f8c973a")'    href= 'gate.php'   
				><div class='trackep0 watch bc2'><div class='trackep watchb bc'><div class='watch1 bc c'>Episode</div><div  class= ' watch2 bc '  >27</div><div class='watch1 bc c'>324 d ago</div></div></div></a><a class='c' id ="aaef295ca750e9bf2d7077cbc27df63d" onclick='gatea( "aaef295ca750e9bf2d7077cbc27df63d")' onmouseover='gateh( "aaef295ca750e9bf2d7077cbc27df63d")'    href= 'gate.php'   
				><div class='trackep0 watch bc2'><div class='trackep watchb bc'><div class='watch1 bc c'>Episode</div><div  class= ' watch2 bc '  >26</div><div class='watch1 bc c'>324 d ago</div></div></div></a><a class='c' id ="cd9a4996ea3e27887d22a26e6ce3113f" onclick='gatea( "cd9a4996ea3e27887d22a26e6ce3113f")' onmouseover='gateh( "cd9a4996ea3e27887d22a26e6ce3113f")'    href= 'gate.php'   
				><div class='trackep0 watch bc2'><div class='trackep watchb bc'><div class='watch1 bc c'>Episode</div><div  class= ' watch2 bc '  >1</div><div class='watch1 bc c'>324 d ago</div></div></div></a></div></div><script>var maxep=28; var dfkey="47edc338ae59c34cc3ea427c7f6871df";</script>
"""#

    static let gate = #"""
<html><body><video><source src='https://ct.animeheaven.me/video.mp4?2c523c8cd9cc129bd13fc7407fa81220&eed805517af9a226eed805517af9a226' type='video/mp4' onerror="xhr()"></video><video id='vid' onloadeddata='unm2()' onkeydown='arrows2()' class='videodiv' controls autoplay playsinline crossOrigin='anonymous' onerror="xhr4()">

<source src='https://cu.animeheaven.me/video.mp4?47edc338ae59c34cc3ea427c7f6871df&e88e5cbc8acce9db98655e607ec2dea7' type='video/mp4' onerror="xhr()" onstalled="xhr3()">
<source src='https://ct.animeheaven.me/video.mp4?47edc338ae59c34cc3ea427c7f6871df&e88e5cbc8acce9db98655e607ec2dea7&error' type='video/mp4' onerror="xhr()">
<source src='https://ck.animeheaven.me/video.mp4?47edc338ae59c34cc3ea427c7f6871df&e88e5cbc8acce9db98655e607ec2dea7&error2' type='video/mp4' onerror="xhr2()">
<source src='https://cu.animeheaven.me/video.mp4?47edc338ae59c34cc3ea427c7f6871df&e88e5cbc8acce9db98655e607ec2dea7' type='video/mp4'>
Your browser does not support HTML video.</video></body></html>
"""#

    /// The page as it came on 2026-12-13 (trimmed): a commented-out `&bot` source for this
    /// episode, a 15-second clip, ahead of the real mirrors.
    static let gateWithDecoy = #"""
<!-- <video><source src='https://ct.animeheaven.me/video.mp4?2c523c8cd9cc129bd13fc7407fa81220&eed805517af9a226eed805517af9a226' type='video/mp4' onerror="xhr()"></video>  --><!-- <video><source src='https://ct.animeheaven.me/video.mp4?cd9a4996ea3e27887d22a26e6ce3113f&bot' type='video/mp4' onerror="xhr()"></video>  --><h1 style='margin: 0;font-weight: normal;'><div class='linetitle3 c'><a href='anime.php?ak2gr' class='c2 ac2'>Frieren: Beyond Journey&#039;s End</a> Episode 1</div></h1>
<video id='vid' class='videodiv' controls autoplay playsinline crossOrigin='anonymous' onerror="xhr4()">
<source src='https://co.animeheaven.me/video.mp4?cd9a4996ea3e27887d22a26e6ce3113f&dd86360a3e4d6badf4f19ca4f5038cfe' type='video/mp4' onerror="xhr()" onstalled="xhr3()">
<source src='https://ct.animeheaven.me/video.mp4?cd9a4996ea3e27887d22a26e6ce3113f&dd86360a3e4d6badf4f19ca4f5038cfe&error' type='video/mp4' onerror="xhr()">
<source src='https://ck.animeheaven.me/video.mp4?cd9a4996ea3e27887d22a26e6ce3113f&dd86360a3e4d6badf4f19ca4f5038cfe&error2' type='video/mp4' onerror="xhr2()">
<source src='https://co.animeheaven.me/video.mp4?cd9a4996ea3e27887d22a26e6ce3113f&dd86360a3e4d6badf4f19ca4f5038cfe' type='video/mp4'>
Your browser does not support HTML video.</video>
"""#

    @Test func searchResults() {
        let results = AnimeHeaven.parseSearchResults(Self.search)
        #expect(results.map(\.id) == ["animeheaven:ak2gr", "animeheaven:hgj3i"])
        #expect(results.map(\.title) == ["Frieren: Beyond Journey's End", "Frieren: Beyond Journey's End Season 2"])
        #expect(results.map(\.path) == ["ak2gr", "hgj3i"])
        #expect(results.first?.poster?.absoluteString == "https://animeheaven.me/image.php?z4mfi")
        #expect(results.allSatisfy { $0.source == .animeheaven })
    }

    @Test func episodesAreKeyedAndSorted() {
        let episodes = AnimeHeaven.parseEpisodes(Self.show)
        #expect(episodes.map(\.number) == ["1", "26", "27", "28"])
        #expect(episodes.last?.id == "47edc338ae59c34cc3ea427c7f6871df")
        #expect(episodes.allSatisfy { $0.source == .animeheaven && $0.id.count == 32 })
    }

    @Test func gateListsThisEpisodesMirrorsOnly() {
        let key = "47edc338ae59c34cc3ea427c7f6871df"
        let mirrors = AnimeHeaven.parseVideoSources(Self.gate, key: key)
        #expect(!mirrors.isEmpty)
        #expect(mirrors.allSatisfy { $0.absoluteString.contains(key) })
        // the preview of another episode on the same page isn't picked up
        #expect(!mirrors.contains { $0.absoluteString.contains("2c523c8cd9cc129bd13fc7407fa81220") })
        // plain mirrors before the &error fallbacks
        #expect(mirrors.first?.absoluteString.contains("&error") == false)
        #expect(mirrors.first?.host() == "cu.animeheaven.me")
    }

    @Test func theClipForScrapersIsPassedOver() {
        let key = "cd9a4996ea3e27887d22a26e6ce3113f"
        let mirrors = AnimeHeaven.parseVideoSources(Self.gateWithDecoy, key: key)
        #expect(mirrors.map { $0.host() ?? "" } == ["co.animeheaven.me", "ct.animeheaven.me", "ck.animeheaven.me"])
        #expect(!mirrors.contains { $0.absoluteString.contains("&bot") })
        // even where it isn't in a comment
        let bare = Self.gateWithDecoy.replacingOccurrences(of: "<!--", with: "").replacingOccurrences(of: "-->", with: "")
        #expect(AnimeHeaven.parseVideoSources(bare, key: key) == mirrors)
        #expect(AnimeHeaven.withoutComments("a<!-- b -->c<!--d") == "ac")
    }
}

@Suite("AnimeGG")
struct AnimeGGTests {
    static let search = #"""
<div class="moose page"><a href="/series/sousou-no-frieren" class="mse">
              <div class="media searchre"><img src="https://vidcache.net:8161/static/2d8a0d527e4ccc839986f66c14ef8ac0558b6f1c/jpeg" class="media-object">
                <div class="media-body">
                  <div class="first">
                    <h2>Sousou no Frieren</h2>
                    <p class="infoami">
                      <div>Episodes: 25</div>
                      <div>Alt Titles : 葬送のフリーレン; Frieren: Beyond Journey's End</div>
                      <div>Status : Ongoing</div>
                    </p>
                  </div>
                </div>
              </div></a><a href="/series/sousou-no-frieren-no-mahou" class="mse">
              <div class="media searchre"><img src="https://vidcache.net:8161/static/dc69f3803bb0142596dea116d981523b73a18f29/jpeg" class="media-object">
                <div class="media-body">
                  <div class="first">
                    <h2>Sousou no Frieren: ●● no Mahou</h2>
                    <p class="infoami">
                      <div>Episodes: 10</div>
                      <div>Status : Ongoing</div>
                    </p>
                  </div>
                </div>
              </div></a></div>
"""#

    static let show = #"""
<ul class="newmanga"><li>
                      <div><a href="/sousou-no-frieren-episode-28" class="anm_det_pop"><strong>Sousou no Frieren 28</strong></a><i class="anititle">Episode 28</i><a href="/sousou-no-frieren-episode-28#subbed"><span class="btn-xs btn-subbed">SUBBED</span></a><span class="btn-xs btn-hd">HD</span><span class="btn-xs btn-hd">SD</span>
                      </div>
                    </li><li>
                      <div><a href="/sousou-no-frieren-episode-27" class="anm_det_pop"><strong>Sousou no Frieren 27</strong></a><i class="anititle">Episode 27</i><a href="/sousou-no-frieren-episode-27#subbed"><span class="btn-xs btn-subbed">SUBBED</span></a><span class="btn-xs btn-hd">HD</span><span class="btn-xs btn-hd">SD</span>
                      </div>
                    </li><li>
                      <div><a href="/sousou-no-frieren-episode-1" class="anm_det_pop"><strong>Sousou no Frieren 1</strong></a><i class="anititle">Episode 1</i><a href="/sousou-no-frieren-episode-1#subbed"><span class="btn-xs btn-subbed">SUBBED</span></a><span class="btn-xs btn-hd">HD</span><span class="btn-xs btn-hd">SD</span><span class="btn-xs btn-hd">HD</span><span class="btn-xs btn-hd">SD</span><a href="/sousou-no-frieren-episode-1#dubbed"><span class="btn-xs btn-dubbed">DUBBED</span></a>
                      </div>
                    </li></ul>
"""#

    static let episode = #"""
<div class="tab-content"><div id="subbed-Animegg" class="tab-pane">
                  <iframe src="/embed/131519" allowfullscreen style="border: 0; padding: 0; margin: 0; overflow: hidden;" scrolling="no" class="video"></iframe>
                </div><div id="dubbed-Animegg" class="tab-pane">
                  <iframe src="/embed/131769" allowfullscreen style="border: 0; padding: 0; margin: 0; overflow: hidden;" scrolling="no" class="video"></iframe>
                </div></div>
"""#

    static let embed = #"""
<script>var videoSources = [{file: "/play/445674/video.mp4?for=101796616310804", label: "360p", bk: "aHR0cHMlM0ElMkYlMkZ3d3cubXA0dXBsb2FkLmNvbSUyRmVtYmVkLXdrMnEweGV3ejhvYS5odG1s", isBk: false },{file: "/play/445668/video.mp4?for=101796616310841", label: "480p", bk: "aHR0cHMlM0ElMkYlMkZ3d3cubXA0dXBsb2FkLmNvbSUyRmVtYmVkLXdrMnEweGV3ejhvYS5odG1s", isBk: false },{file: "/play/445670/video.mp4?for=101796616310907", label: "720p", bk: "aHR0cHMlM0ElMkYlMkZ3d3cubXA0dXBsb2FkLmNvbSUyRmVtYmVkLXdrMnEweGV3ejhvYS5odG1s", isBk: false },{file: "/play/445672/video.mp4?for=101796616310919", label: "1080p", bk: "aHR0cHMlM0ElMkYlMkZ3d3cubXA0dXBsb2FkLmNvbSUyRmVtYmVkLXdrMnEweGV3ejhvYS5odG1s", isBk: false }];</script>
"""#

    @Test func searchResultsWithAltTitles() throws {
        let results = AnimeGG.parseSearchResults(Self.search)
        #expect(results.map(\.id) == ["animegg:sousou-no-frieren", "animegg:sousou-no-frieren-no-mahou"])
        let first = try #require(results.first)
        #expect(first.title == "Sousou no Frieren")
        #expect(first.path == "sousou-no-frieren")
        #expect(first.altTitles.contains("Frieren: Beyond Journey's End"))
        #expect(first.poster != nil)
    }

    @Test func episodes() {
        let episodes = AnimeGG.parseEpisodes(Self.show)
        #expect(episodes.map(\.number) == ["1", "27", "28"])
        #expect(episodes.first?.id == "sousou-no-frieren-episode-1")
        #expect(episodes.allSatisfy { $0.source == .animegg })
    }

    @Test func subAndDubEmbeds() {
        #expect(AnimeGG.embedPath(in: Self.episode, mode: .sub) == "/embed/131519")
        #expect(AnimeGG.embedPath(in: Self.episode, mode: .dub) == "/embed/131769")
        #expect(AnimeGG.embedPath(in: "<html></html>", mode: .dub) == nil)
    }

    @Test func videoSourcesBestFirst() {
        let sources = AnimeGG.parseVideoSources(Self.embed)
        #expect(sources.map { $0.height } == [1080, 720, 480, 360])
        #expect(sources.first?.url.path() == "/play/445672/video.mp4")
        #expect(sources.first?.url.host() == "www.animegg.org")
    }

    /// A quality whose file is gone (HTTP 404) isn't tried; one whose host hasn't answered yet is
    /// tried after those that did (CI, 2026-12-10: the 1080p host answered late, with a 404).
    @Test func filesThatAnsweredFirstGoneOnesNever() {
        let sources = AnimeGG.parseVideoSources(Self.embed)
        let urls = sources.map(\.url) // 1080, 720, 480, 360
        let statuses = [urls[1]: 206, urls[2]: 200, urls[3]: 404] // the 1080p didn't answer in time
        #expect(AnimeGG.ordered(sources, statuses: statuses, preferred: 0).map(\.height) == [720, 480, 1080])
        #expect(AnimeGG.ordered(sources, statuses: statuses, preferred: 480).map(\.height) == [480, 720, 1080])
        // nothing answered (no network to check with): every file, best first
        #expect(AnimeGG.ordered(sources, statuses: [:], preferred: 0).map(\.height) == [1080, 720, 480, 360])
        let gone = Dictionary(uniqueKeysWithValues: urls.map { ($0, 404) })
        #expect(AnimeGG.ordered(sources, statuses: gone, preferred: 0).isEmpty)
    }

    @Test func matchesAcrossSourcesByAltTitle() {
        // hianime calls it "Frieren: Beyond Journey's End"; AnimeGG lists that as an alt title
        let hianime = Anime(id: "frieren-beyond-journeys-end-481", title: "Frieren: Beyond Journey's End",
                            altTitles: ["Sousou no Frieren"])
        let found = Catalog.bestMatch(for: hianime, in: AnimeGG.parseSearchResults(Self.search))
        #expect(found?.id == "animegg:sousou-no-frieren")
        let heaven = Catalog.bestMatch(for: hianime, in: AnimeHeaven.parseSearchResults(AnimeHeavenTests.search))
        #expect(heaven?.id == "animeheaven:ak2gr")
    }
}
