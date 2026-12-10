import XCTest

final class ArtistFlowUITests: XCTestCase {
    /// End-to-end tap-through: Home, Search, pick the online artist, open
    /// the profile with albums, press Play, and confirm playback starts.
    func testSearchArtistProfileAndPlaybackStarts() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(
            app.staticTexts["Home"].waitForExistence(timeout: 30),
            "Home screen did not appear"
        )
        app.buttons["Search"].tap()

        var field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 5) {
            field = app.textFields.firstMatch
        }
        XCTAssertTrue(field.waitForExistence(timeout: 15), "Search field did not appear")
        field.tap()
        field.typeText("Daft Punk")

        let artistRow = app.buttons["onlineArtistRow"].firstMatch
        XCTAssertTrue(
            artistRow.waitForExistence(timeout: 90),
            "Online artist row did not appear"
        )
        artistRow.tap()

        XCTAssertTrue(
            app.staticTexts["Daft Punk"].waitForExistence(timeout: 30),
            "Artist profile did not open"
        )
        XCTAssertTrue(
            app.staticTexts["Albums"].waitForExistence(timeout: 90),
            "Artist albums did not load"
        )

        let playButton = app.buttons["Play Daft Punk"].firstMatch
        XCTAssertTrue(playButton.waitForExistence(timeout: 15), "Artist Play button did not appear")

        let deadline = Date().addingTimeInterval(60)
        while !playButton.isEnabled && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertTrue(playButton.isEnabled, "Artist Play button never enabled")
        playButton.tap()

        let pauseButton = app.buttons["Pause"].firstMatch
        XCTAssertTrue(
            pauseButton.waitForExistence(timeout: 120),
            "Playback did not start after pressing Play on the artist profile"
        )
    }
}
