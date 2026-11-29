import XCTest

/// Browse › Extensions with Bookmania's test extension (docs/extensions-and-sync/design.md, E-2 to E-4), as a person
/// uses it: adds the test repo, installs the extension and trusts its signer (E-2); browses the source's popular list
/// and searches it (E-3); opens a work's details and chapters, and reads a chapter's pages (E-4). The repo and the
/// extension's data come from the local test server of ios/Tools/test-extension (https://127.0.0.1:8443, with a test
/// CA the simulator trusts), started by .github/workflows/ios.yml; nothing here reaches a real website. The
/// extension's HTTP requests go through the app (URLSession), so the server's log shows them. Needs a build with the
/// extension runtime; without it the Extensions link is not there, and the test is skipped.
final class ExtensionsUITests: XCTestCase {
    static let repo = "https://127.0.0.1:8443/index.json"

    override func setUp() {
        continueAfterFailure = false
    }

    func testInstallBrowseAndRead() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        // The runtime also writes the process's stderr to its cache folder (ios-ui-test.sh reports it).
        app.launchEnvironment["BM_EXTENSION_STDERR"] = "1"
        app.launch()

        let browse = app.tabBars.buttons["Browse"]
        require(browse.waitForExistence(timeout: 30), "no Browse tab", app)
        browse.tap()
        let extensions = app.buttons["Extensions"]
        if !extensions.waitForExistence(timeout: 10) {
            throw XCTSkip("this build has no extension runtime")
        }
        extensions.tap()
        step("Extensions opened")

        // The runtime starts; then Repos, where the test repo is added (Bookmania comes with none).
        let repos = app.buttons["Repos"]
        require(repos.waitForExistence(timeout: 300), "the Extensions screen did not load", app)
        repos.tap()
        let add = app.buttons["Add"]
        require(add.waitForExistence(timeout: 300), "no Add button on Repos", app)
        add.tap()
        let field = app.alerts.textFields.firstMatch
        require(field.waitForExistence(timeout: 10), "no address field", app)
        field.tap()
        field.typeText(Self.repo)
        app.alerts.buttons["Add"].tap()
        require(element(app, containing: "Bookmania test repo").waitForExistence(timeout: 120), "the test repo was not added", app)
        step("repo added")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Install the test extension. It is not trusted yet (its signer is not the repo's key): Trust is offered.
        let install = app.buttons["Install"]
        require(install.waitForExistence(timeout: 60), "the test extension is not offered", app)
        install.tap()
        step("installing")
        let trust = app.buttons["Trust"]
        require(trust.waitForExistence(timeout: 300), "no Trust button after installing", app)
        require(element(app, containing: "Not trusted").exists, "the installed extension is not marked as not trusted", app)
        step("installed, not trusted")
        trust.tap()
        let confirm = app.alerts.buttons["Trust"]
        require(confirm.waitForExistence(timeout: 10), "no trust confirmation", app)
        confirm.tap()

        // Trusted: the mark and the button are gone, and the extension is still listed.
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: element(app, containing: "Not trusted"))
        require(XCTWaiter().wait(for: [gone], timeout: 120) == .completed, "still not trusted", app)
        require(element(app, containing: "Bookmania Test").exists, "the installed extension is not listed", app)
        step("trusted")

        // E-3: the source is listed in Browse; its popular list and a search come from the test server.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let source = element(app, containing: "Bookmania Test")
        require(source.waitForExistence(timeout: 30), "the test source is not listed in Browse", app)
        source.tap()
        require(element(app, containing: "Bookmania Test One").waitForExistence(timeout: 120), "the popular list did not load", app)
        require(element(app, containing: "Bookmania Test Two").exists, "the popular list is incomplete", app)
        step("popular listed")

        // Two fingers resize the grid: spreading them snaps to wider covers (fewer in a row), closing them to
        // narrower ones. The setting is the library's too.
        let firstCell = button(app, containing: "Bookmania Test One")
        let atFirst = firstCell.frame.width
        app.scrollViews.firstMatch.pinch(withScale: 1.6, velocity: 1)
        require(waitUntil(15) { firstCell.frame.width > atFirst * 1.2 },
                "spreading two fingers did not widen the covers (\(atFirst) -> \(firstCell.frame.width))", app)
        step("spread: \(Int(atFirst)) -> \(Int(firstCell.frame.width)) pt")
        let spread = firstCell.frame.width
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        // Closing on the cover in the right column: a pinch over the whole grid starts its fingers at the screen's
        // edges, and the one at the left edge goes to the navigation's swipe back [inferred: the close did nothing].
        button(app, containing: "Bookmania Test Two").pinch(withScale: 0.4, velocity: -1)
        require(waitUntil(15) { firstCell.frame.width < spread * 0.85 },
                "closing two fingers did not narrow the covers (\(spread) -> \(firstCell.frame.width))", app)
        step("closed: \(Int(spread)) -> \(Int(firstCell.frame.width)) pt")
        let sourceWidth = firstCell.frame.width

        // E-3: the source's settings. The test source's switch lists only the first popular work: the source takes the
        // change, and the listing loads again when the settings close.
        app.buttons["Listing"].tap()
        let settings = app.buttons["Settings"]
        require(settings.waitForExistence(timeout: 10), "no Settings in the source's menu", app)
        settings.tap()
        let firstOnly = app.switches.firstMatch
        require(firstOnly.waitForExistence(timeout: 120), "the source's settings did not load", app)
        require((firstOnly.value as? String) == "0", "the setting is not off at first", app)
        // The switch itself, at the row's end (a tap on the label does not change it).
        firstOnly.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: firstOnly)
        require(XCTWaiter().wait(for: [on], timeout: 60) == .completed, "the setting did not change", app)
        app.buttons["Done"].tap()
        let twoGone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                                object: element(app, containing: "Bookmania Test Two"))
        require(XCTWaiter().wait(for: [twoGone], timeout: 120) == .completed, "the setting did not change the popular list", app)
        require(element(app, containing: "Bookmania Test One").waitForExistence(timeout: 30), "the popular list lost its first work", app)
        step("setting changed the listing")

        let search = app.searchFields.firstMatch
        require(search.waitForExistence(timeout: 10), "no search field", app)
        search.tap()
        search.typeText("third\n")
        let found = element(app, containing: "Third Test Work")
        require(found.waitForExistence(timeout: 120), "the search found nothing", app)
        step("search found")

        // E-4: the work's details and chapters, and a chapter's pages in the online reader. The test server puts this
        // work behind a check like Cloudflare's (E-2): the check shows in a window of its own and closes once its
        // script set the clearance cookie; the details come with the request sent again. (The window can be gone
        // before it is seen: the server's log, in the report, shows the check.)
        found.tap()
        if app.descendants(matching: .any)["cloudflare_help"].waitForExistence(timeout: 30) {
            step("Cloudflare-like check shown")
        }
        require(element(app, containing: "Test Author").waitForExistence(timeout: 120), "the details did not load", app)
        let chapter = element(app, containing: "Chapter 1")
        require(chapter.waitForExistence(timeout: 60), "the chapters did not load", app)
        step("details and chapters")

        // E-5: in the library (there are no categories, so it is added at once).
        let addToLibrary = app.buttons["Add to library"]
        require(addToLibrary.waitForExistence(timeout: 10), "no Add to library button", app)
        addToLibrary.tap()
        require(app.buttons["In library"].waitForExistence(timeout: 10), "the work was not added to the library", app)
        step("added to the library")
        chapter.tap()
        let indicator = app.staticTexts["online_reader_page"]
        require(indicator.waitForExistence(timeout: 120), "the reader shows no pages", app)
        require(indicator.label == "1 / 3", "the reader is not at page 1 of 3: \(indicator.label)", app)
        // The first image is shown once its download ends: no spinner and no error.
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 0"), object: app.activityIndicators)
        require(XCTWaiter().wait(for: [loaded], timeout: 120) == .completed, "the first page's image did not load", app)
        require(!element(app, containing: "This image cannot be read").exists, "the first page's image is unreadable", app)
        step("page 1 shown")
        app.swipeLeft()
        let second = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "2 / 3"), object: indicator)
        require(XCTWaiter().wait(for: [second], timeout: 30) == .completed, "swiping did not turn to page 2", app)
        step("page 2 shown")

        // E-5: the reader keeps the page; the library lists the work, and Recents the chapter read.
        let close = app.buttons["Close"]
        require(close.waitForExistence(timeout: 10), "no Close button in the reader", app)
        close.tap()
        require(element(app, containing: "Page 2").waitForExistence(timeout: 30), "the chapter does not show the page reached", app)
        step("page kept")
        app.tabBars.buttons["Library"].tap()
        require(element(app, containing: "Third Test Work").waitForExistence(timeout: 30), "the library does not list the work", app)
        step("in the library")

        // The library's grid has the size the source's pinch left, and two fingers resize it too.
        let libraryCell = button(app, containing: "Third Test Work")
        let inLibrary = libraryCell.frame.width
        require(abs(inLibrary - sourceWidth) < 30,
                "the library's covers are not the size the source's pinch left (\(inLibrary), \(sourceWidth))", app)
        app.scrollViews.firstMatch.pinch(withScale: 1.6, velocity: 1)
        require(waitUntil(15) { libraryCell.frame.width > inLibrary * 1.2 },
                "spreading two fingers did not widen the library's covers (\(inLibrary) -> \(libraryCell.frame.width))", app)
        step("library spread: \(Int(inLibrary)) -> \(Int(libraryCell.frame.width)) pt")
        app.tabBars.buttons["Recents"].tap()
        require(element(app, containing: "Chapter 1").waitForExistence(timeout: 30), "Recents does not list the chapter read", app)
        step("in Recents")
        report(app)
    }

    /// The first button whose label contains `text`: a grid's cell (its frame is the cell's).
    private func button(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Checks `condition` every half second until it holds or `timeout` seconds pass.
    private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        return condition()
    }

    /// The first element whose label contains `text` (a Toggle's or a row's texts are often one element).
    private func element(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func require(_ condition: Bool, _ message: String, _ app: XCUIApplication) {
        if !condition {
            report(app)
            XCTFail(message)
        }
    }

    private func step(_ name: String) {
        print("BM_UI_RESULT: step: \(name)")
    }

    /// What the screen shows (texts and an alert's message), for the workflow's annotation, and a screenshot.
    private func report(_ app: XCUIApplication) {
        for alert in app.alerts.allElementsBoundByIndex {
            print("BM_UI_RESULT: alert: \(alert.label) \(alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | "))")
        }
        for text in app.staticTexts.allElementsBoundByIndex where !text.label.isEmpty {
            print("BM_UI_RESULT: \(text.label.replacingOccurrences(of: "\n", with: " "))")
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Extensions"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
