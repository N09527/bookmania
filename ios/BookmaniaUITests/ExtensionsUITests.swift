import XCTest

/// Browse › Extensions with Bookmania's test extension (docs/extensions-and-sync/design.md, E-2), as a person uses it:
/// adds the test repo, installs the extension, trusts its signer, and sees it installed and trusted. The repo and the
/// extension's data come from the local test server of ios/Tools/test-extension (https://127.0.0.1:8443, with a test
/// CA the simulator trusts), started by .github/workflows/ios.yml; nothing here reaches a real website. The
/// extension's HTTP requests go through the app (URLSession), so the server's log shows them. Needs a build with the
/// extension runtime; without it the Extensions link is not there, and the test is skipped.
final class ExtensionsUITests: XCTestCase {
    static let repo = "https://127.0.0.1:8443/index.json"

    override func setUp() {
        continueAfterFailure = false
    }

    func testAddTheTestRepoInstallAndTrust() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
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
        report(app)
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
