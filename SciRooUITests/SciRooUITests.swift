import XCTest

/// Drives the real app on the iPhone Duo simulator against the live sites, the way a person
/// would, and keeps a screenshot of every step (exported from the result bundle by CI). It
/// doesn't stop at the first problem: each step that fails is recorded and the tour goes on,
/// so one run shows everything that's wrong.
///
/// XCTest runs the tests in name order, hence the numbers: the tour first, and launch timing
/// (which relaunches the app again and again) last.
final class SciRooUITests: XCTestCase {
    /// The whole app: Home, Browse, a listing, Search, a show, playback, Library, Settings.
    @MainActor
    func test1LiveTour() throws {
        continueAfterFailure = true
        let tour = Tour(app: launchApp(), test: self)

        // Home
        tour.waitForAny(["spotlight", "poster", "error.state"], timeout: 45, step: "Home loads")
        tour.shot("01 Home")
        tour.app.swipeUp()
        tour.shot("02 Home scrolled")
        tour.app.swipeDown()
        // a show from Home (an AniList list) is found on the sources, then its page opens
        if tour.openPoster(NSPredicate(format: "identifier == 'poster'"), name: "a show from Home") {
            let page = tour.waitForAny(["detail.play", "detail.premiere", "episode.1", "listing.notfound", "error.state"],
                                       timeout: 30, step: "A show from Home opens")
            tour.shot("02b A show from Home")
            if page == "listing.notfound" { tour.problem("A show from Home is on no source") }
            tour.goBack()
        }

        // Browse and one listing
        tour.openTab("Browse")
        tour.shot("03 Browse")
        let popular = tour.app.buttons.matching(NSPredicate(format: "label CONTAINS 'Popular'")).firstMatch
        if popular.waitForExistence(timeout: 5) {
            popular.tap()
            tour.waitForAny(["poster", "error.state"], timeout: 30, step: "All-Time Popular loads")
            tour.shot("04 All-Time Popular")
            tour.goBack()
        } else {
            tour.problem("Browse has no All-Time Popular")
        }

        // The schedule: this week, then a season
        tour.openTab("Schedule")
        tour.waitForAny(["schedule.show"], timeout: 30, step: "This week's schedule loads")
        tour.shot("04b Schedule")
        let seasons = tour.app.buttons["Seasons"].firstMatch
        if seasons.waitForExistence(timeout: 5) {
            seasons.tap()
            tour.waitForAny(["poster"], timeout: 30, step: "This season's anime load")
            tour.shot("04c Seasons")
        }

        // Search, then the show
        if tour.search("Frieren") {
            tour.waitForAny(["poster", "error.state"], timeout: 45, step: "Search answers")
            tour.shot("05 Search results")
        }
        guard tour.openPoster(NSPredicate(format: "identifier == 'poster' AND label CONTAINS[c] 'Frieren'"), name: "Frieren") else {
            tour.finish()
            return
        }
        tour.waitForAny(["detail.play", "episode.1", "error.state"], timeout: 60, step: "Episodes load")
        tour.shot("06 Show")

        // the order of the episodes, where it's over them: the last one first, and back
        let order = tour.app.buttons["Oldest First"].firstMatch
        if order.exists, order.isHittable {
            order.tap()
            let last = tour.element("episode.28")
            if !last.waitToBeTapped(4) { tour.problem("Newest First didn't put the last episode first") }
            tour.shot("06b Newest first")
            tour.app.buttons["Newest First"].firstMatch.tap()
            if !episode1Shows(tour) { tour.problem("Oldest First didn't bring the first episode back") }
        }

        // Playback
        let play = tour.app.buttons["detail.play"].firstMatch
        let episode1 = tour.element("episode.1")
        if play.waitForExistence(timeout: 5), play.isEnabled {
            play.tap()
        } else if episode1.exists {
            episode1.tap() // a tap plays it
        } else {
            tour.problem("Nothing to play")
        }
        let video = tour.element("player.video")
        if video.waitForExistence(timeout: 15) {
            tour.waitForValue(of: video, toStartWith: "Playing", timeout: 75, step: "Playback starts")
            tour.shot("07 Player")
            let picture = tour.app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.25)) // clear of the buttons
            let scrubber = tour.element("player.scrubber")
            if !scrubber.exists { picture.tap() } // (upright they're up already, under the picture)
            tour.shot("08 Player controls")
            // turning the phone carries on where it was (it once started the episode over)
            let before = playedSeconds(scrubber)
            tour.log("Scrubber at \(before.map(String.init) ?? "?") s")
            XCUIDevice.shared.orientation = .landscapeLeft
            sleep(4)
            tour.shot("08b Player turned")
            XCUIDevice.shared.orientation = .portrait
            sleep(2)
            if !video.exists {
                tour.problem("Turning the phone closed the player")
            } else {
                if !scrubber.exists { picture.tap(); _ = scrubber.waitForExistence(timeout: 3) }
                let after = playedSeconds(scrubber)
                if let before, let after, after + 3 < before {
                    tour.problem("Turning the phone started the episode over (\(before) s → \(after) s)")
                } else {
                    tour.log("Turned and back: \(before.map(String.init) ?? "?") s → \(after.map(String.init) ?? "?") s")
                }
            }
            // the controls hide by themselves after a few seconds (and a tap toggles them), so
            // try a few times
            // (a tap as they fade does nothing, so it counts once the player has gone)
            let close = tour.element("player.close")
            for _ in 0..<8 where video.exists {
                if close.exists, close.isHittable {
                    close.tap()
                    _ = video.waitForNonExistence(timeout: 3)
                } else {
                    picture.tap()
                    _ = close.waitForExistence(timeout: 2)
                }
            }
            if video.exists { tour.problem("The player didn't close") }
        } else {
            tour.problem("The player didn't open")
            tour.shot("07 After play")
        }

        // Another season opens in the show page's place, not on top of it: one Back is search
        tour.showRelated(timeout: 15)
        let season = tour.element("franchise.card")
        if season.waitForExistence(timeout: 15) {
            // (unfolded it's down the page on the left, which scrolls by itself)
            if !season.isHittable {
                let page = tour.app.windows.firstMatch
                page.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.8)).press(forDuration: 0.05, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.25)))
                usleep(800_000)
            }
            let name = season.label
            season.tap()
            // the page is that season's now, on its episodes
            // (its other seasons out of sight again; they say which one it is, below)
            let start = Date.now
            func isOpen() -> Bool {
                // one page: on its episodes, the other seasons out of sight again; two: marked among them
                if !season.exists { return true }
                let current = tour.element("franchise.current")
                return current.exists && current.label == name
            }
            while Date.now.timeIntervalSince(start) < 30, !isOpen() { usleep(300_000) }
            if isOpen() {
                let took = Date.now.timeIntervalSince(start)
                tour.log("✅ Opened \(name) in the page's place in \(String(format: "%.1f", took)) s")
                tour.shot("06c Another season")
                // the switch is quick, and the season's marked among the others
                if took > 6 { tour.problem("Switching seasons took \(String(format: "%.1f", took)) s") }
                tour.showRelated(timeout: 5)
                let current = tour.element("franchise.current")
                if !current.waitForExistence(timeout: 5) || current.label != name { tour.problem("\(name) isn't marked as the one that's open") }
                // Back: in the navigation bar unfolded, in iPhone Duo's vertical bar on the outer
                // display; else the edge swipe
                let back = tour.app.buttons.matching(NSPredicate(format: "identifier == 'BackButton' OR label == 'Back'")).firstMatch
                if back.exists, back.isHittable {
                    back.tap()
                } else {
                    tour.app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
                        .press(forDuration: 0.1, thenDragTo: tour.app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
                }
                if tour.element("poster").waitForExistence(timeout: 8) {
                    tour.log("✅ One Back returns to the search")
                } else {
                    tour.problem("Back after switching seasons didn't return to the search")
                }
            } else {
                tour.problem("\(name) didn't open from the seasons row")
            }
        } else {
            tour.log("No other season to open")
        }

        // Library (the show is in history now), and Settings from the gear every tab has
        tour.openTab("Library")
        tour.shot("09 Library")
        let settings = tour.app.buttons["settings.open"].firstMatch
        if settings.waitForExistence(timeout: 5) {
            settings.tap()
            if tour.app.navigationBars["Settings"].waitForExistence(timeout: 5) {
                tour.shot("10 Settings")
            } else {
                tour.problem("Settings didn't open")
            }
        } else {
            tour.problem("No Settings button")
        }
        tour.finish()
    }

    /// Launch to the home feed on screen, timed by the app itself (process start to feed), three
    /// times: the first loads the feed from the site, later ones show the saved feed at once.
    @MainActor
    func test4LaunchToHomeFeed() throws {
        var times: [String] = []
        for run in 1...3 {
            let app = launchApp()
            let feed = app.descendants(matching: .any).matching(identifier: "home.feed").firstMatch
            let start = Date.now
            var value = ""
            while Date.now.timeIntervalSince(start) < 45 {
                value = feed.exists ? (feed.value as? String ?? "") : ""
                if value.hasPrefix("ready") { break }
                usleep(250_000)
            }
            // "ready 9.72 app 5.60 screen 5.10 saved": from process start, from the app's own code
            // starting, the first screen's appearance, and where the feed came from
            let parts = value.split(separator: " ")
            let line = parts.count >= 7
                ? "\(parts[1]) s from process start, \(parts[3]) s from the app's code (first screen at \(parts[5]) s), \(parts[6]) feed"
                : "not ready after 45 s"
            times.append("launch \(run): \(line)")
            print("SCIROO-UI ⏱ Launch \(run) to home feed: \(line) (measured by the app)")
            // the next launch() replaces this instance (terminating explicitly can fail here)
        }
        let attachment = XCTAttachment(string: times.joined(separator: "\n"))
        attachment.name = "Launch to home feed"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Flinging the home feed with posters loading as they scroll in: the app keeps up and
    /// stays responsive.
    @MainActor
    func test3HomeScroll() throws {
        let app = launchApp()
        let tour = Tour(app: app, test: self)
        tour.waitForAny(["spotlight", "poster"], timeout: 45, step: "Home loads")
        let feed = app.scrollViews.firstMatch
        for _ in 0..<4 { feed.swipeUp(velocity: .fast) }
        tour.shot("Home flung to the bottom")
        for _ in 0..<4 { feed.swipeDown(velocity: .fast) }
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "spotlight").firstMatch.waitForExistence(timeout: 10),
                      "Home should be back at the top")
    }

    /// Flinging a long episode grid (One Piece, 1,100+ episodes).
    @MainActor
    func test2EpisodeGridScroll() throws {
        // straight to the search (the app's UI-test hook), so this measures the grid, not typing
        let app = launchApp(searching: "One Piece")
        let tour = Tour(app: app, test: self)
        guard tour.openPoster(NSPredicate(format: "identifier == 'poster' AND label ==[c] 'One Piece'"), name: "One Piece") else { return }
        // the grid is lazy: later cells don't exist until scrolled to
        guard tour.element("episode.1").waitForExistence(timeout: 60) else {
            tour.shot("One Piece")
            return tour.problem("One Piece episodes didn't load")
        }
        tour.shot("One Piece episodes")
        let grid = app.scrollViews.firstMatch
        for _ in 0..<8 { grid.swipeUp(velocity: .fast) }
        tour.shot("One Piece, far down the grid")
        // far down a 1,100-episode lazy grid, cells are still there and tappable
        let cells = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'episode.'"))
        XCTAssertGreaterThan(cells.count, 10, "the grid should have cells on screen after scrolling")
    }

    /// One Piece has one season and many movies: a movie opened from its Movies row leads back
    /// to One Piece (its Series row), and back it goes, in the same page.
    @MainActor
    func test5MovieLeadsBackToItsSeries() throws {
        let app = launchApp(searching: "One Piece")
        let tour = Tour(app: app, test: self)
        guard tour.openPoster(NSPredicate(format: "identifier == 'poster' AND label ==[c] 'One Piece'"), name: "One Piece") else { return }
        let current = tour.element("franchise.current")
        func waitForCurrent(_ name: String) -> Bool {
            let start = Date.now
            while Date.now.timeIntervalSince(start) < 30 {
                if current.exists, current.label.localizedCaseInsensitiveCompare(name) == .orderedSame { return true }
                usleep(300_000)
            }
            return false
        }
        // the Movies row's first card (the row is lazy: cards further along don't exist yet),
        // once the rows are in (they come from AniList after the page), brought fully into view
        let movie = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'franchise.card' AND value == 'Movies'")).firstMatch
        // (the UI tests follow the live suites, which spend AniList's minute: the page asks again
        // once it lets requests through, about a minute on)
        tour.showRelated(timeout: 80)
        _ = app.descendants(matching: .any).matching(identifier: "franchise.card").firstMatch.waitForExistence(timeout: 10)
        guard tour.scrollIntoView(movie) else {
            tour.shot("One Piece, no movie")
            tour.problem("One Piece's page has no movie to open")
            return tour.finish()
        }
        let name = movie.label
        movie.tap()
        guard waitForCurrent(name) else {
            tour.shot("One Piece movie didn't open")
            tour.problem("\(name) didn't open from One Piece's Movies row")
            return tour.finish()
        }
        tour.log("✅ Opened \(name)")
        tour.shot("A One Piece movie")
        let series = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'franchise.card' AND label ==[c] 'ONE PIECE'")).firstMatch
        guard tour.scrollIntoView(series) else {
            tour.shot("A One Piece movie, no way back")
            tour.problem("\(name)'s page has no way back to One Piece")
            return tour.finish()
        }
        series.tap()
        // One Piece has one season, so its page has no Series row (nothing marked as viewed):
        // back on it, the movie is an ordinary card in its Movies row again
        let movieAgain = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'franchise.card' AND value == 'Movies' AND label == %@", name)).firstMatch
        tour.showRelated(timeout: 30)
        if movieAgain.waitForExistence(timeout: 10) {
            tour.log("✅ Back to One Piece from its movie")
            tour.shot("Back to One Piece")
        } else {
            tour.shot("Back to One Piece didn't open")
            tour.problem("Back to One Piece didn't open")
        }
        tour.finish()
    }

    /// Skipping on from the middle of an episode, going back to it, then leaving the app for a
    /// while (`SCIROO_AWAY` seconds, a minute if not given) and pressing Play on the way back.
    @MainActor
    func test6SkippingLeavingAndComingBack() throws {
        let away = ProcessInfo.processInfo.environment["SCIROO_AWAY"].flatMap(UInt32.init) ?? 60
        executionTimeAllowance = TimeInterval(away) + 420
        let tour = Tour(app: launchApp(searching: "Frieren"), test: self)
        guard tour.openPoster(NSPredicate(format: "identifier == 'poster' AND label CONTAINS[c] 'Frieren'"), name: "Frieren") else { return }
        let first = tour.element("episode.1")
        guard first.waitForExistence(timeout: 60) else { return tour.problem("No episodes") }
        first.tap()
        let video = tour.element("player.video"), scrubber = tour.element("player.scrubber")
        guard video.waitForExistence(timeout: 15) else { return tour.problem("The player didn't open") }
        tour.waitForValue(of: video, toStartWith: "Playing", timeout: 75, step: "Episode 1 plays")

        /// The controls hide by themselves: brought back when they're needed.
        func press(_ name: String) {
            let button = tour.app.buttons[name].firstMatch
            for _ in 0..<6 {
                if button.exists, button.isHittable { button.tap(); return }
                tour.app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.25)).tap()
                _ = button.waitForExistence(timeout: 2)
            }
            tour.problem("No \(name) button")
        }
        func place() -> Int? {
            for _ in 0..<6 where !scrubber.exists { tour.app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.25)).tap(); _ = scrubber.waitForExistence(timeout: 2) }
            return playedSeconds(scrubber)
        }
        func wait(for episode: String, step: String, timeout: TimeInterval = 60) {
            let label = NSPredicate(format: "label ENDSWITH %@", "episode \(episode)")
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: label, object: video)], timeout: 10)
            tour.waitForValue(of: video, toStartWith: "Playing", timeout: timeout, step: step)
        }

        for _ in 0..<18 { press("Forward 10 Seconds") }
        tour.waitForValue(of: video, toStartWith: "Playing", timeout: 40, step: "Plays on from further in")
        let middle = place() ?? 0
        tour.log("In the middle of episode 1: \(middle) s")
        if middle < 120 { tour.problem("Skipping forward only got to \(middle) s") }

        press("Next Episode")
        wait(for: "2", step: "Episode 2 plays")
        let second = place() ?? -1
        tour.shot("Episode 2 after skipping")
        if (0..<60).contains(second) { tour.log("✅ Episode 2 started at its start (\(second) s)") }
        else { tour.problem("Episode 2 started at \(second) s") }

        press("Previous Episode")
        wait(for: "1", step: "Episode 1 plays again")
        let back = place() ?? -1
        if abs(back - middle) < 45 { tour.log("✅ Episode 1 carried on (\(middle) s → \(back) s)") }
        else { tour.problem("Episode 1 was left at \(middle) s and came back at \(back) s") }

        press("Pause")
        sleep(1)
        XCUIDevice.shared.press(.home)
        tour.log("Away for \(away) s")
        sleep(away)
        tour.app.activate()
        _ = video.waitForExistence(timeout: 10)
        sleep(1) // about as long as it takes to reach for Play
        press("Play")
        let pressed = Date.now
        tour.waitForValue(of: video, toStartWith: "Playing", timeout: 60, step: "Plays after \(away) s away")
        let took = Date.now.timeIntervalSince(pressed)
        tour.shot("Back after \(away) s")
        if took > 8 { tour.problem("Coming back took \(String(format: "%.1f", took)) s to play") }
        let after = place() ?? -1
        if abs(after - back) < 45 { tour.log("✅ Carried on where it was (\(back) s → \(after) s)") }
        else { tour.problem("Left at \(back) s, came back at \(after) s") }
        tour.finish()
    }

    /// The player's menus, opened as it plays: each stays up, still, for as long as you look at
    /// it (the controls once hid themselves from under it), and goes when you're done.
    @MainActor
    func test7MenusStayOpenWhileItPlays() throws {
        let tour = Tour(app: launchApp(searching: "Frieren"), test: self)
        guard tour.openPoster(NSPredicate(format: "identifier == 'poster' AND label CONTAINS[c] 'Frieren'"), name: "Frieren") else { return }
        let first = tour.element("episode.1")
        guard first.waitForExistence(timeout: 60) else { return tour.problem("No episodes") }
        first.tap()
        let video = tour.element("player.video")
        guard video.waitForExistence(timeout: 15) else { return tour.problem("The player didn't open") }
        tour.waitForValue(of: video, toStartWith: "Playing", timeout: 75, step: "Episode 1 plays")
        for (menu, item) in [("Playback Options", "Fill Screen"), ("Subtitles", "Show Earlier")] {
            let button = tour.app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", menu)).firstMatch
            // (upright they stay, under the picture)
            if !button.waitToBeTapped(2) { tour.app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.25)).tap() }
            guard button.waitForExistence(timeout: 3) else { tour.problem("No \(menu) button"); continue }
            button.tap()
            let inside = tour.app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", item)).firstMatch
            guard inside.waitForExistence(timeout: 4) else { tour.problem("\(menu) didn't open"); continue }
            print("SCIROO-UI MENU \(menu) open \(Date.now.timeIntervalSince1970)")
            tour.shot("\(menu) menu")
            Thread.sleep(forTimeInterval: 9)
            print("SCIROO-UI MENU \(menu) checked \(Date.now.timeIntervalSince1970)")
            if inside.exists { tour.log("✅ \(menu) stayed open") } else { tour.problem("\(menu) closed by itself") }
            // a touch elsewhere closes it, and only that: here it's over the time line
            let place = playedSeconds(tour.element("player.scrubber")) ?? 0
            if inside.exists { tour.app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.635)).tap() }
            Thread.sleep(forTimeInterval: 1)
            if inside.exists { tour.problem("\(menu) didn't close") }
            if let now = playedSeconds(tour.element("player.scrubber")), abs(now - place) > 20 { tour.problem("Closing \(menu) went to \(now) s") }
        }
        tour.finish()
    }

    /// Every state of the player on a real episode, a picture of each (kept in the report, and in
    /// `SCIROO_SHOTS` when that's a folder), with the controls held up to look at.
    @MainActor
    func test8PlayerGallery() throws {
        let tour = Tour(app: launchApp(searching: "Frieren", holdingControls: true), test: self)
        let app = tour.app
        guard tour.openPoster(NSPredicate(format: "identifier == 'poster' AND label CONTAINS[c] 'Frieren'"), name: "Frieren") else { return }
        let play = tour.element("detail.play")
        guard play.waitForExistence(timeout: 60) else { return tour.problem("No Play button") }
        Thread.sleep(forTimeInterval: 1.5)
        play.tap()
        let video = tour.element("player.video")
        guard video.waitForExistence(timeout: 15) else { return tour.problem("The player didn't open") }
        tour.shot("player 00 opening")
        tour.waitForValue(of: video, toStartWith: "Playing", timeout: 75, step: "Episode 1 plays")
        func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
        /// The controls up, whatever the last tap did.
        func controls() {
            for _ in 0..<3 where !app.buttons["Playback Options"].firstMatch.isHittable { // (out of sight, it's still found)
                tour.app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.22)).tap(); pause(1)
            }
        }
        func tapAway() { tour.app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.22)).tap(); pause(0.8); controls() }
        let line = tour.element("player.scrubber")
        func jump(to fraction: Double) { line.coordinate(withNormalizedOffset: CGVector(dx: 0.16 + 0.68 * fraction, dy: 0.5)).tap(); pause(2.5) }

        pause(1)
        tour.shot("player 01 opening of the episode")
        jump(to: 0.35)
        tour.shot("player 02 controls")

        app.buttons["Playback Options"].firstMatch.tap(); pause(1)
        tour.shot("player 03 options")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Speed'")).firstMatch.tap(); pause(1)
        tour.shot("player 04 speed")
        app.buttons["1×"].firstMatch.tap(); pause(1); controls()
        app.buttons["Subtitles"].firstMatch.tap(); pause(1)
        tour.shot("player 05 subtitles")
        tapAway()

        let airPlay = app.buttons["AirPlay"].firstMatch, before = airPlay.frame
        airPlay.tap(); pause(1.5)
        tour.shot("player 06 AirPlay")
        tapAway(); pause(1)
        tour.shot("player 07 after AirPlay")
        if airPlay.frame != before { tour.problem("AirPlay's button changed size: \(before) → \(airPlay.frame)") }

        // just the picture, and everything under it again
        tour.app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.22)).tap(); pause(1)
        tour.shot("player 08 just the picture")
        if app.buttons["Playback Options"].firstMatch.isHittable { tour.problem("A touch of the picture didn't put the controls away") }
        controls()

        // held down the line, so the picture there has time to come
        let from = line.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
        from.press(forDuration: 0.1, thenDragTo: line.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 2.5)
        pause(1.5)
        tour.shot("player 10 after scrubbing")

        app.buttons["Pause"].firstMatch.tap(); pause(0.8)
        tour.shot("player 11 paused")
        if !(video.value as? String ?? "").hasPrefix("Paused") { tour.problem("Pause didn't: \(video.value ?? "")") }
        app.buttons["Play"].firstMatch.tap(); pause(0.5)

        // the picture: twice on its right, and once more; held; then the controls locked
        let right = tour.app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.42))
        right.doubleTap(); right.tap()
        tour.shot("player 13 skipping by taps")
        pause(1.5)
        right.press(forDuration: 2)
        pause(0.5)
        controls()
        app.buttons["Playback Options"].firstMatch.tap(); pause(0.8)
        app.buttons["Lock Controls"].firstMatch.tap(); pause(0.8)
        tour.shot("player 14 locked")
        tour.app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); pause(0.4)
        let unlock = tour.element("player.unlock")
        if unlock.waitForExistence(timeout: 3) { unlock.tap(); pause(0.8) } else { tour.problem("No way to unlock") }

        controls()
        jump(to: 0.97)
        tour.shot("player 12 up next")
        jump(to: 0.4)
        tour.finish()
    }

    /// The episodes, in the player held upright: under the picture all along, with the controls, while it
    /// plays on; another one picked; and a long runner's far end.
    @MainActor
    func test9EpisodesInThePlayer() throws {
        for (show, count) in [("One Piece", 1000), ("Frieren", 28)] {
            let tour = Tour(app: launchApp(searching: show), test: self)
            let app = tour.app
            guard tour.openPoster(NSPredicate(format: "identifier == 'poster' AND label CONTAINS[c] %@", show), name: show) else { return }
            let play = tour.element("detail.play")
            guard play.waitForExistence(timeout: 60) else { return tour.problem("No Play button") }
            Thread.sleep(forTimeInterval: 1.5)
            play.tap()
            let video = tour.element("player.video")
            guard video.waitForExistence(timeout: 15) else { return tour.problem("The player didn't open") }
            tour.waitForValue(of: video, toStartWith: "Playing", timeout: 75, step: "\(show) plays")
            func episode(_ number: Int) -> XCUIElement {
                app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Episode \(number),' OR label == 'Episode \(number)'")).firstMatch
            }
            Thread.sleep(forTimeInterval: 5)
            tour.shot("episodes \(show)")
            if !episode(2).isHittable { tour.problem("The episodes aren't under the picture") }
            if !app.buttons["Playback Options"].firstMatch.isHittable { tour.problem("The controls went, with nothing under them") }
            if app.buttons["player.episodes.open"].firstMatch.exists { tour.problem("A button for the episodes that are there") }

            if count > 40 {
                app.buttons["Go to Episode"].firstMatch.tap()
                Thread.sleep(forTimeInterval: 0.8)
                tour.shot("episodes \(show), go to")
                app.buttons.matching(NSPredicate(format: "label BEGINSWITH '901'")).firstMatch.tap()
                Thread.sleep(forTimeInterval: 1.5)
                tour.shot("episodes \(show), 901")
                if !episode(901).isHittable { tour.problem("Go to 901 didn't") }
                tour.element("player.close").tap()
                continue
            }
            // just the picture, and back
            let picture = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.25))
            picture.tap()
            Thread.sleep(forTimeInterval: 1.2)
            tour.shot("episodes \(show), just the picture")
            // (out of sight they're still found, but not to be touched)
            if app.buttons["Playback Options"].firstMatch.isHittable || episode(2).isHittable { tour.problem("A touch of the picture didn't put the rest away") }
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).tap()
            if !app.buttons["Playback Options"].firstMatch.waitToBeTapped(3) { tour.problem("Another touch didn't bring it back") }
            if !episode(3).waitToBeTapped(3) { tour.problem("Episode 3 isn't there to pick") }
            episode(3).tap()
            let third = NSPredicate(format: "label CONTAINS 'episode 3' AND value BEGINSWITH 'Playing'")
            if XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: third, object: video)], timeout: 60) != .completed {
                tour.problem("Episode 3 didn't play: \(video.label), \(video.value ?? "")")
            }
            tour.shot("episodes \(show), at 3")
            tour.finish()
        }
    }

    /// The player on a half-open iPhone Duo: everything on both of its halves can be pressed, as a book and
    /// as a laptop. (A test can't fold the phone: fold it first; flat, there's nothing to do here.)
    @MainActor
    func test12FoldedPlayer() throws {
        let tour = Tour(app: launchApp(searching: "One Piece"), test: self)
        let app = tour.app, device = XCUIDevice.shared
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        guard tour.openPoster(NSPredicate(format: "identifier == 'poster' AND label BEGINSWITH[c] 'One Piece'"), name: "One Piece") else { return }
        let play = tour.element("detail.play"), video = tour.element("player.video"), close = tour.element("player.close")
        for (way, name) in [(UIDeviceOrientation.portrait, "one way"), (.landscapeLeft, "the other way")] {
            device.orientation = way
            Thread.sleep(forTimeInterval: 1.5)
            guard play.waitForExistence(timeout: 60) else { return tour.problem("No Play button") }
            Thread.sleep(forTimeInterval: 1)
            play.tap()
            guard video.waitForExistence(timeout: 15) else { return tour.problem("The player didn't open") }
            tour.waitForValue(of: video, toStartWith: "Playing", timeout: 75, step: "Plays, \(name)")
            Thread.sleep(forTimeInterval: 1)
            tour.shot("folded, \(name)")
            // flat: the picture's own half would be all of the screen
            guard video.frame.width < app.frame.width * 0.8 || video.frame.height < app.frame.height * 0.8 else {
                tour.log("The phone's flat: nothing to check")
                close.tap()
                return
            }
            app.buttons["Pause"].firstMatch.tap()
            tour.waitForValue(of: video, toStartWith: "Paused", timeout: 5, step: "Pause, \(name)")
            app.buttons["Play"].firstMatch.tap()
            tour.waitForValue(of: video, toStartWith: "Playing", timeout: 10, step: "Play, \(name)")
            // (the player's own: the show's page under it has one too)
            let jump = app.buttons.matching(NSPredicate(format: "label == 'Go to Episode'")).allElementsBoundByIndex.last { $0.isHittable }
            jump?.tap()
            let stop = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '901'")).firstMatch
            if stop.waitForExistence(timeout: 3) {
                stop.tap()
                Thread.sleep(forTimeInterval: 1.5)
                tour.shot("folded, \(name), 901")
                if !app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Episode 901'")).allElementsBoundByIndex.contains(where: \.isHittable) { tour.problem("Go to 901 didn't, \(name)") }
            } else {
                tour.problem("Go to didn't open, \(name)")
            }
            app.buttons["Playback Options"].firstMatch.tap()
            if !app.buttons["Lock Controls"].firstMatch.waitForExistence(timeout: 3), !app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Speed'")).firstMatch.exists { tour.problem("No options, \(name)") }
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.97)).tap()
            Thread.sleep(forTimeInterval: 1)
            close.tap()
            if !video.waitForNonExistence(timeout: 4) { return tour.problem("Close didn't, \(name)") }
        }
        tour.finish()
    }

    /// The phone turned at any moment: as the player opens, with the controls up, with the
    /// episodes up. It goes on, laid out for the way it's held.
    @MainActor
    func test10TurningThePhone() throws {
        let tour = Tour(app: launchApp(searching: "Frieren"), test: self)
        let app = tour.app, device = XCUIDevice.shared
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait } // (however it ends)
        guard tour.openPoster(NSPredicate(format: "identifier == 'poster' AND label CONTAINS[c] 'Frieren'"), name: "Frieren") else { return }
        let play = tour.element("detail.play"), video = tour.element("player.video"), close = tour.element("player.close")
        for (index, way) in [UIDeviceOrientation.landscapeLeft, .landscapeRight, .landscapeLeft].enumerated() {
            guard play.waitForExistence(timeout: 60) else { return tour.problem("No Play button") }
            Thread.sleep(forTimeInterval: 1.5)
            play.tap()
            // at once; as it slides up; once it's there
            Thread.sleep(forTimeInterval: [0, 0.35, 2][index])
            device.orientation = way
            guard video.waitForExistence(timeout: 15) else { return tour.problem("Turned as it opened (\(index)): no player") }
            tour.waitForValue(of: video, toStartWith: "Playing", timeout: 75, step: "Turned as it opened (\(index)): it plays")
            let closeList = app.buttons["Close Episodes"].firstMatch, episodes = app.buttons["player.episodes.open"].firstMatch
            func up(_ button: XCUIElement) -> Bool {
                for _ in 0..<4 where !button.exists {
                    tour.app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.3)).tap()
                    _ = button.waitForExistence(timeout: 1.5)
                }
                return button.exists
            }
            guard up(episodes) else { return tour.problem("Turned as it opened (\(index)): no controls") }
            for button in [app.buttons["player.skip"].firstMatch, close, episodes] where button.exists && button.frame.height > 90 {
                tour.problem("A button lies over the others: \(button.label), \(button.frame)")
            }
            let screen = app.frame
            if !screen.contains(close.frame) || !screen.contains(episodes.frame) { tour.problem("Controls off the screen: \(episodes.frame) in \(screen)") }
            tour.shot("turned \(index) controls")
            for _ in 0..<3 where !closeList.isHittable {
                // (from hidden, so there's the whole time they show for to reach it)
                _ = episodes.waitForNonExistence(timeout: 8)
                if up(episodes), episodes.isHittable { episodes.tap() }
                _ = closeList.waitToBeTapped(2)
            }
            guard closeList.isHittable else { return tour.problem("The episodes didn't open, turned") }
            Thread.sleep(forTimeInterval: 0.8)
            tour.shot("turned \(index) episodes")
            device.orientation = .portrait
            Thread.sleep(forTimeInterval: 1.5)
            // (upright they're under the picture, with the controls)
            guard app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Episode 2,'")).firstMatch.waitToBeTapped(6) else {
                return tour.problem("Turned with the episodes up: they went")
            }
            tour.shot("turned \(index) episodes, back upright")
            if closeList.exists { tour.problem("The list from the other way up is still there") }
            guard up(close) else { return tour.problem("Turned back: no controls") }
            device.orientation = way
            Thread.sleep(forTimeInterval: 1)
            device.orientation = .portrait
            Thread.sleep(forTimeInterval: 1)
            tour.waitForValue(of: video, toStartWith: "Playing", timeout: 10, step: "Turned there and back with the controls up")
            guard up(close) else { return tour.problem("Turned there and back: no controls") }
            close.tap()
        }
        tour.finish()
    }

        /// Every transition in the app, one after another and unhurried, each marked with its time: to be
    /// filmed and looked at (`SCIROO_MOTION` picks some of the parts: home, show, player, tabs).
    @MainActor
    func test11Motion() throws {
        let parts = Set((ProcessInfo.processInfo.environment["SCIROO_MOTION"] ?? "home,show,player,tabs").split(separator: ",").map(String.init))
        func part(_ name: String, searching: String? = nil, _ walk: (Tour, XCUIApplication, (String) -> Void) -> Void) {
            guard parts.contains(name) else { return }
            let tour = Tour(app: launchApp(searching: searching, animated: true), test: self)
            walk(tour, tour.app) { step in print(String(format: "SCIROO-MARK %.2f %@ %@", Date.now.timeIntervalSince1970, name, step)) }
            tour.finish()
        }
        func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
        /// A drag down the middle of what scrolls, as a thumb would.
        func drag(_ app: XCUIApplication, from: CGFloat, to: CGFloat, x: CGFloat = 0.4, fast: Bool = false) {
            let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: x, dy: from))
            start.press(forDuration: 0.02, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: x, dy: to)),
                        withVelocity: fast ? .fast : .default, thenHoldForDuration: fast ? 0 : 0.02)
        }

        part("home") { tour, app, mark in
            guard tour.element("spotlight").waitForExistence(timeout: 45) else { return tour.problem("No hero") }
            pause(2)
            for index in 1...5 {
                mark("hero \(index)")
                app.scrollViews["home.hero"].firstMatch.swipeLeft(); pause(1.2)
                tour.shot("hero \(index)")
                let middle = app.windows.firstMatch.frame.midX
                let words = app.buttons.matching(NSPredicate(format: "identifier == 'spotlight' AND value BEGINSWITH %@", "Number \(index + 1) ")).firstMatch
                if !words.exists || !(words.frame.minX..<words.frame.maxX).contains(middle * 0.5) { tour.problem("The hero's show \(index + 1) isn't up") }
            }
            mark("feed down"); drag(app, from: 0.85, to: 0.2, fast: true); pause(1.2)
            mark("feed down again"); drag(app, from: 0.85, to: 0.2, fast: true); pause(1.2)
            mark("feed up"); drag(app, from: 0.3, to: 0.95, fast: true); pause(1.2)
        }

        part("show", searching: "Frieren") { tour, app, mark in
            guard tour.openPoster(NSPredicate(format: "identifier == 'poster' AND label CONTAINS[c] 'Frieren'"), name: "Frieren") else { return }
            mark("page opens"); pause(4)
            for index in 1...4 { mark("down \(index)"); drag(app, from: 0.8, to: 0.25); pause(0.7) }
            mark("fling down"); drag(app, from: 0.8, to: 0.15, fast: true); pause(1.5)
            for index in 1...2 { mark("up \(index)"); drag(app, from: 0.3, to: 0.85); pause(0.7) }
            mark("fling up"); drag(app, from: 0.2, to: 0.9, fast: true); pause(1.2); drag(app, from: 0.2, to: 0.9, fast: true); pause(1.2)
            let more = tour.element("detail.synopsis.more")
            if more.exists, more.isHittable { mark("synopsis"); more.tap(); pause(1); more.tap(); pause(1) }
            let rest = app.buttons["Seasons & Movies"].firstMatch
            if rest.exists { mark("related"); rest.tap(); pause(1.2); tour.shot("related") }
            let season = tour.element("franchise.card")
            if season.exists, season.isHittable { mark("another season"); season.tap(); pause(4); tour.shot("another season") }
            let back = app.buttons["BackButton"].firstMatch
            if back.exists { mark("back"); back.tap(); pause(1.5) }
        }

        // a thousand episodes flicked through, their pictures arriving on the way
        part("fling", searching: "One Piece") { tour, app, mark in
            guard tour.openPoster(NSPredicate(format: "identifier == 'poster' AND label CONTAINS[c] 'One Piece'"), name: "One Piece") else { return }
            pause(4)
            for index in 1...9 { mark("fling \(index)"); drag(app, from: 0.85, to: 0.15, fast: true); pause(index % 3 == 0 ? 1.5 : 0.1) }
        }

        part("player", searching: "Frieren") { tour, app, mark in
            guard tour.openPoster(NSPredicate(format: "identifier == 'poster' AND label CONTAINS[c] 'Frieren'"), name: "Frieren") else { return }
            let play = tour.element("detail.play"), video = tour.element("player.video")
            guard play.waitForExistence(timeout: 60) else { return tour.problem("No Play button") }
            pause(2)
            mark("player opens"); play.tap()
            tour.waitForValue(of: video, toStartWith: "Playing", timeout: 75, step: "Plays")
            pause(5) // the controls go
            func up(_ button: XCUIElement) {
                for _ in 0..<4 where !button.exists { tour.app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.25)).tap(); _ = button.waitForExistence(timeout: 1.5) }
            }
            let picture = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.25))
            mark("just the picture"); picture.tap(); pause(1.2)
            mark("and back"); app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).tap(); pause(1.2)
            for index in 1...2 { mark("row along \(index)"); app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.84)).press(forDuration: 0.02, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.84)), withVelocity: index == 2 ? .fast : .default, thenHoldForDuration: 0); pause(0.8) }
            up(tour.element("player.scrubber"))
            let line = tour.element("player.scrubber")
            mark("scrub")
            line.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: line.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 2)
            pause(2)
            mark("double tap"); tour.app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.4)).doubleTap(); pause(1.5)
            up(tour.element("player.close"))
            mark("player closes"); tour.element("player.close").tap(); pause(1.5)
        }

        part("tabs") { tour, app, mark in
            guard tour.element("spotlight").waitForExistence(timeout: 45) else { return tour.problem("No hero") }
            mark("browse"); tour.openTab("Browse"); pause(1.5)
            let list = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Popular'")).firstMatch
            if list.waitForExistence(timeout: 5) { mark("a list"); list.tap(); pause(2.5); drag(app, from: 0.85, to: 0.2, fast: true); pause(1); mark("back"); tour.goBack(); pause(1.2) }
            mark("schedule"); tour.openTab("Schedule"); pause(3); tour.shot("schedule")
            let days = app.buttons.matching(identifier: "schedule.day")
            for index in [2, 5] where days.count > index {
                let day = days.element(boundBy: index)
                if day.isEnabled, day.isHittable { mark("day \(index)"); day.tap(); pause(1.2); tour.shot("schedule day \(index)"); drag(app, from: 0.2, to: 0.95, fast: true); drag(app, from: 0.2, to: 0.95, fast: true); drag(app, from: 0.2, to: 0.95, fast: true); pause(0.8) }
            }
            if app.buttons["Seasons"].firstMatch.exists { mark("seasons"); app.buttons["Seasons"].firstMatch.tap(); pause(2.5); tour.shot("seasons") }
            if app.buttons["Previous season"].firstMatch.exists { mark("previous season"); app.buttons["Previous season"].firstMatch.tap(); pause(2.5) }
            mark("library"); tour.openTab("Library"); pause(1.2)
            if app.buttons["Downloads"].firstMatch.exists { mark("downloads"); app.buttons["Downloads"].firstMatch.tap(); pause(1) }
            tour.openTab("Home"); pause(0.5)
            let settings = app.buttons["Settings"].firstMatch
            if settings.waitForExistence(timeout: 3) { mark("settings"); settings.tap(); pause(1.5); tour.shot("settings"); mark("settings close"); app.buttons["Done"].firstMatch.tap(); pause(1.2) } else { tour.problem("No Settings on Home") }
            mark("search"); tour.openTab("Search"); pause(1.5)
        }
    }

    @MainActor
    private func launchApp(searching query: String? = nil, holdingControls: Bool = false, animated: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTesting", "YES"]
        if holdingControls { app.launchArguments += ["-uiTestHoldControls", "YES"] }
        if let query { app.launchArguments += ["-uiTestSearch", query] }
        if animated { app.launchArguments += ["-uiTestAnimations", "YES"] }
        app.launch()
        return app
    }
}

@MainActor private func episode1Shows(_ tour: Tour) -> Bool { tour.element("episode.1").waitToBeTapped(4) }

/// Steps of a UI test: waits that record a problem instead of stopping, screenshots kept in the
/// result bundle, and a log attached at the end.
@MainActor
struct Tour {
    let app: XCUIApplication
    let test: XCTestCase
    let notes = Notes()

    final class Notes {
        var lines: [String] = []
    }

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func shot(_ name: String) {
        dismissChallengeIfShown()
        // (turned, the app's own comes out cropped)
        let isTurned = XCUIDevice.shared.orientation.isLandscape
        let screenshot = isTurned ? XCUIScreen.main.screenshot() : app.screenshot()
        if let folder = ProcessInfo.processInfo.environment["SCIROO_SHOTS"] {
            let image = screenshot.image
            let upright = isTurned ? UIGraphicsImageRenderer(size: image.size).pngData { _ in image.draw(at: .zero) } : screenshot.pngRepresentation
            try? upright.write(to: URL(filePath: folder).appending(path: name.replacingOccurrences(of: " ", with: "-") + ".png"))
        }
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        test.add(attachment)
        log("📸 \(name)")
    }

    func log(_ line: String) {
        notes.lines.append(line)
        print("SCIROO-UI \(line)")
    }

    func problem(_ message: String) {
        log("❌ \(message)")
        XCTFail(message)
    }

    /// Waits for any of the identifiers; Cloudflare's sheet is noted and dismissed on the way.
    /// One query per poll (each XCUITest query waits for the app to settle, which is slow while
    /// images load), so the time logged includes that overhead: the live suites time the app.
    @discardableResult
    func waitForAny(_ identifiers: [String], timeout: TimeInterval, step: String) -> String? {
        let start = Date.now
        let query = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier IN %@", identifiers + ["cloudflare.challenge"])).firstMatch
        while Date.now.timeIntervalSince(start) < timeout {
            if query.exists {
                let identifier = query.identifier
                if identifier == "cloudflare.challenge" {
                    dismissChallengeIfShown()
                    continue
                }
                let seconds = Date.now.timeIntervalSince(start)
                if identifier == "error.state" {
                    problem("\(step): error after \(String(format: "%.1f", seconds)) s — \(errorText())")
                } else {
                    log("✅ \(step) in \(String(format: "%.1f", seconds)) s (with test overhead)")
                }
                return identifier
            }
            usleep(200_000)
        }
        problem("\(step): nothing after \(Int(timeout)) s")
        return nil
    }

    func waitForValue(of element: XCUIElement, toStartWith prefix: String, timeout: TimeInterval, step: String) {
        let start = Date.now
        var last = ""
        while Date.now.timeIntervalSince(start) < timeout {
            if dismissChallengeIfShown() { continue }
            last = element.value as? String ?? ""
            if last.hasPrefix(prefix) {
                log("✅ \(step) in \(String(format: "%.1f", Date.now.timeIntervalSince(start))) s")
                return
            }
            if last.hasPrefix("Failed") { break }
            usleep(250_000)
        }
        problem("\(step): \(last.isEmpty ? "no state" : last)")
    }

    /// A show's seasons, movies and specials, in place of its episodes.
    func showRelated(timeout: TimeInterval) {
        let rest = app.buttons["Seasons & Movies"].firstMatch
        if rest.waitForExistence(timeout: timeout) {
            if !rest.isHittable { app.swipeUp() }
            rest.tap()
        }
    }

    func openTab(_ name: String) {
        let button = app.tabBars.buttons[name].exists ? app.tabBars.buttons[name] : app.buttons[name].firstMatch
        if button.waitForExistence(timeout: 5) { button.tap() } else { problem("No \(name) tab") }
    }

    /// Opens the Search tab and searches. The field can be a search field or a text field
    /// depending on where the system puts it (in the tab bar, or under the title).
    @discardableResult
    func search(_ text: String) -> Bool {
        openTab("Search")
        let candidates = [
            app.searchFields.firstMatch,
            app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Anime title' OR label == 'Anime title'")).firstMatch,
            app.textFields.firstMatch,
        ]
        let start = Date.now
        var attempt = 0
        while Date.now.timeIntervalSince(start) < 15 {
            // searched before: it's in Recent, and the field may be tucked away above the list
            let recent = app.buttons.matching(NSPredicate(format: "label ==[c] %@", text)).firstMatch
            if recent.exists, recent.isHittable {
                recent.tap()
                log("✅ Searched “\(text)” (from Recent)")
                return true
            }
            if let field = candidates.first(where: { $0.exists && $0.isHittable }) {
                field.tap()
                field.typeText(text + "\n")
                log("✅ Searched “\(text)”")
                return true
            }
            attempt += 1
            // the search tab may need a second tap to bring its field up
            if attempt == 10 { openTab("Search") }
            usleep(300_000)
        }
        shot("No search field")
        log("Elements: " + app.debugDescription.split(separator: "\n").prefix(60).joined(separator: " | "))
        problem("No search field")
        return false
    }

    /// Taps a result and waits for its page; taps again if a sheet (Cloudflare's check for a
    /// source that didn't answer) took the first tap.
    @discardableResult
    func openPoster(_ predicate: NSPredicate, name: String) -> Bool {
        let poster = app.descendants(matching: .any).matching(predicate).firstMatch
        guard poster.waitForExistence(timeout: 45) else {
            problem("No \(name) in the results")
            return false
        }
        for _ in 0..<3 {
            dismissChallengeIfShown()
            if poster.isHittable { poster.tap() }
            let opened = ["listing.finding", "detail.loading", "detail.play", "episode.1", "error.state"]
            let start = Date.now
            while Date.now.timeIntervalSince(start) < 6 {
                if opened.contains(where: { element($0).exists }) {
                    log("✅ Opened \(name)")
                    return true
                }
                if dismissChallengeIfShown() { break }
                usleep(300_000)
            }
        }
        shot("\(name) didn't open")
        problem("\(name) didn't open")
        return false
    }

    /// Scrolls until `element` is wholly on screen (not just its edge: a tap lands in its middle),
    /// a third of a screen at a time; it may not exist until scrolled to. False if it never shows.
    func scrollIntoView(_ element: XCUIElement, attempts: Int = 14) -> Bool {
        let screen = app.windows.firstMatch.frame
        for _ in 0..<attempts {
            if element.exists {
                let frame = element.frame
                if frame.minY >= screen.minY + screen.height * 0.08, frame.maxY <= screen.maxY - screen.height * 0.08 {
                    return element.isHittable
                }
                nudge(up: frame.midY > screen.midY)
            } else {
                nudge(up: true)
            }
        }
        return false
    }

    /// Scrolls the page by about a third of the screen, without a fling.
    func nudge(up: Bool) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: up ? 0.7 : 0.35))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: up ? 0.35 : 0.7))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    func goBack() {
        let back = app.navigationBars.buttons.firstMatch
        if back.exists { back.tap() }
    }

    /// Cloudflare's verification sheet: screenshot it, note it, and cancel it.
    @discardableResult
    func dismissChallengeIfShown() -> Bool {
        guard element("cloudflare.challenge").exists else { return false }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Cloudflare challenge"
        attachment.lifetime = .keepAlways
        test.add(attachment)
        log("⚠️ Cloudflare challenge shown")
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.exists { cancel.tap() }
        sleep(1)
        return true
    }

    private func errorText() -> String {
        let error = element("error.state")
        return error.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " · ")
    }

    func finish() {
        let attachment = XCTAttachment(string: notes.lines.joined(separator: "\n"))
        attachment.name = "Tour log"
        attachment.lifetime = .keepAlways
        test.add(attachment)
    }
}

/// The seconds played, from the scrubber's value ("1:05 of 24:00").
@MainActor private func playedSeconds(_ element: XCUIElement) -> Int? {
    // read in one go: the controls hide by themselves, between asking whether it's there and its value
    guard let value = (try? element.snapshot())?.value as? String, let first = value.split(separator: " ").first else { return nil }
    let parts = first.split(separator: ":").compactMap { Int($0) }
    guard !parts.isEmpty else { return nil }
    return parts.reduce(0) { $0 * 60 + $1 }
}

extension XCUIElement {
    /// There, and to be touched. (The player's list is made before it's asked for: until then it's
    /// there, off the screen.)
    @MainActor func waitToBeTapped(_ timeout: TimeInterval) -> Bool {
        let end = Date.now.addingTimeInterval(timeout)
        while Date.now < end {
            if exists, isHittable { return true }
            usleep(100_000)
        }
        return false
    }
}
