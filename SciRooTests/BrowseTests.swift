import Foundation
import Testing
@testable import SciRoo

/// hianime's home page and a genre listing, captured on 2026-12-06 and trimmed to a few real
/// items per section (markup unchanged).
@Suite("hianime home and categories")
struct BrowseTests {
    nonisolated static let homePage = #"""
<html><head><title>HiAnime</title></head><body>
<div id="slider" class="swiper-container"><div class="swiper-wrapper">
<div class="swiper-slide"><div class="deslide-item">
                        <div class="deslide-cover">
                            <div class="deslide-cover-img">
                                <img class="film-poster-img"
                                    src="https://hianime.fm/storage/media/2026/10/black-clover-season-2-1-banner.webp"
                                    alt="Black Clover Season 2"
                                                                            fetchpriority="high"
                                                                        decoding="async">
                            </div>
                        </div>
                        <div class="deslide-item-content">
                            <div class="desi-sub-text">#1 Spotlight</div>
                            <div class="desi-head-title dynamic-name"
                                 data-jname="Black Clover 2nd Season">
                                Black Clover Season 2
                            </div>
                            <div class="sc-detail">
                                <div class="scd-item">
                                    <i class="fas fa-play-circle mr-1"></i>TV
                                </div>
                                                                                                <div class="scd-item m-hide">
                                    <i class="fas fa-calendar mr-1"></i>Oct 5, 2026
                                </div>
                                                                <div class="scd-item mr-1">
                                    <span class="quality">HD</span>
                                </div>
                                <div class="scd-item">
                                    <div class="tick">
                                                                                <div class="tick-item tick-sub">
                                            <i class="fas fa-closed-captioning mr-1"></i>10
                                        </div>
                                                                                                                        <div class="tick-item tick-dub">
                                            <i class="fas fa-microphone mr-1"></i>8
                                        </div>
                                                                            </div>
                                </div>
                                <div class="clearfix"></div>
                            </div>
                            <div class="desi-description">
                                The second season of Black Clover.
                            </div>
                            <div class="desi-buttons">
                                <a href="https://hianime.fm/watch/black-clover-season-2-1-10492"
                                   class="btn btn-primary btn-radius mr-2">
                                    <i class="fas fa-play-circle mr-2"></i>Watch Now
                                </a>
                                <a href="https://hianime.fm/black-clover-season-2-1-10492"
                                   class="btn btn-secondary btn-radius">
                                    Detail<i class="fas fa-angle-right ml-2"></i>
                                </a>
                            </div>
                        </div>
                        <div class="clearfix"></div>
                    </div>
                </div>
                                                <div class="swiper-slide"><div class="deslide-item">
                        <div class="deslide-cover">
                            <div class="deslide-cover-img">
                                <img class="film-poster-img"
                                    src="https://hianime.fm/storage/media/2026/10/cyberpunk-edgerunners-2-banner-1.webp"
                                    alt="Cyberpunk: Edgerunners 2"
                                                                            loading="lazy"
                                                                        decoding="async">
                            </div>
                        </div>
                        <div class="deslide-item-content">
                            <div class="desi-sub-text">#2 Spotlight</div>
                            <div class="desi-head-title dynamic-name"
                                 data-jname="Cyberpunk: Edgerunners II">
                                Cyberpunk: Edgerunners 2
                            </div>
                            <div class="sc-detail">
                                <div class="scd-item">
                                    <i class="fas fa-play-circle mr-1"></i>ONA
                                </div>
                                                                                                <div class="scd-item m-hide">
                                    <i class="fas fa-calendar mr-1"></i>Oct 20, 2026
                                </div>
                                                                <div class="scd-item mr-1">
                                    <span class="quality">HD</span>
                                </div>
                                <div class="scd-item">
                                    <div class="tick">
                                                                                <div class="tick-item tick-sub">
                                            <i class="fas fa-closed-captioning mr-1"></i>10
                                        </div>
                                                                                                                        <div class="tick-item tick-dub">
                                            <i class="fas fa-microphone mr-1"></i>10
                                        </div>
                                                                            </div>
                                </div>
                                <div class="clearfix"></div>
                            </div>
                            <div class="desi-description">
                                Cyberpunk: Edgerunners 2 presents a new standalone 10-episode story from the world of Cyberpunk 2077— a raw chronicle of redemption and revenge.When the world is blinded by spectacle, what extremes do you have to go to make your story matter?(Source: Official Twitter)
                            </div>
                            <div class="desi-buttons">
                                <a href="https://hianime.fm/watch/cyberpunk-edgerunners-2-10554"
                                   class="btn btn-primary btn-radius mr-2">
                                    <i class="fas fa-play-circle mr-2"></i>Watch Now
                                </a>
                                <a href="https://hianime.fm/cyberpunk-edgerunners-2-10554"
                                   class="btn btn-secondary btn-radius">
                                    Detail<i class="fas fa-angle-right ml-2"></i>
                                </a>
                            </div>
                        </div>
                        <div class="clearfix"></div>
                    </div>
                </div>
                                                
</div></div>
<section class="block_area block_area_trending"><div class="block_area-header"><div class="bah-heading"><h2 class="cat-heading">Trending</h2></div></div>
<div class="trending-list"><div class="swiper-wrapper">
<div class="swiper-slide"><div class="item">
    <div class="number">
        <span>01</span>
        <div class="film-title dynamic-name" data-jname="Black Clover 2nd Season">Black Clover Season 2</div>
    </div>
    <a href="https://hianime.fm/black-clover-season-2-1-10492" class="film-poster" title="Black Clover Season 2" aria-label="Black Clover Season 2">
        <img src="https://hianime.fm/storage/media/2026/10/black-clover-season-2-1-1.webp"
            class="film-poster-img" alt="Black Clover Season 2"
            loading="lazy" decoding="async">
    </a>
    <div class="clearfix"></div>
</div>
                            </div>
                                                        <div class="swiper-slide"></div>
<div class="swiper-slide"><div class="item">
    <div class="number">
        <span>02</span>
        <div class="film-title dynamic-name" data-jname="One Piece">One Piece</div>
    </div>
    <a href="https://hianime.fm/one-piece-1" class="film-poster" title="One Piece" aria-label="One Piece">
        <img src="https://hianime.fm/storage/media/2026/08/one-piece.webp"
            class="film-poster-img" alt="One Piece"
            loading="lazy" decoding="async">
    </a>
    <div class="clearfix"></div>
</div>
                            </div>
                                                        <div class="swiper-slide"></div>
</div></div></section>
<div id="anime-featured"><div class="anif-block-header">Top Airing</div><div class="anif-block-ul"><ul class="ulclear">
<li>
    <div class="film-poster item-qtip" data-id="1">
        <a href="https://hianime.fm/one-piece-1" title="One Piece" aria-label="One Piece">
            <img src="https://hianime.fm/storage/media/2026/08/one-piece.webp"
                class="film-poster-img" alt="One Piece"
                loading="lazy" decoding="async">
        </a>
    </div>
    <div class="film-detail">
        <h3 class="film-name">
            <a href="https://hianime.fm/one-piece-1"
                title="One Piece"
                class="dynamic-name"
                data-jname="One Piece">
                One Piece
            </a>
        </h3>
        <div class="fd-infor">
            <div class="tick">
                                <div class="tick-item tick-sub">
                    <i class="fas fa-closed-captioning mr-1"></i>1180
                </div>
                                                <div class="tick-item tick-dub">
                    <i class="fas fa-microphone mr-1"></i>1162
                </div>
                                                                <span class="dot"></span>
                                <span class="fdi-item">TV</span>
            </div>
        </div>
    </div>
    <div class="clearfix"></div>
</li>
<li>
    <div class="film-poster item-qtip" data-id="90">
        <a href="https://hianime.fm/witch-hat-atelier-90" title="Witch Hat Atelier" aria-label="Witch Hat Atelier">
            <img src="https://hianime.fm/storage/media/2026/08/witch-hat-atelier.webp"
                class="film-poster-img" alt="Witch Hat Atelier"
                loading="lazy" decoding="async">
        </a>
    </div>
    <div class="film-detail">
        <h3 class="film-name">
            <a href="https://hianime.fm/witch-hat-atelier-90"
                title="Witch Hat Atelier"
                class="dynamic-name"
                data-jname="Tongari Boushi no Atelier">
                Witch Hat Atelier
            </a>
        </h3>
        <div class="fd-infor">
            <div class="tick">
                                <div class="tick-item tick-sub">
                    <i class="fas fa-closed-captioning mr-1"></i>13
                </div>
                                                <div class="tick-item tick-dub">
                    <i class="fas fa-microphone mr-1"></i>13
                </div>
                                                <div class="tick-item tick-eps">13</div>
                                                <span class="dot"></span>
                                <span class="fdi-item">TV</span>
            </div>
        </div>
    </div>
    <div class="clearfix"></div>
</li>
</ul><div class="clearfix"></div></div>
<div class="more"><a href="https://hianime.fm/top-airing">View more <i class="fas fa-angle-right ml-2"></i></a></div></div>
<section class="block_area block_area_home"><div class="block_area-header"><div class="float-left bah-heading mr-4"><h2 class="cat-heading">Latest Episode</h2></div>
<div class="float-right viewmore"><a class="btn" href="https://hianime.fm/recently-updated">View more<i class="fas fa-angle-right ml-2"></i></a></div></div>
<div class="film_list-wrap">
<div class="flw-item ">
    <div class="film-poster">
                <div class="tick ltr">
                        <div class="tick-item tick-sub"><i class="fas fa-closed-captioning mr-1"></i>10</div>
                                                <div class="tick-item tick-eps">13</div>
                    </div>
        <img src="https://hianime.fm/storage/media/2026/10/hotel-inhumans-season-2-1.webp"
            class="film-poster-img"
            alt="Hotel Inhumans Season 2"
            loading="lazy"
            decoding="async">
        <a href="https://hianime.fm/watch/hotel-inhumans-season-2-10502?ep=latest"
            class="film-poster-ahref item-qtip"
            title="Hotel Inhumans Season 2"
            aria-label="Watch Hotel Inhumans Season 2"
            data-id="10502">
            <i class="fas fa-play" aria-hidden="true"></i>
        </a>
    </div>
    <div class="film-detail">
        <h3 class="film-name">
            <a href="https://hianime.fm/hotel-inhumans-season-2-10502"
                title="Hotel Inhumans Season 2"
                class="dynamic-name"
                data-jname="Hotel Inhumans 2nd Season">
                Hotel Inhumans Season 2
            </a>
        </h3>
                <div class="fd-infor">
            <span class="fdi-item">TV</span>
                    </div>
    </div>
    <div class="clearfix"></div>
</div>
<div class="flw-item ">
    <div class="film-poster">
                <div class="tick tick-rate">18+</div>
                <div class="tick ltr">
                        <div class="tick-item tick-sub"><i class="fas fa-closed-captioning mr-1"></i>8</div>
                                    <div class="tick-item tick-dub"><i class="fas fa-microphone mr-1"></i>8</div>
                                </div>
        <img src="https://cdn.anipixcdn.co/thumbnail/6781c76850733fab7781b19ac9ddc7a5.jpg"
            class="film-poster-img"
            alt="Now That I Can Control Reality with a Mouse Cursor, I&#039;m Gonna Click Away on the Girls!"
            loading="lazy"
            decoding="async">
        <a href="https://hianime.fm/watch/now-that-i-can-control-reality-with-a-mouse-cursor-i-m-gonna-click-away-on-the-girls-10505?ep=latest"
            class="film-poster-ahref item-qtip"
            title="Now That I Can Control Reality with a Mouse Cursor, I&#039;m Gonna Click Away on the Girls!"
            aria-label="Watch Now That I Can Control Reality with a Mouse Cursor, I&#039;m Gonna Click Away on the Girls!"
            data-id="10505">
            <i class="fas fa-play" aria-hidden="true"></i>
        </a>
    </div>
    <div class="film-detail">
        <h3 class="film-name">
            <a href="https://hianime.fm/now-that-i-can-control-reality-with-a-mouse-cursor-i-m-gonna-click-away-on-the-girls-10505"
                title="Now That I Can Control Reality with a Mouse Cursor, I&#039;m Gonna Click Away on the Girls!"
                class="dynamic-name"
                data-jname="Mouse Cursor de Genjitsu wo Sousa Dekiru You ni Natta node, Onna no Ko wo Ippai Click Shimaasu">
                Now That I Can Control Reality with a Mouse Cursor, I&#039;m Gonna Click Away on the Girls!
            </a>
        </h3>
                <div class="fd-infor">
            <span class="fdi-item">ONA</span>
                        <span class="dot"></span>
            <span class="fdi-item fdi-duration">7m</span>
                    </div>
    </div>
    <div class="clearfix"></div>
</div>
</div></section>
<section class="block_area block_area_home"><div class="block_area-header"><div class="float-left bah-heading mr-4"><h2 class="cat-heading">Top Upcoming</h2></div>
<div class="float-right viewmore"><a class="btn" href="https://hianime.fm/top-upcoming">View more<i class="fas fa-angle-right ml-2"></i></a></div></div>
<div class="film_list-wrap">
<div class="flw-item ">
    <div class="film-poster">
                <div class="tick ltr">
                                            </div>
        <img src="https://hianime.fm/storage/media/2026/08/rurouni-kenshin-meiji-kenkaku-romantan-3rd-season.webp"
            class="film-poster-img"
            alt="Rurouni Kenshin: Meiji Kenkaku Romantan 3rd Season"
            loading="lazy"
            decoding="async">
        <a href="https://hianime.fm/watch/rurouni-kenshin-meiji-kenkaku-romantan-3rd-season-4245"
            class="film-poster-ahref item-qtip"
            title="Rurouni Kenshin: Meiji Kenkaku Romantan 3rd Season"
            aria-label="Watch Rurouni Kenshin: Meiji Kenkaku Romantan 3rd Season"
            data-id="4245">
            <i class="fas fa-play" aria-hidden="true"></i>
        </a>
    </div>
    <div class="film-detail">
        <h3 class="film-name">
            <a href="https://hianime.fm/rurouni-kenshin-meiji-kenkaku-romantan-3rd-season-4245"
                title="Rurouni Kenshin: Meiji Kenkaku Romantan 3rd Season"
                class="dynamic-name"
                data-jname="Rurouni Kenshin: Meiji Kenkaku Romantan 3rd Season">
                Rurouni Kenshin: Meiji Kenkaku Romantan 3rd Season
            </a>
        </h3>
                <div class="fd-infor">
            <span class="fdi-item">TV (? eps)</span>
                        <span class="dot"></span>
            <span class="fdi-item fdi-duration">...</span>
                    </div>
    </div>
    <div class="clearfix"></div>
</div>
</div></section>
<div id="main-sidebar"><section class="block_area block_area_sidebar"><div class="block_area-header"><h2 class="cat-heading">Genres</h2></div>
<ul class="ulclear color-list sb-genre-list">
<li><a href="https://hianime.fm/genres/action" title="Action">Action</a></li>
<li><a href="https://hianime.fm/genres/action-adventure" title="Action &amp; Adventure">Action &amp; Adventure</a></li>
<li><a href="https://hianime.fm/genres/action-adventure-supernatural" title="Action , Adventure , Supernatural">Action , Adventure , Supernatural</a></li>
<li><a href="https://hianime.fm/genres/romance" title="Romance">Romance</a></li>
<li><a href="https://hianime.fm/genres/unknown" title="unknown">unknown</a></li>
</ul></section>
<section class="block_area block_area_sidebar"><div class="block_area-header"><h2 class="cat-heading">Top 10</h2></div><div class="tab-content">
<div id="top-viewed-day" class="anif-block-ul anif-block-chart tab-pane"><ul class="ulclear">
<li class="item-top">
    <div class="film-number"><span>01</span></div>
    <div class="film-poster item-qtip" data-id="10492">
        <img src="https://hianime.fm/storage/media/2026/10/black-clover-season-2-1-1.webp"
            class="film-poster-img"
            alt="Black Clover Season 2"
            loading="lazy" decoding="async">
    </div>
    <div class="film-detail">
        <h3 class="film-name">
            <a href="https://hianime.fm/black-clover-season-2-1-10492"
                title="Black Clover Season 2"
                class="dynamic-name"
                data-jname="Black Clover 2nd Season">Black Clover Season 2</a>
        </h3>
        <div class="fd-infor">
            <div class="tick">
                                <div class="tick-item tick-sub">
                    <i class="fas fa-closed-captioning mr-1"></i>10
                </div>
                                                <div class="tick-item tick-dub">
                    <i class="fas fa-microphone mr-1"></i>8
                </div>
                                            </div>
        </div>
    </div>
    <div class="film-fav" id="wl-list-10492">
    <a data-toggle="dropdown" aria-haspopup="true" aria-expanded="false" class="film-fav-toggle"><i class="fas fa-plus"></i></a>
    <div class="dropdown-menu dropdown-menu-model dropdown-menu-normal" aria-labelledby="ssc-list">
                <a class="wl-item dropdown-item"
            data-type="1"
            data-animeid="10492"
                        href="javascript:;">Watching</a>
                <a class="wl-item dropdown-item"
            data-type="2"
            data-animeid="10492"
                        href="javascript:;">On-Hold</a>
                <a class="wl-item dropdown-item"
            data-type="3"
            data-animeid="10492"
                        href="javascript:;">Plan to Watch</a>
                <a class="wl-item dropdown-item"
            data-type="4"
            data-animeid="10492"
                        href="javascript:;">Dropped</a>
                <a class="wl-item dropdown-item"
            data-type="5"
            data-animeid="10492"
                        href="javascript:;">Completed</a>
                    </div>
</div>
    <div class="clearfix"></div>
</li>
<li class="item-top">
    <div class="film-number"><span>02</span></div>
    <div class="film-poster item-qtip" data-id="1">
        <img src="https://hianime.fm/storage/media/2026/08/one-piece.webp"
            class="film-poster-img"
            alt="One Piece"
            loading="lazy" decoding="async">
    </div>
    <div class="film-detail">
        <h3 class="film-name">
            <a href="https://hianime.fm/one-piece-1"
                title="One Piece"
                class="dynamic-name"
                data-jname="One Piece">One Piece</a>
        </h3>
        <div class="fd-infor">
            <div class="tick">
                                <div class="tick-item tick-sub">
                    <i class="fas fa-closed-captioning mr-1"></i>1180
                </div>
                                                <div class="tick-item tick-dub">
                    <i class="fas fa-microphone mr-1"></i>1162
                </div>
                                            </div>
        </div>
    </div>
    <div class="film-fav" id="wl-list-1">
    <a data-toggle="dropdown" aria-haspopup="true" aria-expanded="false" class="film-fav-toggle"><i class="fas fa-plus"></i></a>
    <div class="dropdown-menu dropdown-menu-model dropdown-menu-normal" aria-labelledby="ssc-list">
                <a class="wl-item dropdown-item"
            data-type="1"
            data-animeid="1"
                        href="javascript:;">Watching</a>
                <a class="wl-item dropdown-item"
            data-type="2"
            data-animeid="1"
                        href="javascript:;">On-Hold</a>
                <a class="wl-item dropdown-item"
            data-type="3"
            data-animeid="1"
                        href="javascript:;">Plan to Watch</a>
                <a class="wl-item dropdown-item"
            data-type="4"
            data-animeid="1"
                        href="javascript:;">Dropped</a>
                <a class="wl-item dropdown-item"
            data-type="5"
            data-animeid="1"
                        href="javascript:;">Completed</a>
                    </div>
</div>
    <div class="clearfix"></div>
</li>
<li class="item-top">
    <div class="film-number"><span>03</span></div>
    <div class="film-poster item-qtip" data-id="10469">
        <img src="https://cdn.anipixcdn.co/thumbnail/d6fc82da38d7cfe2684e9db6265b295d.jpg"
            class="film-poster-img"
            alt="Overgeared"
            loading="lazy" decoding="async">
    </div>
    <div class="film-detail">
        <h3 class="film-name">
            <a href="https://hianime.fm/overgeared-10469"
                title="Overgeared"
                class="dynamic-name"
                data-jname="Tempal: Item no Chikara">Overgeared</a>
        </h3>
        <div class="fd-infor">
            <div class="tick">
                                <div class="tick-item tick-sub">
                    <i class="fas fa-closed-captioning mr-1"></i>11
                </div>
                                                <div class="tick-item tick-dub">
                    <i class="fas fa-microphone mr-1"></i>11
                </div>
                                            </div>
        </div>
    </div>
    <div class="film-fav" id="wl-list-10469">
    <a data-toggle="dropdown" aria-haspopup="true" aria-expanded="false" class="film-fav-toggle"><i class="fas fa-plus"></i></a>
    <div class="dropdown-menu dropdown-menu-model dropdown-menu-normal" aria-labelledby="ssc-list">
                <a class="wl-item dropdown-item"
            data-type="1"
            data-animeid="10469"
                        href="javascript:;">Watching</a>
                <a class="wl-item dropdown-item"
            data-type="2"
            data-animeid="10469"
                        href="javascript:;">On-Hold</a>
                <a class="wl-item dropdown-item"
            data-type="3"
            data-animeid="10469"
                        href="javascript:;">Plan to Watch</a>
                <a class="wl-item dropdown-item"
            data-type="4"
            data-animeid="10469"
                        href="javascript:;">Dropped</a>
                <a class="wl-item dropdown-item"
            data-type="5"
            data-animeid="10469"
                        href="javascript:;">Completed</a>
                    </div>
</div>
    <div class="clearfix"></div>
</li>
<li class="">
    <div class="film-number"><span>04</span></div>
    <div class="film-poster item-qtip" data-id="10486">
        <img src="https://hianime.fm/storage/media/2026/10/tokyo-revengers-war-of-the-three-titan-arc-5.webp"
            class="film-poster-img"
            alt="Tokyo Revengers: War of the Three Titan Arc"
            loading="lazy" decoding="async">
    </div>
    <div class="film-detail">
        <h3 class="film-name">
            <a href="https://hianime.fm/tokyo-revengers-war-of-the-three-titan-arc-10486"
                title="Tokyo Revengers: War of the Three Titan Arc"
                class="dynamic-name"
                data-jname="Tokyo Revengers: Santen Sensou-hen">Tokyo Revengers: War of the Three Titan Arc</a>
        </h3>
        <div class="fd-infor">
            <div class="tick">
                                <div class="tick-item tick-sub">
                    <i class="fas fa-closed-captioning mr-1"></i>10
                </div>
                                                <div class="tick-item tick-dub">
                    <i class="fas fa-microphone mr-1"></i>10
                </div>
                                                <div class="tick-item tick-eps">13</div>
                            </div>
        </div>
    </div>
    <div class="film-fav" id="wl-list-10486">
    <a data-toggle="dropdown" aria-haspopup="true" aria-expanded="false" class="film-fav-toggle"><i class="fas fa-plus"></i></a>
    <div class="dropdown-menu dropdown-menu-model dropdown-menu-normal" aria-labelledby="ssc-list">
                <a class="wl-item dropdown-item"
            data-type="1"
            data-animeid="10486"
                        href="javascript:;">Watching</a>
                <a class="wl-item dropdown-item"
            data-type="2"
            data-animeid="10486"
                        href="javascript:;">On-Hold</a>
                <a class="wl-item dropdown-item"
            data-type="3"
            data-animeid="10486"
                        href="javascript:;">Plan to Watch</a>
                <a class="wl-item dropdown-item"
            data-type="4"
            data-animeid="10486"
                        href="javascript:;">Dropped</a>
                <a class="wl-item dropdown-item"
            data-type="5"
            data-animeid="10486"
                        href="javascript:;">Completed</a>
                    </div>
</div>
    <div class="clearfix"></div>
</li>
</ul></div>
<div id="top-viewed-week" class="anif-block-ul anif-block-chart tab-pane"><ul class="ulclear">
<li class="item-top">
    <div class="film-number"><span>01</span></div>
    <div class="film-poster item-qtip" data-id="10492">
        <img src="https://hianime.fm/storage/media/2026/10/black-clover-season-2-1-1.webp"
            class="film-poster-img"
            alt="Black Clover Season 2"
            loading="lazy" decoding="async">
    </div>
    <div class="film-detail">
        <h3 class="film-name">
            <a href="https://hianime.fm/black-clover-season-2-1-10492"
                title="Black Clover Season 2"
                class="dynamic-name"
                data-jname="Black Clover 2nd Season">Black Clover Season 2</a>
        </h3>
        <div class="fd-infor">
            <div class="tick">
                                <div class="tick-item tick-sub">
                    <i class="fas fa-closed-captioning mr-1"></i>10
                </div>
                                                <div class="tick-item tick-dub">
                    <i class="fas fa-microphone mr-1"></i>8
                </div>
                                            </div>
        </div>
    </div>
    <div class="film-fav" id="wl-list-10492">
    <a data-toggle="dropdown" aria-haspopup="true" aria-expanded="false" class="film-fav-toggle"><i class="fas fa-plus"></i></a>
    <div class="dropdown-menu dropdown-menu-model dropdown-menu-normal" aria-labelledby="ssc-list">
                <a class="wl-item dropdown-item"
            data-type="1"
            data-animeid="10492"
                        href="javascript:;">Watching</a>
                <a class="wl-item dropdown-item"
            data-type="2"
            data-animeid="10492"
                        href="javascript:;">On-Hold</a>
                <a class="wl-item dropdown-item"
            data-type="3"
            data-animeid="10492"
                        href="javascript:;">Plan to Watch</a>
                <a class="wl-item dropdown-item"
            data-type="4"
            data-animeid="10492"
                        href="javascript:;">Dropped</a>
                <a class="wl-item dropdown-item"
            data-type="5"
            data-animeid="10492"
                        href="javascript:;">Completed</a>
                    </div>
</div>
    <div class="clearfix"></div>
</li>
</ul></div>
<div id="top-viewed-month" class="anif-block-ul anif-block-chart tab-pane"><ul class="ulclear">
<li class="item-top">
    <div class="film-number"><span>01</span></div>
    <div class="film-poster item-qtip" data-id="10492">
        <img src="https://hianime.fm/storage/media/2026/10/black-clover-season-2-1-1.webp"
            class="film-poster-img"
            alt="Black Clover Season 2"
            loading="lazy" decoding="async">
    </div>
    <div class="film-detail">
        <h3 class="film-name">
            <a href="https://hianime.fm/black-clover-season-2-1-10492"
                title="Black Clover Season 2"
                class="dynamic-name"
                data-jname="Black Clover 2nd Season">Black Clover Season 2</a>
        </h3>
        <div class="fd-infor">
            <div class="tick">
                                <div class="tick-item tick-sub">
                    <i class="fas fa-closed-captioning mr-1"></i>10
                </div>
                                                <div class="tick-item tick-dub">
                    <i class="fas fa-microphone mr-1"></i>8
                </div>
                                            </div>
        </div>
    </div>
    <div class="film-fav" id="wl-list-10492">
    <a data-toggle="dropdown" aria-haspopup="true" aria-expanded="false" class="film-fav-toggle"><i class="fas fa-plus"></i></a>
    <div class="dropdown-menu dropdown-menu-model dropdown-menu-normal" aria-labelledby="ssc-list">
                <a class="wl-item dropdown-item"
            data-type="1"
            data-animeid="10492"
                        href="javascript:;">Watching</a>
                <a class="wl-item dropdown-item"
            data-type="2"
            data-animeid="10492"
                        href="javascript:;">On-Hold</a>
                <a class="wl-item dropdown-item"
            data-type="3"
            data-animeid="10492"
                        href="javascript:;">Plan to Watch</a>
                <a class="wl-item dropdown-item"
            data-type="4"
            data-animeid="10492"
                        href="javascript:;">Dropped</a>
                <a class="wl-item dropdown-item"
            data-type="5"
            data-animeid="10492"
                        href="javascript:;">Completed</a>
                    </div>
</div>
    <div class="clearfix"></div>
</li>
</ul></div>
</div></section></div>
</body></html>
"""#

    nonisolated static let actionPage = #"""
<html><body><h2 class="cat-heading">Action Anime</h2><div class="film_list-wrap">
<div class="flw-item flw-item-big">
    <div class="film-poster">
                <div class="tick ltr">
                        <div class="tick-item tick-sub"><i class="fas fa-closed-captioning mr-1"></i>25</div>
                                    <div class="tick-item tick-dub"><i class="fas fa-microphone mr-1"></i>25</div>
                                    <div class="tick-item tick-eps">25</div>
                    </div>
        <img src="https://cdn.anipixcdn.co/thumbnail/7f6ffaa6bb0b408017b62254211691b5.jpg"
            class="film-poster-img"
            alt="Attack on Titan"
            loading="lazy"
            decoding="async">
        <a href="https://hianime.fm/watch/attack-on-titan-240"
            class="film-poster-ahref item-qtip"
            title="Attack on Titan"
            aria-label="Watch Attack on Titan"
            data-id="240">
            <i class="fas fa-play" aria-hidden="true"></i>
        </a>
    </div>
    <div class="film-detail">
        <h3 class="film-name">
            <a href="https://hianime.fm/attack-on-titan-240"
                title="Attack on Titan"
                class="dynamic-name"
                data-jname="Shingeki no Kyojin">
                Attack on Titan
            </a>
        </h3>
                <div class="description">
            Centuries ago, mankind was slaughtered to near extinction by monstrous humanoid creatures called titans, forcing humans to hide in fear behind enormous concentric walls. What makes these giants truly...
        </div>
                <div class="fd-infor">
            <span class="fdi-item">TV</span>
                        <span class="dot"></span>
            <span class="fdi-item fdi-duration">24m</span>
                    </div>
    </div>
    <div class="clearfix"></div>
</div>
<div class="flw-item flw-item-big">
    <div class="film-poster">
                <div class="tick ltr">
                        <div class="tick-item tick-sub"><i class="fas fa-closed-captioning mr-1"></i>64</div>
                                    <div class="tick-item tick-dub"><i class="fas fa-microphone mr-1"></i>64</div>
                                    <div class="tick-item tick-eps">64</div>
                    </div>
        <img src="https://cdn.anipixcdn.co/thumbnail/c4ca4238a0b923820dcc509a6f75849b.jpeg"
            class="film-poster-img"
            alt="Fullmetal Alchemist: Brotherhood"
            loading="lazy"
            decoding="async">
        <a href="https://hianime.fm/watch/fullmetal-alchemist-brotherhood-1140"
            class="film-poster-ahref item-qtip"
            title="Fullmetal Alchemist: Brotherhood"
            aria-label="Watch Fullmetal Alchemist: Brotherhood"
            data-id="1140">
            <i class="fas fa-play" aria-hidden="true"></i>
        </a>
    </div>
    <div class="film-detail">
        <h3 class="film-name">
            <a href="https://hianime.fm/fullmetal-alchemist-brotherhood-1140"
                title="Fullmetal Alchemist: Brotherhood"
                class="dynamic-name"
                data-jname="Fullmetal Alchemist: Brotherhood">
                Fullmetal Alchemist: Brotherhood
            </a>
        </h3>
                <div class="description">
            &quot;In order for something to be obtained, something of equal value must be lost.&quot; Alchemy is bound by this Law of Equivalent Exchange—something the young brothers Edward and Alphonse Elric only realize...
        </div>
                <div class="fd-infor">
            <span class="fdi-item">TV</span>
                        <span class="dot"></span>
            <span class="fdi-item fdi-duration">24m</span>
                    </div>
    </div>
    <div class="clearfix"></div>
</div>
</div>
<div class="pre-pagination mt-5 mb-5"><nav aria-label="Page navigation"><ul class="pagination pagination-lg justify-content-center">
                        <li class="page-item active">
                                <a class="page-link">1</a>
                            </li>
                        <li class="page-item ">
                                <a title="Page 2" class="page-link" href="https://hianime.fm/genres/action?page=2">2</a>
                            </li>
                        <li class="page-item ">
                                <a title="Page 3" class="page-link" href="https://hianime.fm/genres/action?page=3">3</a>
                            </li>
                        <li class="page-item">
                <a title="Next" class="page-link" href="https://hianime.fm/genres/action?page=2">›</a>
            </li>
            <li class="page-item">
                <a title="Last" class="page-link" href="https://hianime.fm/genres/action?page=136">»</a>
            </li>
                    </ul></nav></div>
<div id="main-sidebar"><ul><li class="item-top"><div class="film-number"><span>01</span></div><div class="film-detail"><h3 class="film-name"><a href="https://hianime.fm/sidebar-show-1" title="Sidebar Show">Sidebar Show</a></h3></div></li></ul></div></body></html>
"""#

    @Test func spotlightBanners() throws {
        let feed = HiAnime.parseHome(Self.homePage)
        #expect(feed.spotlight.map(\.item.anime.id) == ["black-clover-season-2-1-10492", "cyberpunk-edgerunners-2-10554"])
        let first = try #require(feed.spotlight.first)
        #expect(first.item.anime.title == "Black Clover Season 2")
        #expect(first.banner?.absoluteString == "https://hianime.fm/storage/media/2026/10/black-clover-season-2-1-banner.webp")
        #expect(first.synopsis == "The second season of Black Clover.")
        #expect(first.aired == "Oct 5, 2026")
        #expect(first.item.type == "TV")
        #expect(first.item.sub == 10)
        #expect(first.item.dub == 8)
        #expect(first.item.rank == 1)
    }

    @Test func trendingIsRanked() {
        let feed = HiAnime.parseHome(Self.homePage)
        #expect(feed.trending.map(\.anime.id) == ["black-clover-season-2-1-10492", "one-piece-1"])
        #expect(feed.trending.map(\.rank) == [1, 2])
        #expect(feed.trending.first?.anime.poster?.absoluteString == "https://hianime.fm/storage/media/2026/10/black-clover-season-2-1-1.webp")
    }

    @Test func sectionsKeepOrderCountsAndListings() throws {
        let feed = HiAnime.parseHome(Self.homePage)
        #expect(feed.sections.map(\.title) == ["Top Airing", "Latest Episode", "Top Upcoming"])
        #expect(feed.sections.map { $0.category?.path } == ["top-airing", "recently-updated", "top-upcoming"])
        // known listings get their proper names
        #expect(feed.sections[1].category == .latestEpisodes)

        let airing = feed.sections[0].items
        #expect(airing.map(\.anime.id) == ["one-piece-1", "witch-hat-atelier-90"])
        #expect(airing[0].sub == 1180)
        #expect(airing[0].dub == 1162)
        #expect(airing[0].type == "TV")

        let latest = feed.sections[1].items
        #expect(latest[0].episodes == 13)
        #expect(latest[0].dub == nil)
        #expect(latest[1].isAdult)
        #expect(latest[1].anime.title == "Now That I Can Control Reality with a Mouse Cursor, I'm Gonna Click Away on the Girls!")
        #expect(latest[1].type == "ONA")

        // "TV (? eps)" on upcoming shows reads as "TV"
        #expect(feed.sections[2].items.first?.type == "TV")
        #expect(feed.sections.allSatisfy { $0.items.allSatisfy { $0.anime.poster != nil && $0.anime.source == .hianime } })
    }

    @Test func topTenPerPeriod() {
        let feed = HiAnime.parseHome(Self.homePage)
        #expect(feed.top10[.day]?.map(\.anime.id) == ["black-clover-season-2-1-10492", "one-piece-1", "overgeared-10469",
                                                    "tokyo-revengers-war-of-the-three-titan-arc-10486"])
        // rows after the top three use a different list class
        #expect(feed.top10[.day]?.map(\.rank) == [1, 2, 3, 4])
        #expect(feed.top10[.week]?.count == 1)
        #expect(feed.top10[.month]?.count == 1)
    }

    @Test func genresSkipCombinationsAndUnknown() {
        let feed = HiAnime.parseHome(Self.homePage)
        #expect(feed.genres.map(\.title) == ["Action", "Action & Adventure", "Romance"])
        #expect(feed.genres.map(\.path) == ["genres/action", "genres/action-adventure", "genres/romance"])
        #expect(feed.genres.allSatisfy { $0.isGenre })
    }

    @Test func categoryPageWithPagination() {
        let page = HiAnime.parseCategoryPage(Self.actionPage, page: 1)
        #expect(page.items.map(\.anime.id) == ["attack-on-titan-240", "fullmetal-alchemist-brotherhood-1140"])
        #expect(page.items.first?.anime.poster?.host() == "cdn.anipixcdn.co")
        #expect(page.lastPage == 136)
        #expect(page.hasMore)
        // the sidebar's own list isn't part of the listing
        #expect(!page.items.contains { $0.anime.id == "sidebar-show-1" })
    }

    @Test func lastPageHasNoMore() {
        let page = HiAnime.parseCategoryPage(Self.actionPage, page: 136)
        #expect(!page.hasMore)
        #expect(HiAnime.parseCategoryPage("<html></html>", page: 1).items.isEmpty)
    }

    @Test func slugsFromLinks() {
        #expect(HiAnime.slug(fromLink: "https://hianime.fm/one-piece-1") == "one-piece-1")
        #expect(HiAnime.slug(fromLink: "https://hianime.fm/watch/one-piece-1?ep=latest") == "one-piece-1")
        #expect(HiAnime.slug(fromLink: "/frieren-481/") == "frieren-481")
        #expect(HiAnime.slug(fromLink: "") == nil)
    }

    @Test func searchResultsCarryPosters() {
        let results = HiAnime.parseSearchResults(LiveShapeTests.searchPage)
        #expect(results.map(\.id) == ["frieren-beyond-journeys-end-481", "frieren-beyond-journeys-end-season-2-808"])
        #expect(results.first?.poster == nil) // the trimmed fixture has no poster markup
    }
}
