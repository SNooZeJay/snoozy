import XCTest
@testable import Snoozy

final class YouTubeMusicProviderTests: XCTestCase {
    /// Trimmed from a live `WEB_REMIX` songs search. Keeps the exact nesting the
    /// parser walks so a schema drift breaks a test before it breaks search.
    private let songsFixture = """
    {
      "contents": {
        "tabbedSearchResultsRenderer": {
          "tabs": [
            {
              "tabRenderer": {
                "content": {
                  "sectionListRenderer": {
                    "contents": [
                      {
                        "musicShelfRenderer": {
                          "title": { "runs": [{ "text": "Songs" }] },
                          "contents": [
                            {
                              "musicResponsiveListItemRenderer": {
                                "flexColumns": [
                                  {
                                    "musicResponsiveListItemFlexColumnRenderer": {
                                      "text": { "runs": [{ "text": "Fresh" }] }
                                    }
                                  },
                                  {
                                    "musicResponsiveListItemFlexColumnRenderer": {
                                      "text": {
                                        "runs": [
                                          { "text": "Daft Punk" },
                                          { "text": " • " },
                                          { "text": "Homework" },
                                          { "text": " • " },
                                          { "text": "4:05" }
                                        ]
                                      }
                                    }
                                  }
                                ],
                                "thumbnail": {
                                  "musicThumbnailRenderer": {
                                    "thumbnail": {
                                      "thumbnails": [
                                        {
                                          "url": "https://yt3.googleusercontent.com/abc123=w60-h60-l90-rj",
                                          "width": 60,
                                          "height": 60
                                        },
                                        {
                                          "url": "https://yt3.googleusercontent.com/abc123=w120-h120-l90-rj",
                                          "width": 120,
                                          "height": 120
                                        }
                                      ]
                                    }
                                  }
                                },
                                "playlistItemData": { "videoId": "ep76vmKxtfI" },
                                "badges": [
                                  {
                                    "musicInlineBadgeRenderer": {
                                      "icon": { "iconType": "MUSIC_EXPLICIT_BADGE" }
                                    }
                                  }
                                ]
                              }
                            }
                          ]
                        }
                      }
                    ]
                  }
                }
              }
            }
          ]
        }
      }
    }
    """

    func testParsesSongsShelf() throws {
        let tracks = try YouTubeMusicProvider.tracks(from: Data(songsFixture.utf8))
        XCTAssertEqual(tracks.count, 1)

        let track = try XCTUnwrap(tracks.first)
        XCTAssertEqual(track.id, "ep76vmKxtfI")
        XCTAssertEqual(track.provider, .youTube)
        XCTAssertEqual(track.title, "Fresh")
        XCTAssertEqual(track.artist, "Daft Punk")
        XCTAssertEqual(track.album, "Homework")
        XCTAssertEqual(track.duration, 245, accuracy: 0.001)
        XCTAssertTrue(track.isExplicit)
        XCTAssertEqual(
            track.artworkURLString,
            "https://yt3.googleusercontent.com/abc123=w544-h544-l90-rj"
        )
        XCTAssertTrue(track.canPlayInApp)
        XCTAssertEqual(track.asTrack.onlineID, "ep76vmKxtfI")
        XCTAssertEqual(track.asTrack.onlineCacheKey, "youTube:ep76vmKxtfI")
    }

    func testNonJSONIsADecodingFailure() {
        XCTAssertThrowsError(try YouTubeMusicProvider.tracks(from: Data("not json".utf8)))
    }

    func testMissingShelfIsAnEmptyResult() throws {
        let data = Data(#"{"contents":{}}"#.utf8)
        XCTAssertEqual(try YouTubeMusicProvider.tracks(from: data).count, 0)
    }

    func testSubtitleWithoutAlbumKeepsArtistAndDuration() {
        let metadata = YouTubeMusicProvider.parseSubtitle("Aphex Twin • 6:31")
        XCTAssertEqual(metadata.artist, "Aphex Twin")
        XCTAssertEqual(metadata.album, "")
        XCTAssertEqual(metadata.duration, 391)
    }

    func testClockDurations() {
        XCTAssertEqual(YouTubeMusicProvider.parseClockDuration("4:05"), 245)
        XCTAssertEqual(YouTubeMusicProvider.parseClockDuration("1:02:03"), 3723)
        XCTAssertEqual(YouTubeMusicProvider.parseClockDuration("47"), 47)
        XCTAssertNil(YouTubeMusicProvider.parseClockDuration("4:0x"))
        XCTAssertNil(YouTubeMusicProvider.parseClockDuration("0:00"))
    }

    func testArtworkUpscaleLeavesUnknownShapesAlone() {
        XCTAssertEqual(
            YouTubeMusicProvider.upscaleArtwork("https://example.com/a.jpg"),
            "https://example.com/a.jpg"
        )
    }
}

final class StreamCacheIdentityTests: XCTestCase {
    func testIdentifierKeyIsStable() {
        XCTAssertEqual(
            StreamCache.cacheKey(forIdentifier: "youTube:ep76vmKxtfI"),
            StreamCache.cacheKey(forIdentifier: "youTube:ep76vmKxtfI")
        )
        XCTAssertNotEqual(
            StreamCache.cacheKey(forIdentifier: "youTube:ep76vmKxtfI"),
            StreamCache.cacheKey(forIdentifier: "youTube:different")
        )
    }

    func testIdentifierAndURLKeysDoNotCollide() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/audio.m4a"))
        XCTAssertNotEqual(
            StreamCache.cacheKey(for: url),
            StreamCache.cacheKey(forIdentifier: url.absoluteString)
        )
    }

    func testExplicitFilter() {
        XCTAssertTrue(ExplicitContentFilter.includeAll.allows(explicit: true))
        XCTAssertTrue(ExplicitContentFilter.includeAll.allows(explicit: false))
        XCTAssertFalse(ExplicitContentFilter.sfwOnly.allows(explicit: true))
        XCTAssertTrue(ExplicitContentFilter.sfwOnly.allows(explicit: false))
        XCTAssertTrue(ExplicitContentFilter.explicitOnly.allows(explicit: true))
        XCTAssertFalse(ExplicitContentFilter.explicitOnly.allows(explicit: false))
    }
}

final class OnlineArtistGroupingTests: XCTestCase {
    private func makeTrack(id: String, artist: String, provider: MusicProviderID = .youTube) -> OnlineTrack {
        OnlineTrack(id: id, provider: provider, title: id, artist: artist, album: "Album", duration: 100)
    }

    func testGroupsByArtistInFirstSeenOrderWithProvidersMerged() {
        let sections = [
            OnlineTrackSection(provider: .youTube, tracks: [
                makeTrack(id: "dp1", artist: "Daft Punk"),
                makeTrack(id: "dp1", artist: "Daft Punk"),
                makeTrack(id: "b1", artist: "Bicep"),
            ]),
            OnlineTrackSection(provider: .audius, tracks: [
                makeTrack(id: "dp2", artist: "daft punk", provider: .audius),
            ]),
        ]

        let groups = OnlineArtistGrouping.groups(from: sections)

        XCTAssertEqual(groups.map(\.name), ["Daft Punk", "Bicep"])
        XCTAssertEqual(groups.first?.tracks.map(\.id), ["dp1", "dp2"])
        XCTAssertEqual(groups.first?.providers, [.youTube, .audius])
    }

    func testExcludesGenericAndExcludedArtists() {
        let sections = [
            OnlineTrackSection(provider: .youTube, tracks: [
                makeTrack(id: "x1", artist: "YouTube Music"),
                makeTrack(id: "x2", artist: "Local Act"),
                makeTrack(id: "x3", artist: "  "),
            ]),
        ]

        let groups = OnlineArtistGrouping.groups(from: sections, excluding: ["local act"])

        XCTAssertTrue(groups.isEmpty)
    }
}
