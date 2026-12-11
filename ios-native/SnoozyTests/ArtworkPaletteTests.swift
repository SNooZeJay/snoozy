import UIKit
import XCTest
@testable import Snoozy

final class ArtworkPaletteTests: XCTestCase {
    func testPaletteExtractedFromDecodedImage() {
        let size = CGSize(width: 16, height: 16)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }

        let palette = ArtworkPaletteExtractor.extract(
            from: image,
            cacheKey: "palette-test-\(UUID().uuidString)"
        )

        XCTAssertNotEqual(palette, .emeraldDefault)
    }

    func testPaletteDefaultsWithoutArtwork() {
        XCTAssertEqual(ArtworkPaletteExtractor.extract(from: nil), .emeraldDefault)
        XCTAssertEqual(
            ArtworkPaletteExtractor.extract(from: ""),
            .emeraldDefault
        )
    }
}
