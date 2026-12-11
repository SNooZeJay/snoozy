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
            OnlineTrackSection(provider: .youTube, tracks: [
                makeTrack(id: "dp2", artist: "daft punk"),
            ]),
        ]

        let groups = OnlineArtistGrouping.groups(from: sections)

        XCTAssertEqual(groups.map(\.name), ["Daft Punk", "Bicep"])
        XCTAssertEqual(groups.first?.tracks.map(\.id), ["dp1", "dp2"])
        XCTAssertEqual(groups.first?.providers, [.youTube])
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

final class YouTubeArtistPageTests: XCTestCase {
    private let searchFixture = """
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
                        "musicCardShelfRenderer": {
                          "title": { "runs": [{ "text": "Daft Punk" }] },
                          "subtitle": { "runs": [{ "text": "Artist • 68.5M monthly audience" }] },
                          "thumbnail": {
                            "musicThumbnailRenderer": {
                              "thumbnail": {
                                "thumbnails": [
                                  { "url": "https://example.com/artist=w60-h60-p-l90-rj", "width": 60, "height": 60 },
                                  { "url": "https://example.com/artist=w120-h120-p-l90-rj", "width": 120, "height": 120 }
                                ]
                              }
                            }
                          },
                          "onTap": {
                            "browseEndpoint": { "browseId": "UCRr1xG_2WIDs18a6cIiCxeA" }
                          }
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

    private let artistBrowseFixture = """
    {
      "header": {
        "musicImmersiveHeaderRenderer": {
          "title": { "runs": [{ "text": "Daft Punk" }] },
          "monthlyListenerCount": { "runs": [{ "text": "68.5M monthly audience" }] },
          "subscriptionButton": {
            "subscribeButtonRenderer": {
              "subscriberCountText": { "runs": [{ "text": "42M subscribers" }] }
            }
          },
          "thumbnail": {
            "musicThumbnailRenderer": {
              "thumbnail": {
                "thumbnails": [
                  { "url": "https://example.com/banner=w226-h226", "width": 226, "height": 226 }
                ]
              }
            }
          }
        }
      },
      "contents": {
        "singleColumnBrowseResultsRenderer": {
          "tabs": [
            {
              "tabRenderer": {
                "content": {
                  "sectionListRenderer": {
                    "contents": [
                      {
                        "musicShelfRenderer": {
                          "title": { "runs": [{ "text": "Top songs" }] },
                          "contents": [
                            {
                              "musicResponsiveListItemRenderer": {
                                "flexColumns": [
                                  { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Instant Crush" }] } } },
                                  { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Daft Punk" }] } } },
                                  { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "1.2B plays" }] } } },
                                  { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Random Access Memories" }] } } }
                                ],
                                "thumbnail": {
                                  "musicThumbnailRenderer": {
                                    "thumbnail": {
                                      "thumbnails": [
                                        { "url": "https://example.com/song=w60-h60-l90-rj", "width": 60, "height": 60 }
                                      ]
                                    }
                                  }
                                },
                                "playlistItemData": { "videoId": "abc123" }
                              }
                            }
                          ]
                        }
                      },
                      {
                        "musicCarouselShelfRenderer": {
                          "header": {
                            "musicCarouselShelfBasicHeaderRenderer": {
                              "title": { "runs": [{ "text": "Albums" }] }
                            }
                          },
                          "contents": [
                            {
                              "musicTwoRowItemRenderer": {
                                "title": { "runs": [{ "text": "Random Access Memories" }] },
                                "subtitle": { "runs": [{ "text": "2013" }] },
                                "thumbnail": {
                                  "musicThumbnailRenderer": {
                                    "thumbnail": {
                                      "thumbnails": [
                                        { "url": "https://example.com/album=w60-h60-l90-rj", "width": 60, "height": 60 }
                                      ]
                                    }
                                  }
                                },
                                "navigationEndpoint": {
                                  "browseEndpoint": { "browseId": "MPREb_test1" }
                                }
                              }
                            }
                          ]
                        }
                      },
                      {
                        "musicCarouselShelfRenderer": {
                          "header": {
                            "musicCarouselShelfBasicHeaderRenderer": {
                              "title": { "runs": [{ "text": "Singles & EPs" }] }
                            }
                          },
                          "contents": [
                            {
                              "musicTwoRowItemRenderer": {
                                "title": { "runs": [{ "text": "GLBTM (Studio Outtakes)" }] },
                                "subtitle": { "runs": [{ "text": "Single • 2023" }] },
                                "thumbnail": {
                                  "musicThumbnailRenderer": {
                                    "thumbnail": {
                                      "thumbnails": [
                                        { "url": "https://example.com/single=w60-h60-l90-rj", "width": 60, "height": 60 }
                                      ]
                                    }
                                  }
                                },
                                "navigationEndpoint": {
                                  "browseEndpoint": { "browseId": "MPREb_test2" }
                                }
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

    private let albumBrowseFixture = """
    {
      "contents": {
        "singleColumnBrowseResultsRenderer": {
          "tabs": [
            {
              "tabRenderer": {
                "content": {
                  "sectionListRenderer": {
                    "contents": [
                      {
                        "musicResponsiveHeaderRenderer": {
                          "title": { "runs": [{ "text": "Random Access Memories" }] },
                          "subtitle": { "runs": [{ "text": "Album • 2013" }] },
                          "thumbnail": {
                            "musicThumbnailRenderer": {
                              "thumbnail": {
                                "thumbnails": [
                                  { "url": "https://example.com/album=w544-h544-l90-rj", "width": 544, "height": 544 }
                                ]
                              }
                            }
                          }
                        }
                      },
                      {
                        "musicShelfRenderer": {
                          "contents": [
                            {
                              "musicResponsiveListItemRenderer": {
                                "flexColumns": [
                                  { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Give Life Back to Music" }] } } },
                                  { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Daft Punk" }] } } },
                                  { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "55M plays" }] } } },
                                  { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "4:36" }] } } }
                                ],
                                "thumbnail": {
                                  "musicThumbnailRenderer": {
                                    "thumbnail": {
                                      "thumbnails": [
                                        { "url": "https://example.com/song=w60-h60-l90-rj", "width": 60, "height": 60 }
                                      ]
                                    }
                                  }
                                },
                                "playlistItemData": { "videoId": "xyz789" }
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

    func testArtistCardParsesTopResult() throws {
        let card = try XCTUnwrap(YouTubeMusicProvider.artistCard(from: Data(searchFixture.utf8)))
        XCTAssertEqual(card.name, "Daft Punk")
        XCTAssertEqual(card.browseID, "UCRr1xG_2WIDs18a6cIiCxeA")
        XCTAssertEqual(card.monthlyListeners, "68.5M monthly audience")
        XCTAssertEqual(card.imageURLString, "https://example.com/artist=w544-h544-p-l90-rj")
    }

    func testArtistPageParsesSongsAlbumsAndSingles() {
        let page = YouTubeMusicProvider.artistPage(
            from: Data(artistBrowseFixture.utf8),
            browseID: "UCRr1xG_2WIDs18a6cIiCxeA",
            cardName: "Daft Punk",
            cardImageURLString: nil,
            cardMonthlyListeners: nil
        )

        XCTAssertEqual(page.name, "Daft Punk")
        XCTAssertEqual(page.monthlyListeners, "68.5M monthly audience")
        XCTAssertEqual(page.subscriberText, "42M subscribers")
        XCTAssertEqual(page.songs.count, 1)
        XCTAssertEqual(page.songs.first?.id, "abc123")
        XCTAssertEqual(page.songs.first?.album, "Random Access Memories")
        XCTAssertEqual(page.albums.map(\.id), ["MPREb_test1"])
        XCTAssertEqual(page.albums.first?.year, "2013")
        XCTAssertNil(page.albums.first?.kindLabel)
        XCTAssertEqual(page.singles.map(\.id), ["MPREb_test2"])
        XCTAssertEqual(page.singles.first?.kindLabel, "Single")
        XCTAssertEqual(page.singles.first?.year, "2023")
    }

    func testArtistPageParsesVideosAndRelatedArtists() {
        let fixture = """
        {"contents":{"singleColumnBrowseResultsRenderer":{"tabs":[{"tabRenderer":{"content":{"sectionListRenderer":{"contents":[
          {"musicCarouselShelfRenderer":{"header":{"musicCarouselShelfBasicHeaderRenderer":{"title":{"runs":[{"text":"Videos"}]}}},"contents":[
            {"musicTwoRowItemRenderer":{
              "title":{"runs":[{"text":"Instant Crush (Video)"}]},
              "subtitle":{"runs":[{"text":"Daft Punk • 923M views"}]},
              "navigationEndpoint":{
                "watchEndpoint":{"videoId":"vid123"},
                "browseEndpoint":{"browseId":"UCRr1xG_2WIDs18a6cIiCxeA","browseEndpointContextSupportedConfigs":{"browseEndpointContextMusicConfig":{"pageType":"MUSIC_PAGE_TYPE_ARTIST"}}}
              }
            }},
            {"musicTwoRowItemRenderer":{
              "title":{"runs":[{"text":"Capital Cities"}]},
              "subtitle":{"runs":[{"text":"28.1M monthly audience"}]},
              "navigationEndpoint":{
                "browseEndpoint":{"browseId":"UClxuMOFeLBJXk8nt-SolPvw","browseEndpointContextSupportedConfigs":{"browseEndpointContextMusicConfig":{"pageType":"MUSIC_PAGE_TYPE_ARTIST"}}}
              }
            }}
          ]}}
        ]}}}}]}}}
        """
        let page = YouTubeMusicProvider.artistPage(
            from: Data(fixture.utf8),
            browseID: "UCRr1xG_2WIDs18a6cIiCxeA",
            cardName: "Daft Punk",
            cardImageURLString: nil,
            cardMonthlyListeners: nil
        )

        XCTAssertEqual(page.videos.map(\.id), ["vid123"])
        XCTAssertEqual(page.videos.first?.title, "Instant Crush (Video)")
        XCTAssertEqual(page.videos.first?.artist, "Daft Punk")
        XCTAssertEqual(page.relatedArtists.map(\.id), ["UClxuMOFeLBJXk8nt-SolPvw"])
        XCTAssertEqual(page.relatedArtists.first?.name, "Capital Cities")
        XCTAssertEqual(page.relatedArtists.first?.monthlyListeners, "28.1M monthly audience")
    }

    func testRadioPanelParsesTracks() {
        let fixture = """
        {"contents":{"singleColumnBrowseResultsRenderer":{"tabs":[{"tabRenderer":{"content":{"sectionListRenderer":{"contents":[
          {"playlistPanelRenderer":{"contents":[
            {"playlistPanelVideoRenderer":{
              "videoId":"radio1",
              "title":{"runs":[{"text":"One More Time"}]},
              "longBylineText":{"runs":[{"text":"Daft Punk • One More Time • 2000"}]},
              "lengthText":{"runs":[{"text":"5:20"}]},
              "thumbnail":{"thumbnails":[{"url":"https://example.com/radio=w60-h60"}]}
            }},
            {"playlistPanelVideoRenderer":{
              "videoId":"radio2",
              "title":{"runs":[{"text":"Explicit Song"}]},
              "longBylineText":{"runs":[{"text":"Artist • Album • 2021"}]},
              "lengthText":{"runs":[{"text":"3:00"}]},
              "badges":[{"musicInlineBadgeRenderer":{"icon":{"iconType":"MUSIC_EXPLICIT_BADGE"}}}]
            }}
          ]}}
        ]}}}}]}}}
        """
        let tracks = YouTubeMusicProvider.radioTracks(from: Data(fixture.utf8))

        XCTAssertEqual(tracks.count, 2)
        XCTAssertEqual(tracks.first?.id, "radio1")
        XCTAssertEqual(tracks.first?.artist, "Daft Punk")
        XCTAssertEqual(tracks.first?.album, "One More Time")
        XCTAssertEqual(tracks.first?.duration ?? 0, 320, accuracy: 0.001)
        XCTAssertFalse(tracks.first?.isExplicit ?? true)
        XCTAssertTrue(tracks.last?.isExplicit ?? false)
    }

    func testDiscographyEndpointsFromShelfHeaders() {
        let fixture = """
        {"contents":{"singleColumnBrowseResultsRenderer":{"tabs":[{"tabRenderer":{"content":{"sectionListRenderer":{"contents":[
          {"musicCarouselShelfRenderer":{"header":{"musicCarouselShelfBasicHeaderRenderer":{"title":{"runs":[{"text":"Albums"}]},"navigationEndpoint":{"browseEndpoint":{"browseId":"MPADUCtest","params":"ggMIegYIARoCAQI%3D"}}}},"contents":[]}},
          {"musicCarouselShelfRenderer":{"header":{"musicCarouselShelfBasicHeaderRenderer":{"title":{"runs":[{"text":"Singles & EPs"}]},"navigationEndpoint":{"browseEndpoint":{"browseId":"MPADUCtest2","params":"ggMIegYIAhoCAQI%3D"}}}},"contents":[]}},
          {"musicCarouselShelfRenderer":{"header":{"musicCarouselShelfBasicHeaderRenderer":{"title":{"runs":[{"text":"Videos"}]},"navigationEndpoint":{"browseEndpoint":{"browseId":"VLother","params":"ggMCCAI%3D"}}}},"contents":[]}}
        ]}}}}]}}}
        """
        let endpoints = YouTubeMusicProvider.discographyEndpoints(from: Data(fixture.utf8))

        XCTAssertEqual(endpoints.albums?.browseID, "MPADUCtest")
        XCTAssertEqual(endpoints.albums?.params, "ggMIegYIARoCAQI%3D")
        XCTAssertEqual(endpoints.singles?.browseID, "MPADUCtest2")
        XCTAssertEqual(endpoints.singles?.params, "ggMIegYIAhoCAQI%3D")
    }

    func testDiscographyGridParsesAlbumsAndSingles() {
        let fixture = """
        {"contents":{"singleColumnBrowseResultsRenderer":{"tabs":[{"tabRenderer":{"content":{"sectionListRenderer":{"contents":[
          {"gridRenderer":{"items":[
            {"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"Album One"}]},"subtitle":{"runs":[{"text":"Album • 2020"}]},"navigationEndpoint":{"browseEndpoint":{"browseId":"MPREb_album1"}},"thumbnail":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"https://example.com/a=w226-h226"}]}}}}},
            {"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"Single One"}]},"subtitle":{"runs":[{"text":"Single • 2021"}]},"navigationEndpoint":{"browseEndpoint":{"browseId":"MPREb_single1"}}}},
            {"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"EP One"}]},"subtitle":{"runs":[{"text":"EP • 2022"}]},"navigationEndpoint":{"browseEndpoint":{"browseId":"MPREb_ep1"}}}}
          ]}}
        ]}}}}]}}}
        """
        let albums = YouTubeMusicProvider.discographyAlbums(
            from: Data(fixture.utf8),
            artistName: "Daft Punk",
            sectionTitle: "Albums"
        )

        XCTAssertEqual(albums.map(\.id), ["MPREb_album1", "MPREb_single1", "MPREb_ep1"])
        XCTAssertEqual(albums.first?.title, "Album One")
        XCTAssertEqual(albums.first?.year, "2020")
        XCTAssertNil(albums.first?.kindLabel)
        XCTAssertEqual(albums.first?.artworkURLString, "https://example.com/a=w544-h544")
        XCTAssertEqual(albums[1].kindLabel, "Single")
        XCTAssertEqual(albums[1].year, "2021")
        XCTAssertEqual(albums[2].kindLabel, "EP")
        XCTAssertEqual(albums[2].year, "2022")
    }

    func testDiscographyContinuationToken() {
        let fixture = """
        {"contents":[{"continuationItemRenderer":{"continuationEndpoint":{"token":"CONT123"}}}]}
        """
        XCTAssertEqual(YouTubeMusicProvider.continuationToken(from: Data(fixture.utf8)), "CONT123")

        let empty = """
        {"contents":[]}
        """
        XCTAssertNil(YouTubeMusicProvider.continuationToken(from: Data(empty.utf8)))
    }

    func testMergedDiscographyDeduplicatesShelfAndFullPages() {
        let page = YouTubeArtistPage(
            browseID: "UCtest",
            name: "Daft Punk",
            imageURLString: nil,
            monthlyListeners: nil,
            subscriberText: nil,
            songs: [],
            albums: [OnlineAlbum(id: "MPREb_a1", title: "A1", artistName: "Daft Punk")],
            singles: [OnlineAlbum(id: "MPREb_s1", title: "S1", artistName: "Daft Punk", kindLabel: "Single")],
            videos: [],
            relatedArtists: [],
            playlists: []
        )
        let merged = YouTubeMusicProvider.mergedDiscography(
            page,
            fullAlbums: [
                OnlineAlbum(id: "MPREb_a1", title: "A1", artistName: "Daft Punk"),
                OnlineAlbum(id: "MPREb_a2", title: "A2", artistName: "Daft Punk")
            ],
            fullSingles: [
                OnlineAlbum(id: "MPREb_s1", title: "S1", artistName: "Daft Punk", kindLabel: "Single"),
                OnlineAlbum(id: "MPREb_s2", title: "S2", artistName: "Daft Punk", kindLabel: "Single")
            ]
        )

        XCTAssertEqual(merged.albums.map(\.id), ["MPREb_a1", "MPREb_a2"])
        XCTAssertEqual(merged.singles.map(\.id), ["MPREb_s1", "MPREb_s2"])
    }

    func testTwoColumnAlbumPageParsesTracksFromSecondaryContents() {
        let fixture = """
        {"header":{"musicDetailHeaderRenderer":{"title":{"runs":[{"text":"Album Two"}]},"subtitle":{"runs":[{"text":"Album • daine • 2026"}]},"thumbnail":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"https://example.com/cover=w226-h226","width":226}]}}}}},
        "contents":{"twoColumnBrowseResultsRenderer":{
          "tabs":[{"tabRenderer":{"content":{"sectionListRenderer":{"contents":[{"musicDescriptionShelfRenderer":{"description":{"runs":[{"text":"About this album"}]}}}]}}}}],
          "secondaryContents":{"sectionListRenderer":{"contents":[
            {"musicShelfRenderer":{"contents":[
              {"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"vidA"},"flexColumns":[
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Song A"}]}}},
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"daine"}]}}},
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"33K plays"}]}}},
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"3:33"}]}}}
              ]}},
              {"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"vidB"},"flexColumns":[
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Song B"}]}}},
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":""}]}}},
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"71K plays"}]}}},
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"3:53"}]}}}
              ]}}
            ]}}
          ]}}}}}
        """
        let page = YouTubeMusicProvider.albumPage(
            from: Data(fixture.utf8),
            browseID: "MPREb_test",
            artistName: "daine",
            fallbackTitle: "Album Two",
            fallbackArtworkURLString: nil
        )

        XCTAssertEqual(page.album.title, "Album Two")
        XCTAssertEqual(page.album.kindLabel, "Album")
        XCTAssertEqual(page.album.year, "2026")
        XCTAssertEqual(page.songs.map(\.id), ["vidA", "vidB"])
        XCTAssertEqual(page.songs.first?.duration ?? 0, 213, accuracy: 0.001)
        XCTAssertEqual(page.songs.first?.album, "Album Two")
        // Album rows carry no thumbnail of their own; the header cover fills in.
        XCTAssertEqual(page.songs.first?.artworkURLString, "https://example.com/cover=w544-h544")
    }

    func testDiscographyGridReadsThumbnailRendererShape() {
        let fixture = """
        {"contents":{"singleColumnBrowseResultsRenderer":{"tabs":[{"tabRenderer":{"content":{"sectionListRenderer":{"contents":[
          {"gridRenderer":{"items":[
            {"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"Album One"}]},"subtitle":{"runs":[{"text":"Album • 2026"}]},"navigationEndpoint":{"browseEndpoint":{"browseId":"MPREb_t1"}},"thumbnailRenderer":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"https://example.com/g=w226-h226-l90-rj","width":226},{"url":"https://example.com/g=w544-h544-l90-rj","width":544}]}}}}}
          ]}}
        ]}}}}]}}}
        """
        let albums = YouTubeMusicProvider.discographyAlbums(
            from: Data(fixture.utf8),
            artistName: "daine",
            sectionTitle: "Albums"
        )

        XCTAssertEqual(albums.map(\.id), ["MPREb_t1"])
        XCTAssertEqual(albums.first?.artworkURLString, "https://example.com/g=w544-h544-l90-rj")
    }

    func testDiscographyMatchByTitle() {
        let albums = [
            OnlineAlbum(id: "MPREb_a1", title: "In Endless Awe & Agony", artistName: "daine", year: "2026")
        ]
        let singles = [
            OnlineAlbum(id: "MPREb_s1", title: "Wishing Well (Porches Version)", artistName: "daine", year: "2026", kindLabel: "Single")
        ]

        // Album keys arrive lowercased from Track.albumKey.
        XCTAssertEqual(
            YouTubeMusicProvider.discographyMatch(albums: albums, singles: singles, title: "in endless awe & agony")?.id,
            "MPREb_a1"
        )
        XCTAssertEqual(
            YouTubeMusicProvider.discographyMatch(albums: albums, singles: singles, title: "Wishing Well (Porches Version)")?.id,
            "MPREb_s1"
        )
        XCTAssertNil(
            YouTubeMusicProvider.discographyMatch(albums: albums, singles: singles, title: "nonexistent release")
        )
    }

    func testPlaylistPageParsesHeaderAndTracks() {
        let fixture = """
        {"header":{"musicResponsiveHeaderRenderer":{"title":{"runs":[{"text":"hypernext"}]},"subtitle":{"runs":[{"text":"Playlist"},{"text":" • "},{"text":"2026"}]},"thumbnail":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"https://example.com/p=w226-h226","width":226}]}}}}},
        "contents":{"twoColumnBrowseResultsRenderer":{
          "tabs":[{"tabRenderer":{"content":{"sectionListRenderer":{"contents":[]}}}}],
          "secondaryContents":{"sectionListRenderer":{"contents":[
            {"musicPlaylistShelfRenderer":{"contents":[
              {"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"vidP1"},"flexColumns":[
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Song One"}]}}},
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Yeule"}]}}},
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"5:25"}]}}}
              ]}},
              {"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"vidP2"},"flexColumns":[
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Song Two"}]}}},
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"daine"}]}}},
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"3:52"}]}}}
              ]}},
              {"continuationItemRenderer":{"continuationEndpoint":{"continuationCommand":{"token":"CTOK123"}}}}
            ]}}
          ]}}}}}
        """
        let data = Data(fixture.utf8)
        let ref = YouTubeMusicProvider.playlistRef(
            from: data,
            browseID: "VLtest",
            fallbackTitle: "Fallback",
            fallbackAuthor: "YouTube Music",
            fallbackArtworkURLString: nil
        )
        XCTAssertEqual(ref.title, "hypernext")
        XCTAssertEqual(ref.author, "YouTube Music")
        XCTAssertEqual(ref.artworkURLString, "https://example.com/p=w544-h544")

        let songs = YouTubeMusicProvider.playlistSongs(from: data)
        XCTAssertEqual(songs.map(\.id), ["vidP1", "vidP2"])
        XCTAssertEqual(songs.first?.duration ?? 0, 325, accuracy: 0.001)
        XCTAssertEqual(songs.last?.duration ?? 0, 232, accuracy: 0.001)
        XCTAssertEqual(YouTubeMusicProvider.continuationToken(from: data), "CTOK123")
    }

    func testArtistPageParsesPlaylistCards() {
        let fixture = """
        {"contents":{"singleColumnBrowseResultsRenderer":{"tabs":[{"tabRenderer":{"content":{"sectionListRenderer":{"contents":[
          {"musicCarouselShelfRenderer":{"header":{"musicCarouselShelfBasicHeaderRenderer":{"title":{"runs":[{"text":"Featured on"}]}}},"contents":[
            {"musicTwoRowItemRenderer":{
              "title":{"runs":[{"text":"hypernext"}]},
              "subtitle":{"runs":[{"text":"Playlist • YouTube Music"}]},
              "thumbnailRenderer":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"https://example.com/f=w226-h226","width":226}]}}},
              "navigationEndpoint":{"browseEndpoint":{"browseId":"VLRDtest","browseEndpointContextSupportedConfigs":{"browseEndpointContextMusicConfig":{"pageType":"MUSIC_PAGE_TYPE_PLAYLIST"}}}}
            }},
            {"musicTwoRowItemRenderer":{
              "title":{"runs":[{"text":"daine - complete discography"}]},
              "subtitle":{"runs":[{"text":"Playlist • daine • 12K views"}]},
              "thumbnailRenderer":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"https://example.com/d=w226-h226","width":226}]}}},
              "navigationEndpoint":{"browseEndpoint":{"browseId":"VLPLtest","browseEndpointContextSupportedConfigs":{"browseEndpointContextMusicConfig":{"pageType":"MUSIC_PAGE_TYPE_PLAYLIST"}}}}
            }}
          ]}}
        ]}}}}]}}}
        """
        let page = YouTubeMusicProvider.artistPage(
            from: Data(fixture.utf8),
            browseID: "UCtest",
            cardName: "daine",
            cardImageURLString: nil,
            cardMonthlyListeners: nil
        )

        XCTAssertEqual(page.playlists.map(\.id), ["VLRDtest", "VLPLtest"])
        XCTAssertEqual(page.playlists.first?.author, "YouTube Music")
        XCTAssertEqual(page.playlists.last?.author, "daine")
        XCTAssertEqual(page.playlists.first?.artworkURLString, "https://example.com/f=w544-h544")
    }

    func testBotGateFailureDetection() {
        XCTAssertTrue(YouTubeMusicProvider.isBotGateFailure("The page needs to be reloaded."))
        XCTAssertTrue(YouTubeMusicProvider.isBotGateFailure("The provider answered with HTTP 403."))
        XCTAssertTrue(YouTubeMusicProvider.isBotGateFailure("Sign in to confirm you're not a bot"))
        XCTAssertFalse(YouTubeMusicProvider.isBotGateFailure("No direct audio formats were returned."))
        XCTAssertFalse(YouTubeMusicProvider.isBotGateFailure("This video is unavailable"))
    }

    func testAlbumPageParsesHeaderAndTracklist() {
        let page = YouTubeMusicProvider.albumPage(
            from: Data(albumBrowseFixture.utf8),
            browseID: "MPREb_test1",
            artistName: "Daft Punk",
            fallbackTitle: "Wrong Title",
            fallbackArtworkURLString: nil
        )

        XCTAssertEqual(page.album.title, "Random Access Memories")
        XCTAssertEqual(page.album.year, "2013")
        XCTAssertEqual(page.album.kindLabel, "Album")
        XCTAssertEqual(page.songs.count, 1)
        XCTAssertEqual(page.songs.first?.title, "Give Life Back to Music")
        XCTAssertEqual(page.songs.first?.album, "Random Access Memories")
        XCTAssertEqual(page.songs.first?.duration ?? 0, 276, accuracy: 0.001)
    }

    func testTimedLyricsParsesCueRanges() throws {
        let fixture = """
        {"contents": {"timedLyricsData": [
          {"lyricLine": "Morning light", "cueRange": {"startTimeMilliseconds": "0", "endTimeMilliseconds": "4000"}},
          {"lyricLine": "Second line", "cueRange": {"startTimeMilliseconds": "4000", "endTimeMilliseconds": "8000"}}
        ]}}
        """
        let lyrics = try XCTUnwrap(YouTubeMusicProvider.timedLyrics(from: Data(fixture.utf8)))
        XCTAssertTrue(lyrics.isSynced)
        XCTAssertEqual(lyrics.lines.count, 2)
        XCTAssertEqual(lyrics.lines.first?.timeSeconds ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(lyrics.lines.last?.timeSeconds ?? -1, 4.0, accuracy: 0.001)
        XCTAssertEqual(lyrics.lines.last?.text, "Second line")
    }

    func testPlainLyricsParsesDescriptionShelf() throws {
        let fixture = """
        {"contents": {"sectionListRenderer": {"contents": [
          {"musicDescriptionShelfRenderer": {"description": {"runs": [{"text": "First line\\nSecond line"}]}}}
        ]}}}
        """
        let lyrics = try XCTUnwrap(YouTubeMusicProvider.plainLyrics(from: Data(fixture.utf8)))
        XCTAssertFalse(lyrics.isSynced)
        XCTAssertEqual(lyrics.lines.map(\.text), ["First line", "Second line"])
    }

    func testAudioURLSelectionHonorsQualityAndSkipsWebM() {
        let response: [String: Any] = [
            "streamingData": [
                "adaptiveFormats": [
                    [
                        "itag": 251,
                        "mimeType": "audio/webm; codecs=\"opus\"",
                        "bitrate": 146_584,
                        "url": "https://example.com/opus.webm"
                    ],
                    [
                        "itag": 139,
                        "mimeType": "audio/mp4; codecs=\"mp4a.40.5\"",
                        "bitrate": 50_560,
                        "url": "https://example.com/low.m4a"
                    ],
                    [
                        "itag": 140,
                        "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                        "bitrate": 131_084,
                        "url": "https://example.com/high.m4a"
                    ]
                ]
            ]
        ]

        XCTAssertEqual(
            YouTubeMusicProvider.audioURL(from: response, quality: .dataSaver)?.lastPathComponent,
            "low.m4a"
        )
        XCTAssertEqual(
            YouTubeMusicProvider.audioURL(from: response, quality: .high)?.lastPathComponent,
            "high.m4a"
        )
        XCTAssertEqual(
            YouTubeMusicProvider.audioURL(from: response, quality: .balanced)?.lastPathComponent,
            "high.m4a"
        )
    }

    func testAudioURLSelectionRejectsCipherOnlyFormats() {
        let response: [String: Any] = [
            "streamingData": [
                "adaptiveFormats": [
                    [
                        "itag": 140,
                        "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                        "bitrate": 131_084,
                        "signatureCipher": "s=abc"
                    ]
                ]
            ]
        ]

        XCTAssertNil(YouTubeMusicProvider.audioURL(from: response, quality: .high))
    }
}
