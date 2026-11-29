import XCTest

/// More › Extension runtime, as a person uses it (docs/extensions-and-sync/design.md, E-1): starts the embedded Java VM
/// with the extension host and waits for its answer to host.hello, which names the VM. Run in the simulator by
/// .github/workflows/ios.yml with a build that has the runtime's package; a build without it disables the button, and
/// the test is skipped. The screen's lines are printed (BM_UI_RESULT) for the workflow to report.
final class ExtensionRuntimeUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testStartAndSayHello() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        // The runtime also writes the process's stderr to its cache folder (ios-ui-test.sh reports it).
        app.launchEnvironment["BM_EXTENSION_STDERR"] = "1"
        app.launch()

        let more = app.tabBars.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 30), "no More tab")
        more.tap()
        let link = app.buttons["Extension runtime"]
        XCTAssertTrue(link.waitForExistence(timeout: 20), "no Extension runtime link in More")
        link.tap()
        let start = app.buttons["Start and say hello"]
        XCTAssertTrue(start.waitForExistence(timeout: 20), "no Start and say hello button")
        if !start.isEnabled {
            throw XCTSkip("this build has no extension runtime")
        }
        start.tap()

        let reply = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "OpenJ9")).firstMatch
        let answered = reply.waitForExistence(timeout: 300)
        for text in app.staticTexts.allElementsBoundByIndex where !text.label.isEmpty {
            print("BM_UI_RESULT: \(text.label.replacingOccurrences(of: "\n", with: " "))")
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Extension runtime"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(answered, "the host did not answer with a reply naming OpenJ9 within 300 s")
    }
}
