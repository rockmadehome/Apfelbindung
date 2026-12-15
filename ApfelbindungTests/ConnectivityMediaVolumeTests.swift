import XCTest

final class ConnectivityMediaVolumeTests: XCTestCase {
    // MARK: - Connectivity

    func testConnectivityParserFlatNestedAliasesAndInvalidValues() {
        let flat = ConnectivityReportParser.parse(["networkType": "5G", "signalStrength": 4])
        XCTAssertEqual(flat, ConnectivityReport(networkType: "5G", signalStrength: 4))
        XCTAssertFalse(flat.isEmpty)

        let nested = ConnectivityReportParser.parse([
            "signalStrength": ["networkType": "LTE", "signalStrength": 3]
        ])
        XCTAssertEqual(nested, ConnectivityReport(networkType: "LTE", signalStrength: 3))

        let aliases = ConnectivityReportParser.parse([
            "network_type": "WiFi",
            "signal_strength": "2"
        ])
        XCTAssertEqual(aliases, ConnectivityReport(networkType: "WiFi", signalStrength: 2))

        let stringNumber = ConnectivityReportParser.parse([
            "networkType": " 4G ",
            "signalStrength": " 5 "
        ])
        XCTAssertEqual(stringNumber, ConnectivityReport(networkType: "4G", signalStrength: 5))

        let invalid = ConnectivityReportParser.parse([
            "networkType": 123,
            "signalStrength": true
        ])
        XCTAssertTrue(invalid.isEmpty)
        XCTAssertNil(invalid.networkType)
        XCTAssertNil(invalid.signalStrength)

        let boolNetwork = ConnectivityReportParser.parse(["networkType": true, "signalStrength": 1])
        XCTAssertNil(boolNetwork.networkType)
        XCTAssertEqual(boolNetwork.signalStrength, 1)

        XCTAssertNil(ConnectivityReportParser.parse(["signalStrength": -1]).signalStrength)
        XCTAssertNil(ConnectivityReportParser.parse(["signalStrength": 6]).signalStrength)
        XCTAssertNil(ConnectivityReportParser.parse(["signalStrength": "abc"]).signalStrength)
        XCTAssertNil(ConnectivityReportParser.parse(["signalStrength": 2.5]).signalStrength)
        XCTAssertNil(ConnectivityReportParser.parse(["networkType": "   "]).networkType)
        XCTAssertNil(ConnectivityReportParser.parse(["networkType": String(repeating: "a", count: 65)]).networkType)
        XCTAssertEqual(
            ConnectivityReportParser.parse(["networkType": String(repeating: "a", count: 64)]).networkType?.count,
            64
        )
        XCTAssertTrue(ConnectivityReportParser.parse([:]).isEmpty)
    }

    func testConnectivityDeviceStateUpdatesAndKeepsUnknownValues() {
        var state = ConnectivityDeviceState()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertFalse(state.apply(ConnectivityReport(networkType: nil, signalStrength: nil), at: date))
        XCTAssertNil(state.networkType)
        XCTAssertNil(state.signalStrength)
        XCTAssertNil(state.lastUpdated)

        XCTAssertTrue(state.apply(ConnectivityReport(networkType: "5G", signalStrength: nil), at: date))
        XCTAssertEqual(state.networkType, "5G")
        XCTAssertNil(state.signalStrength)
        XCTAssertEqual(state.lastUpdated, date)

        let later = date.addingTimeInterval(5)
        XCTAssertTrue(state.apply(ConnectivityReport(networkType: nil, signalStrength: 3), at: later))
        XCTAssertEqual(state.networkType, "5G")
        XCTAssertEqual(state.signalStrength, 3)
        XCTAssertEqual(state.lastUpdated, later)

        XCTAssertTrue(state.apply(ConnectivityReport(networkType: "LTE", signalStrength: 1), at: later))
        XCTAssertEqual(state.networkType, "LTE")
        XCTAssertEqual(state.signalStrength, 1)
    }

    // MARK: - MediaRemote and MPRIS

    func testMediaRemoteCommandMappingAndNowPlayingParser() {
        XCTAssertEqual(MediaRemoteCommand(mprisAction: "Play"), .play)
        XCTAssertEqual(MediaRemoteCommand(mprisAction: " pause "), .pause)
        XCTAssertEqual(MediaRemoteCommand(mprisAction: "playpause"), .togglePlayPause)
        XCTAssertEqual(MediaRemoteCommand(mprisAction: "Play/Pause"), .togglePlayPause)
        XCTAssertEqual(MediaRemoteCommand(mprisAction: "toggle"), .togglePlayPause)
        XCTAssertEqual(MediaRemoteCommand(mprisAction: "Stop"), .stop)
        XCTAssertEqual(MediaRemoteCommand(mprisAction: "next_track"), .nextTrack)
        XCTAssertEqual(MediaRemoteCommand(mprisAction: "nexttrack"), .nextTrack)
        XCTAssertEqual(MediaRemoteCommand(mprisAction: "previous"), .previousTrack)
        XCTAssertEqual(MediaRemoteCommand(mprisAction: "prev"), .previousTrack)
        XCTAssertEqual(MediaRemoteCommand(mprisAction: "previous_track"), .previousTrack)
        XCTAssertNil(MediaRemoteCommand(mprisAction: "Frobnicate"))
        XCTAssertNil(MediaRemoteCommand(mprisAction: "   "))
        XCTAssertEqual(Set(MediaRemoteCommand.allCases.map(\.rawValue)), Set(0...5))
        XCTAssertEqual(MediaRemoteCommand.play.mprisAction, "Play")
        XCTAssertEqual(MediaRemoteCommand.togglePlayPause.mprisAction, "PlayPause")

        XCTAssertNil(MediaRemoteNowPlayingParser.parse([:]))
        XCTAssertNil(MediaRemoteNowPlayingParser.parse(["unknown": "value"]))

        let info = MediaRemoteNowPlayingParser.parse([
            "kMRMediaRemoteNowPlayingInfoTitle": " Song ",
            "kMRMediaRemoteNowPlayingInfoArtist": "Artist",
            "kMRMediaRemoteNowPlayingInfoAlbum": "Album",
            "kMRMediaRemoteNowPlayingInfoElapsedTime": 12.5,
            "kMRMediaRemoteNowPlayingInfoDuration": 200,
            "kMRMediaRemoteNowPlayingInfoPlaybackRate": 1
        ])
        XCTAssertEqual(info, MediaNowPlayingInfo(
            title: "Song",
            artist: "Artist",
            album: "Album",
            positionSeconds: 12.5,
            durationSeconds: 200,
            isPlaying: true
        ))
        XCTAssertEqual(info?.hasMetadata, true)
        XCTAssertEqual(info?.isEmpty, false)

        let aliases = MediaRemoteNowPlayingParser.parse([
            "title": "Title",
            "artist": "Artist",
            "album": "Album",
            "duration": "180",
            "position": 0,
            "isPlaying": "yes"
        ])
        XCTAssertEqual(aliases?.title, "Title")
        XCTAssertEqual(aliases?.durationSeconds, 180)
        XCTAssertEqual(aliases?.positionSeconds, 0)
        XCTAssertEqual(aliases?.isPlaying, true)

        let paused = MediaRemoteNowPlayingParser.parse(["playbackRate": 0, "title": "T"])
        XCTAssertEqual(paused?.isPlaying, false)
        let booleanPlaying = MediaRemoteNowPlayingParser.parse(["isPlaying": true])
        XCTAssertEqual(booleanPlaying?.isPlaying, true)
        XCTAssertNil(booleanPlaying?.title)

        let malformed = MediaRemoteNowPlayingParser.parse([
            "title": true,
            "artist": "   ",
            "album": NSNull(),
            "duration": -5,
            "position": "not a number",
            "isPlaying": "maybe"
        ])
        XCTAssertEqual(malformed?.title, nil)
        XCTAssertEqual(malformed?.artist, nil)
        XCTAssertEqual(malformed?.album, nil)
        XCTAssertEqual(malformed?.durationSeconds, nil)
        XCTAssertEqual(malformed?.positionSeconds, nil)
        XCTAssertEqual(malformed?.isPlaying, false)
        XCTAssertEqual(malformed?.isEmpty, true)

        let longTitle = String(repeating: "a", count: 513)
        XCTAssertNil(MediaRemoteNowPlayingParser.parse(["title": longTitle]).flatMap(\.title))
    }

    func testMediaRemoteControllerInjectedAvailability() {
        var sent: [MediaRemoteCommand] = []
        let available = MediaRemoteController(
            availability: .available,
            send: { command in
                sent.append(command)
                return true
            },
            fetch: { completion in
                completion(MediaNowPlayingInfo(
                    title: "Track", artist: "Artist", album: nil,
                    positionSeconds: 1, durationSeconds: 2, isPlaying: true
                ))
            }
        )
        XCTAssertTrue(available.availability.isAvailable)
        XCTAssertTrue(available.send(.play))
        XCTAssertTrue(available.send(.nextTrack))
        XCTAssertEqual(sent, [.play, .nextTrack])

        var fetched: MediaNowPlayingInfo?
        var called = false
        available.fetchNowPlaying { info in
            fetched = info
            called = true
        }
        XCTAssertTrue(called)
        XCTAssertEqual(fetched?.title, "Track")

        let failing = MediaRemoteController(
            availability: .available,
            send: { _ in false },
            fetch: nil
        )
        XCTAssertFalse(failing.send(.pause))
        var nilFetchCalled = false
        failing.fetchNowPlaying { info in
            nilFetchCalled = true
            XCTAssertNil(info)
        }
        XCTAssertTrue(nilFetchCalled)

        let unavailable = MediaRemoteController(availability: .unavailable(reason: "missing"))
        XCTAssertFalse(unavailable.availability.isAvailable)
        XCTAssertEqual(unavailable.availability.reason, "missing")
        XCTAssertFalse(unavailable.send(.play))
        var unavailableFetchCalled = false
        unavailable.fetchNowPlaying { info in
            unavailableFetchCalled = true
            XCTAssertNil(info)
        }
        XCTAssertTrue(unavailableFetchCalled)

        var unavailableRefreshInfo: MediaNowPlayingInfo?
        var refreshCalled = false
        unavailable.startPeriodicRefresh { info in
            refreshCalled = true
            unavailableRefreshInfo = info
        }
        XCTAssertTrue(refreshCalled)
        XCTAssertNil(unavailableRefreshInfo)
        unavailable.stopPeriodicRefresh()
    }

    func testMPRISRequestStateCodecAndRemoteState() {
        let request = MPRISRequestParser.parse([
            "requestNowPlaying": "true",
            "requestPlayerList": 1,
            "player": " spotify ",
            "action": "next_track"
        ])
        XCTAssertTrue(request.requestNowPlaying)
        XCTAssertTrue(request.requestPlayerList)
        XCTAssertEqual(request.player, "spotify")
        XCTAssertEqual(request.action, .nextTrack)
        XCTAssertTrue(request.hasActionField)

        let unknown = MPRISRequestParser.parse(["action": "Frobnicate"])
        XCTAssertEqual(unknown.actionResult, .unknown("Frobnicate"))
        XCTAssertNil(unknown.action)
        XCTAssertTrue(unknown.hasActionField)
        let malformedAction = MPRISRequestParser.parse(["action": 42])
        XCTAssertEqual(malformedAction.actionResult, .malformed)
        XCTAssertTrue(malformedAction.hasActionField)
        let noAction = MPRISRequestParser.parse(["action": NSNull(), "player": "bad\nname"])
        XCTAssertEqual(noAction.actionResult, MPRISActionParseResult.none)
        XCTAssertFalse(noAction.hasActionField)
        XCTAssertNil(noAction.player)
        XCTAssertNil(MPRISRequestParser.parse(["player": 7]).player)

        let encoded = MPRISStateCodec.encodeStateBody(
            info: MediaNowPlayingInfo(
                title: "Title", artist: "Artist", album: "Album",
                positionSeconds: 2.5, durationSeconds: 10, isPlaying: true
            ),
            players: ["apfelbindung"],
            includeNowPlaying: true,
            includePlayerList: true
        )
        XCTAssertEqual(encoded["title"] as? String, "Title")
        XCTAssertEqual(encoded["artist"] as? String, "Artist")
        XCTAssertEqual(encoded["album"] as? String, "Album")
        XCTAssertEqual(encoded["position"] as? Int64, 2500)
        XCTAssertEqual(encoded["length"] as? Int64, 10000)
        XCTAssertEqual(encoded["isPlaying"] as? Bool, true)
        XCTAssertEqual(encoded["canGoNext"] as? Bool, true)
        XCTAssertEqual(encoded["players"] as? [String], ["apfelbindung"])
        XCTAssertEqual(encoded["player"] as? String, "apfelbindung")

        let emptyState = MPRISStateCodec.encodeStateBody(
            info: nil, players: ["other"], includeNowPlaying: true, includePlayerList: true
        )
        XCTAssertEqual(emptyState["title"] as? String, "")
        XCTAssertEqual(emptyState["isPlaying"] as? Bool, false)
        XCTAssertEqual(emptyState["canGoNext"] as? Bool, false)
        XCTAssertEqual(emptyState["position"] as? Int64, 0)
        XCTAssertEqual(emptyState["length"] as? Int64, 0)
        XCTAssertEqual(emptyState["player"] as? String, "", "No active player when info is nil")

        let parsedState = MPRISStateCodec.parsePlayerState([
            "player": "spotify",
            "title": "Song",
            "artist": "Artist",
            "album": "Album",
            "isPlaying": true,
            "position": 1500,
            "duration": 3000
        ])
        XCTAssertEqual(parsedState, MPRISPlayerState(
            player: "spotify", title: "Song", artist: "Artist", album: "Album",
            isPlaying: true, positionMilliseconds: 1500, lengthMilliseconds: 3000
        ))
        XCTAssertNil(MPRISStateCodec.parsePlayerState([:]))
        XCTAssertNil(MPRISStateCodec.parsePlayerState(["players": ["spotify"]]))
        XCTAssertNil(MPRISStateCodec.parsePlayerState(["foo": "bar"]))
        let partialState = MPRISStateCodec.parsePlayerState([
            "player": "bad\nname", "title": "Good", "position": -1, "length": "long"
        ])
        XCTAssertNil(partialState?.player)
        XCTAssertEqual(partialState?.title, "Good")
        XCTAssertNil(partialState?.positionMilliseconds)
        XCTAssertNil(partialState?.lengthMilliseconds)

        XCTAssertEqual(MPRISStateCodec.parsePlayers(["players": ["a", "a", "", 5, "b"]]), ["a", "b"])
        XCTAssertEqual(MPRISStateCodec.parsePlayers(["playerList": ["x"]]), ["x"])
        XCTAssertNil(MPRISStateCodec.parsePlayers([:]))
        XCTAssertNil(MPRISStateCodec.parsePlayers(["players": "spotify"]))

        XCTAssertEqual(MPRISRequestCodec.encodeStateRequestBody()["requestNowPlaying"] as? Bool, true)
        XCTAssertNil(MPRISRequestCodec.encodeStateRequestBody()["player"])
        XCTAssertEqual(MPRISRequestCodec.encodeStateRequestBody(player: "p")["player"] as? String, "p")
        let actionBody = MPRISRequestCodec.encodeActionBody(action: .play, requestState: false)
        XCTAssertEqual(actionBody["action"] as? String, "Play")
        XCTAssertNil(actionBody["requestNowPlaying"])

        var remote = MPRISRemoteState()
        XCTAssertTrue(remote.isEmpty)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertTrue(remote.applyPlayerList([" spotify ", "spotify", ""], at: date))
        XCTAssertEqual(remote.players, ["spotify"])
        XCTAssertFalse(remote.isUnavailable)
        let stateA = MPRISPlayerState(player: "spotify", title: "A", artist: nil, album: nil, isPlaying: true, positionMilliseconds: 0, lengthMilliseconds: 10)
        XCTAssertTrue(remote.applyNowPlaying(stateA, at: date))
        XCTAssertEqual(remote.nowPlaying, stateA)
        XCTAssertEqual(remote.players, ["spotify"])
        XCTAssertTrue(remote.applyPlayerList(["vlc"], at: date))
        XCTAssertNil(remote.nowPlaying, "Removing the active player clears stale now playing")
        XCTAssertTrue(remote.applyPlayerList([], at: date))
        XCTAssertTrue(remote.isEmpty)
        remote.markUnavailable("offline", at: date)
        XCTAssertTrue(remote.isUnavailable)
        XCTAssertEqual(remote.errorDescription, "offline")
        XCTAssertTrue(remote.isEmpty)
        remote.markRequested(at: date)
        XCTAssertFalse(remote.isUnavailable)
        XCTAssertEqual(remote.availability, .unknown)
        remote.applyNowPlaying(stateA, at: date)
        remote.clear()
        XCTAssertTrue(remote.isEmpty)
        XCTAssertEqual(remote.availability, .unknown)
    }

    // MARK: - CoreAudio and system volume

    func testVolumeMathAndSystemVolumePacketCodec() {
        XCTAssertEqual(SystemVolumeMath.clampPercent(-10), 0)
        XCTAssertEqual(SystemVolumeMath.clampPercent(50), 50)
        XCTAssertEqual(SystemVolumeMath.clampPercent(120), 100)
        XCTAssertEqual(SystemVolumeMath.clampedScalar(-0.5), 0)
        XCTAssertEqual(SystemVolumeMath.clampedScalar(0.25), 0.25)
        XCTAssertEqual(SystemVolumeMath.clampedScalar(1.5), 1)
        XCTAssertEqual(SystemVolumeMath.clampedScalar(Float.nan), 0)
        XCTAssertEqual(SystemVolumeMath.scalar(fromPercent: 50), 0.5)
        XCTAssertEqual(SystemVolumeMath.percent(fromScalar: 0.5), 50)
        XCTAssertEqual(SystemVolumeMath.percent(fromScalar: Float.nan), 0)
        XCTAssertEqual(SystemVolumeMath.percent(fromScalar: 2), 100)

        let sinks = [
            SystemVolumeSink(name: "media", description: "Media", volume: 150, muted: false),
            SystemVolumeSink(name: "game", description: nil, volume: -5, muted: true)
        ]
        let encoded = SystemVolumePacketCodec.encodeStateBody(sinks)
        let encodedSinks = encoded["sinks"] as? [[String: Any]]
        XCTAssertEqual(encodedSinks?.count, 2)
        XCTAssertEqual(encodedSinks?[0]["volume"] as? Int, 100)
        XCTAssertEqual(encodedSinks?[0]["description"] as? String, "Media")
        XCTAssertEqual(encodedSinks?[1]["volume"] as? Int, 0)
        XCTAssertNil(encodedSinks?[1]["description"])

        let parsed = SystemVolumePacketCodec.parseSinksBody(encoded)
        XCTAssertEqual(parsed, [
            SystemVolumeSink(name: "media", description: "Media", volume: 100, muted: false),
            SystemVolumeSink(name: "game", description: nil, volume: 0, muted: true)
        ])

        let streams = SystemVolumePacketCodec.parseSinksBody([
            "streams": [
                ["id": "music", "volume": "42.6", "muted": "yes", "title": "Music"],
                ["name": "music", "volume": 10],
                ["name": "valid", "volume": 30],
                "not a dict",
                ["name": "bad", "volume": "loud"],
                ["name": "badvolume", "volume": true],
                ["name": "", "volume": 10]
            ]
        ])
        XCTAssertEqual(streams, [
            SystemVolumeSink(name: "music", description: "Music", volume: 43, muted: true),
            SystemVolumeSink(name: "valid", description: nil, volume: 30, muted: false)
        ])
        XCTAssertEqual(SystemVolumePacketCodec.parseSinksBody(["sinks": []]), [])
        XCTAssertNil(SystemVolumePacketCodec.parseSinksBody([:]))
        XCTAssertNil(SystemVolumePacketCodec.parseSinksBody(["sinks": "nope"]))
        XCTAssertNil(SystemVolumePacketCodec.parseSinksBody(["sinks": NSNull()]))

        let request = SystemVolumePacketCodec.parseRequest(["request": true])
        XCTAssertEqual(request, SystemVolumeRequest(isRequest: true, name: nil, volume: nil, muted: nil))
        let change = SystemVolumePacketCodec.parseRequest([
            "name": "media", "volume": 180, "muted": "true"
        ])
        XCTAssertEqual(change, SystemVolumeRequest(isRequest: false, name: "media", volume: 100, muted: true))
        XCTAssertNil(SystemVolumePacketCodec.parseRequest([:]))
        XCTAssertNil(SystemVolumePacketCodec.parseRequest(["request": false]))
        XCTAssertNil(SystemVolumePacketCodec.parseRequest(["volume": "loud"]))
        XCTAssertNil(SystemVolumePacketCodec.parseRequest(["muted": "maybe"]))
        XCTAssertNil(SystemVolumePacketCodec.parseRequest(["name": 5, "volume": 10]))
        XCTAssertNil(SystemVolumePacketCodec.parseRequest(["name": "", "volume": 10]))
        XCTAssertNil(SystemVolumePacketCodec.parseRequest(["name": "a\nb", "volume": 10]))

        XCTAssertEqual(SystemVolumePacketCodec.encodeRequestStateBody()["request"] as? Bool, true)
        let set = SystemVolumePacketCodec.encodeSetBody(name: "media", volume: 180, muted: false)
        XCTAssertEqual(set?["name"] as? String, "media")
        XCTAssertEqual(set?["volume"] as? Int, 100)
        XCTAssertEqual(set?["muted"] as? Bool, false)
        let muteOnly = SystemVolumePacketCodec.encodeSetBody(name: "media", muted: true)
        XCTAssertNil(muteOnly?["volume"])
        XCTAssertEqual(muteOnly?["muted"] as? Bool, true)
        XCTAssertNil(SystemVolumePacketCodec.encodeSetBody(name: "media"))
        XCTAssertNil(SystemVolumePacketCodec.encodeSetBody(name: "", volume: 20))
        XCTAssertNil(SystemVolumePacketCodec.encodeSetBody(name: "a\nb", volume: 20))
    }

    func testRemoteSystemVolumeState() {
        var state = RemoteSystemVolumeState()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertTrue(state.isEmpty)
        XCTAssertEqual(state.availability, .unknown)
        XCTAssertFalse(state.isUnavailable)
        XCTAssertFalse(state.applyLocalChange(name: "media", volume: 10, muted: nil))

        XCTAssertTrue(state.apply(streams: [
            SystemVolumeSink(name: "media", description: "Media", volume: 150, muted: false),
            SystemVolumeSink(name: "voice", description: nil, volume: -5, muted: true)
        ], at: date))
        XCTAssertEqual(state.streams.count, 2)
        XCTAssertEqual(state.streams[0].volume, 100)
        XCTAssertEqual(state.streams[1].volume, 0)
        XCTAssertEqual(state.availability, .available)
        XCTAssertTrue(state.availability.isAvailable)
        XCTAssertEqual(state.lastUpdated, date)
        XCTAssertFalse(state.isEmpty)

        XCTAssertTrue(state.applyLocalChange(name: "media", volume: 180, muted: true))
        XCTAssertEqual(state.streams[0].volume, 100)
        XCTAssertEqual(state.streams[0].muted, true)
        XCTAssertFalse(state.applyLocalChange(name: "media", volume: 100, muted: true), "Unchanged state reports false")
        XCTAssertFalse(state.applyLocalChange(name: "missing", volume: 10, muted: nil))

        state.markUnavailable("device disconnected", at: date)
        XCTAssertTrue(state.streams.isEmpty)
        XCTAssertTrue(state.isUnavailable)
        XCTAssertEqual(state.errorDescription, "device disconnected")
        XCTAssertEqual(state.availability.errorDescription, "device disconnected")
        state.clear()
        XCTAssertTrue(state.isEmpty)
        XCTAssertEqual(state.availability, .unknown)
        XCTAssertNil(state.lastUpdated)
    }

    func testTelephonyMediaPolicy() {
        let playing = MediaNowPlayingInfo(title: "T", artist: nil, album: nil, positionSeconds: 1, durationSeconds: 2, isPlaying: true)
        let paused = MediaNowPlayingInfo(title: "T", artist: nil, album: nil, positionSeconds: 1, durationSeconds: 2, isPlaying: false)
        XCTAssertEqual(
            TelephonyMediaPolicy.pausePlan(mediaRemoteAvailable: true, nowPlayingInfo: playing, audioOutputActive: false),
            .pausePlayback
        )
        XCTAssertEqual(
            TelephonyMediaPolicy.pausePlan(mediaRemoteAvailable: true, nowPlayingInfo: paused, audioOutputActive: true),
            .ignore
        )
        XCTAssertEqual(
            TelephonyMediaPolicy.pausePlan(mediaRemoteAvailable: true, nowPlayingInfo: nil, audioOutputActive: true),
            .pausePlayback
        )
        XCTAssertEqual(
            TelephonyMediaPolicy.pausePlan(mediaRemoteAvailable: false, nowPlayingInfo: playing, audioOutputActive: true),
            .mediaRemoteUnavailable(audioActive: true)
        )
        XCTAssertEqual(
            TelephonyMediaPolicy.resumePlan(mediaPausedByUs: true, wasPlayingMedia: true, mediaRemoteAvailable: true, audioOutputActive: false),
            .resumePlayback
        )
        XCTAssertEqual(
            TelephonyMediaPolicy.resumePlan(mediaPausedByUs: true, wasPlayingMedia: true, mediaRemoteAvailable: true, audioOutputActive: true),
            .ignore
        )
        XCTAssertEqual(
            TelephonyMediaPolicy.resumePlan(mediaPausedByUs: false, wasPlayingMedia: true, mediaRemoteAvailable: true, audioOutputActive: false),
            .ignore
        )
    }
}
