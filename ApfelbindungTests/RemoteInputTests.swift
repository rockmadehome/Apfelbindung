import XCTest

final class RemoteInputTests: XCTestCase {
    // MARK: - Permission and math

    func testAccessibilityAndRemoteInputPolicy() {
        XCTAssertEqual(AccessibilityPermissionPolicy.status(isTrusted: true, hasRequested: false), .granted)
        XCTAssertEqual(AccessibilityPermissionPolicy.status(isTrusted: false, hasRequested: false), .notDetermined)
        XCTAssertEqual(AccessibilityPermissionPolicy.status(isTrusted: false, hasRequested: true), .denied)
        XCTAssertTrue(AccessibilityPermissionPolicy.canPostEvents(status: .granted))
        XCTAssertFalse(AccessibilityPermissionPolicy.canPostEvents(status: .denied))
        XCTAssertTrue(AccessibilityPermissionStatus.granted.actionMessage.isEmpty)
        XCTAssertTrue(AccessibilityPermissionStatus.notDetermined.actionMessage.contains("Accessibility"))
        XCTAssertTrue(AccessibilityPermissionStatus.denied.requiresAction)

        XCTAssertEqual(RemoteInputPolicy.decision(isPaired: false, isEnabled: true, status: .granted), .ignoreUnpaired)
        XCTAssertEqual(RemoteInputPolicy.decision(isPaired: true, isEnabled: false, status: .granted), .ignoreDisabled)
        XCTAssertEqual(
            RemoteInputPolicy.decision(isPaired: true, isEnabled: true, status: .denied),
            .permissionRequired(.denied)
        )
        XCTAssertEqual(RemoteInputPolicy.decision(isPaired: true, isEnabled: true, status: .granted), .allow)

        XCTAssertEqual(
            PermissionRequestPolicy.accessibilitySettingsURLString,
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        )
        XCTAssertEqual(
            PermissionRequestPolicy.inputMonitoringSettingsURLString,
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        )
        XCTAssertGreaterThan(PermissionRequestPolicy.settingsOpenDelay, 0)
        XCTAssertLessThanOrEqual(PermissionRequestPolicy.settingsOpenDelay, 1)
        XCTAssertTrue(PermissionRequestPolicy.shouldOpenSettings(afterGranted: false))
        XCTAssertFalse(PermissionRequestPolicy.shouldOpenSettings(afterGranted: true))
    }

    func testRemoteInputMathAndParsingHelpers() {
        XCTAssertEqual(RemoteInputMath.clamp(5, min: 0, max: 10), 5)
        XCTAssertEqual(RemoteInputMath.clamp(-5, min: 0, max: 10), 0)
        XCTAssertEqual(RemoteInputMath.clamp(15, min: 0, max: 10), 10)

        XCTAssertEqual(RemoteInputMath.normalizePointerDelta(dx: 10, dy: -5), PointerDelta(dx: 10, dy: -5))
        XCTAssertEqual(
            RemoteInputMath.normalizePointerDelta(dx: 99_999, dy: -99_999),
            PointerDelta(dx: RemoteInputMath.maxPointerDelta, dy: -RemoteInputMath.maxPointerDelta)
        )
        XCTAssertNil(RemoteInputMath.normalizePointerDelta(dx: 0, dy: 0))
        XCTAssertNil(RemoteInputMath.normalizePointerDelta(dx: 0.001, dy: -0.001))
        XCTAssertNil(RemoteInputMath.normalizePointerDelta(dx: .nan, dy: 1))
        XCTAssertNil(RemoteInputMath.normalizePointerDelta(dx: 1, dy: .infinity))

        let bounds = RemotePointerBounds(x: 100, y: 50, width: 1000, height: 500)
        XCTAssertEqual(
            RemoteInputMath.clampedPointer(RemotePointerPoint(x: 50, y: 900), to: bounds),
            RemotePointerPoint(x: 100, y: 550)
        )
        XCTAssertEqual(
            RemoteInputMath.movedPointer(
                from: RemotePointerPoint(x: 500, y: 300),
                by: PointerDelta(dx: 10, dy: -20),
                in: bounds
            ),
            RemotePointerPoint(x: 510, y: 280)
        )
        XCTAssertEqual(
            RemoteInputMath.movedPointer(
                from: RemotePointerPoint(x: 1090, y: 50),
                by: PointerDelta(dx: 100, dy: -100),
                in: bounds
            ),
            RemotePointerPoint(x: 1100, y: 50)
        )
        XCTAssertEqual(
            RemoteInputMath.integerWheelDelta(0.1),
            1,
            "Tiny positive scroll rounds to one line"
        )
        XCTAssertEqual(RemoteInputMath.integerWheelDelta(-0.1), -1)
        XCTAssertEqual(RemoteInputMath.integerWheelDelta(100), 32)
        XCTAssertEqual(RemoteInputMath.integerWheelDelta(-100), -32)
        XCTAssertEqual(RemoteInputMath.integerWheelDelta(.nan), 0)
        XCTAssertEqual(RemoteInputMath.scrollDelta(horizontal: 2.4, vertical: -3.6), RemoteScrollDelta(horizontal: 2, vertical: -4))
        XCTAssertEqual(RemoteInputMath.scrollDelta(horizontal: 0.1, vertical: -0.1), RemoteScrollDelta(horizontal: 1, vertical: -1))
        XCTAssertNil(RemoteInputMath.scrollDelta(horizontal: 0, vertical: 0))
        XCTAssertNil(RemoteInputMath.scrollDelta(horizontal: .nan, vertical: 1))

        XCTAssertEqual(RemoteInputMath.parseNumber(5), 5)
        XCTAssertEqual(RemoteInputMath.parseNumber(Int64(6)), 6)
        XCTAssertEqual(RemoteInputMath.parseNumber(1.5), 1.5)
        XCTAssertEqual(RemoteInputMath.parseNumber(" 2.5 "), 2.5)
        XCTAssertNil(RemoteInputMath.parseNumber(true))
        XCTAssertNil(RemoteInputMath.parseNumber(NSNumber(value: true)))
        XCTAssertNil(RemoteInputMath.parseNumber("abc"))
        XCTAssertNil(RemoteInputMath.parseNumber(nil))
        XCTAssertNil(RemoteInputMath.parseNumber(NSNull()))

        XCTAssertEqual(RemoteInputMath.parseBool(true), true)
        XCTAssertEqual(RemoteInputMath.parseBool(" YES "), true)
        XCTAssertEqual(RemoteInputMath.parseBool("0"), false)
        XCTAssertEqual(RemoteInputMath.parseBool(1), true)
        XCTAssertEqual(RemoteInputMath.parseBool(2), nil)
        XCTAssertEqual(RemoteInputMath.parseBool("maybe"), nil)
        XCTAssertNil(RemoteInputMath.parseBool(nil))
    }

    func testSpecialKeyCodecsAndModifierFlags() {
        XCTAssertEqual(RemoteSpecialKeyCodec.specialKey(forKDEKeyCode: 0), nil)
        XCTAssertEqual(RemoteSpecialKeyCodec.specialKey(forKDEKeyCode: 1), .backspace)
        XCTAssertEqual(RemoteSpecialKeyCodec.specialKey(forKDEKeyCode: 12), .returnKey)
        XCTAssertEqual(RemoteSpecialKeyCodec.specialKey(forKDEKeyCode: 25), .f5)
        XCTAssertEqual(RemoteSpecialKeyCodec.specialKey(forKDEKeyCode: 32), .f12)
        XCTAssertNil(RemoteSpecialKeyCodec.specialKey(forKDEKeyCode: 3))
        XCTAssertNil(RemoteSpecialKeyCodec.specialKey(forKDEKeyCode: 33))

        XCTAssertEqual(RemoteSpecialKeyCodec.specialKey(forAndroidKeyCode: 19), .up)
        XCTAssertEqual(RemoteSpecialKeyCodec.specialKey(forAndroidKeyCode: 66), .returnKey)
        XCTAssertEqual(RemoteSpecialKeyCodec.specialKey(forAndroidKeyCode: 131), .f1)
        XCTAssertEqual(RemoteSpecialKeyCodec.specialKey(forAndroidKeyCode: 142), .f12)
        XCTAssertNil(RemoteSpecialKeyCodec.specialKey(forAndroidKeyCode: 999))

        XCTAssertEqual(RemoteSpecialKeyCodec.specialKey(forName: "Key_Enter"), .returnKey)
        XCTAssertEqual(RemoteSpecialKeyCodec.specialKey(forName: "arrow-left"), .left)
        XCTAssertEqual(RemoteSpecialKeyCodec.specialKey(forName: "F5"), .f5)
        XCTAssertNil(RemoteSpecialKeyCodec.specialKey(forName: "F13"))
        XCTAssertNil(RemoteSpecialKeyCodec.specialKey(forName: "unknown"))

        for index in 1...12 {
            XCTAssertEqual(RemoteSpecialKeyCodec.functionKey(for: index), RemoteSpecialKeyCodec.specialKey(forKDEKeyCode: 20 + index))
        }
        XCTAssertNil(RemoteSpecialKeyCodec.functionKey(for: 0))
        XCTAssertNil(RemoteSpecialKeyCodec.functionKey(for: 13))
        XCTAssertTrue(RemoteSpecialKeyCodec.isModifierName("Shift"))
        XCTAssertTrue(RemoteSpecialKeyCodec.isModifierName("Key_Command"))
        XCTAssertFalse(RemoteSpecialKeyCodec.isModifierName("a"))

        var flags = InputCaptureModifierFlags()
        XCTAssertEqual(flags.remoteModifiers, [])
        flags.shift = true
        flags.option = true
        XCTAssertEqual(flags.remoteModifiers, [.shift, .option])
        XCTAssertTrue(RemoteKeyModifiers.all.contains(.command))
        XCTAssertEqual(RemoteKeyModifiers.all, [.shift, .control, .option, .command])
    }

    // MARK: - Mousepad, keyboard, presenter

    func testMousepadRequestParsing() {
        let movement = MousepadRequestParser.parse(["dx": 12.5, "dy": -4.25])
        XCTAssertEqual(movement.movement, PointerDelta(dx: 12.5, dy: -4.25))
        XCTAssertNil(movement.scroll)
        XCTAssertFalse(movement.wasClamped)
        XCTAssertFalse(movement.isEmpty)

        let clamped = MousepadRequestParser.parse(["dx": 99_999, "dy": -99_999])
        XCTAssertEqual(clamped.movement, PointerDelta(dx: 4096, dy: -4096))
        XCTAssertTrue(clamped.wasClamped)

        let scroll = MousepadRequestParser.parse(["scroll": true, "dx": 3.2, "dy": -2.6])
        XCTAssertEqual(scroll.scroll, RemoteScrollDelta(horizontal: 3, vertical: -3))
        XCTAssertNil(scroll.movement)
        let numericScroll = MousepadRequestParser.parse(["scroll": 40])
        XCTAssertEqual(numericScroll.scroll, RemoteScrollDelta(horizontal: 0, vertical: 32))
        XCTAssertTrue(numericScroll.wasClamped)

        let clicks = MousepadRequestParser.parse([
            "singleclick": true,
            "rightclick": true,
            "middleclick": true
        ])
        XCTAssertEqual(clicks.buttonEvents, [
            .click(.left, count: 1),
            .click(.right, count: 1),
            .click(.middle, count: 1)
        ])
        let doubleClick = MousepadRequestParser.parse(["doubleclick": true, "singleclick": true])
        XCTAssertEqual(doubleClick.buttonEvents, [.click(.left, count: 2)])
        let taps = MousepadRequestParser.parse(["taps": 99])
        XCTAssertEqual(taps.buttonEvents, [.click(.left, count: MousepadRequestParser.maxTapsPerPacket)])
        XCTAssertTrue(taps.wasClamped)
        let stringClick = MousepadRequestParser.parse(["click": "right"])
        XCTAssertEqual(stringClick.buttonEvents, [.click(.right, count: 1)])

        let holdRelease = MousepadRequestParser.parse([
            "singlehold": true,
            "singlerelease": true,
            "releaseall": true
        ])
        XCTAssertEqual(holdRelease.buttonEvents, [
            .down(.left),
            .up(.left),
            .up(.left),
            .up(.right),
            .up(.middle)
        ])
        let namedHold = MousepadRequestParser.parse(["hold": "middle", "release": "left"])
        XCTAssertEqual(namedHold.buttonEvents, [.down(.middle), .up(.left)])
        let tap = MousepadRequestParser.parse(["tap": true])
        XCTAssertEqual(tap.buttonEvents, [.click(.left, count: 1)])
        let named = MousepadRequestParser.parse(["holdLeft": false, "holdRight": true])
        XCTAssertEqual(named.buttonEvents, [.up(.left), .down(.right)])

        let empty = MousepadRequestParser.parse([:])
        XCTAssertTrue(empty.isEmpty)
        XCTAssertTrue(MousepadRequest.empty.isEmpty)
        XCTAssertTrue(MousepadRequestParser.hasKeyboardFields(["key": "a"]))
        XCTAssertTrue(MousepadRequestParser.hasKeyboardFields(["specialKey": 12]))
        XCTAssertFalse(MousepadRequestParser.hasKeyboardFields(["key": NSNull()]))
        XCTAssertEqual(
            MousepadRequestParser.keyboardOutcome(["key": "a"]),
            .key(RemoteKeyboardKeyEvent(key: .text("a"), modifiers: []))
        )
        XCTAssertNil(MousepadRequestParser.keyboardOutcome(["dx": 1]))
    }

    func testRemoteKeyboardProtocolParsing() {
        XCTAssertEqual(RemoteKeyboardProtocol.handledTypes, [
            RemoteKeyboardProtocol.remoteKeyboardType,
            RemoteKeyboardProtocol.keyboardStateType,
            RemoteKeyboardProtocol.mousepadKeyboardStateType
        ])
        XCTAssertEqual(RemoteKeyboardProtocol.parse(type: "kdeconnect.keyboardstate", body: ["state": true]), .keyboardState(true))
        XCTAssertEqual(RemoteKeyboardProtocol.parse(type: "kdeconnect.mousepad.keyboardstate", body: ["state": "false"]), .keyboardState(false))
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.keyboardstate", body: [:]),
            .ignored(.invalidKeyState)
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.unknown", body: [:]),
            .ignored(.malformed)
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["keyState": "release", "key": "a"]),
            .ignored(.keyRelease)
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["keyState": true, "key": "hello", "shift": true, "ctrl": true, "alt": true, "super": true]),
            .key(RemoteKeyboardKeyEvent(key: .text("hello"), modifiers: [.shift, .control, .option, .command]))
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["specialKey": 12]),
            .key(RemoteKeyboardKeyEvent(key: .special(.returnKey), modifiers: []))
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["specialKey": 0, "key": "x"]),
            .key(RemoteKeyboardKeyEvent(key: .text("x"), modifiers: []))
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": 66]),
            .key(RemoteKeyboardKeyEvent(key: .special(.returnKey), modifiers: []))
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "Enter"]),
            .key(RemoteKeyboardKeyEvent(key: .special(.returnKey), modifiers: []))
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "shift"]),
            .ignored(.modifierOnly)
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "keycode_unknown"]),
            .ignored(.unknownKey)
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "F13"]),
            .ignored(.unknownKey)
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: [:]),
            .ignored(.emptyPayload)
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "   "]),
            .ignored(.emptyPayload)
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "a\nb"]),
            .key(RemoteKeyboardKeyEvent(key: .text("a\nb"), modifiers: []))
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "a\u{0}b"]),
            .ignored(.malformed)
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": String(repeating: "a", count: 257)]),
            .ignored(.oversized)
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": true]),
            .ignored(.unknownKey)
        )
        XCTAssertEqual(
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "a", "super": "meta", "alt": "yes", "command": true, "control": 1]),
            .key(RemoteKeyboardKeyEvent(key: .text("a"), modifiers: [.control, .option, .command]))
        )
    }

    func testPresenterProtocolParsing() {
        XCTAssertEqual(PresenterProtocol.handledTypes, [PresenterProtocol.type])
        XCTAssertEqual(PresenterProtocol.parse(["action": "next"]), PresenterRequest(action: .goNext, pointerDelta: nil, stop: false, wasClamped: false))
        XCTAssertEqual(PresenterProtocol.parse(["command": "previous slide"]).action, .goPrevious)
        XCTAssertEqual(PresenterProtocol.parse(["event": "F5"]).action, .goFullscreen)
        XCTAssertEqual(PresenterProtocol.parse(["action": "b"]).action, .goBlackScreen)
        XCTAssertEqual(PresenterProtocol.parse(["go_end": true]).action, .goEnd)
        XCTAssertEqual(PresenterProtocol.parse(["action": ["goBegin": true]]).action, .goBegin)
        XCTAssertTrue(PresenterProtocol.parse(["stop": true]).stop)
        XCTAssertNil(PresenterProtocol.parse(["action": "left", "endSession": true]).action)
        XCTAssertTrue(PresenterProtocol.parse(["action": "stop"]).stop)
        XCTAssertTrue(PresenterProtocol.parse(["action": "unknown"]).isEmpty)

        let pointer = PresenterProtocol.parse(["dx": 10, "dy": -20])
        XCTAssertEqual(pointer.pointerDelta, PointerDelta(dx: 10, dy: -20))
        XCTAssertFalse(pointer.wasClamped)
        let tinyGyro = PresenterProtocol.parse(["dx": 0.0005, "dy": -0.0002])
        XCTAssertEqual(tinyGyro.pointerDelta, PointerDelta(dx: 0.0005, dy: -0.0002))
        XCTAssertFalse(tinyGyro.isEmpty)
        let clamped = PresenterProtocol.parse(["dx": 99_999, "dy": 0.0001])
        XCTAssertEqual(clamped.pointerDelta, PointerDelta(dx: 4096, dy: 0.0001))
        XCTAssertTrue(clamped.wasClamped)
        XCTAssertTrue(PresenterRequest.empty.isEmpty)

        XCTAssertEqual(PresenterActionParser.action(from: "left"), .goLeft)
        XCTAssertEqual(PresenterActionParser.action(from: "Key_Right"), .goRight)
        XCTAssertEqual(PresenterActionParser.action(from: "UP"), .goUp)
        XCTAssertEqual(PresenterActionParser.action(from: "cursorDown"), .goDown)
        XCTAssertEqual(PresenterActionParser.action(from: "nextSlide"), .goNext)
        XCTAssertEqual(PresenterActionParser.action(from: "Page_Up"), .goPrevious)
        XCTAssertEqual(PresenterActionParser.action(from: "first"), .goBegin)
        XCTAssertEqual(PresenterActionParser.action(from: "lastSlide"), .goEnd)
        XCTAssertEqual(PresenterActionParser.action(from: "toggle_fullscreen"), .goFullscreen)
        XCTAssertEqual(PresenterActionParser.action(from: "black"), .goBlackScreen)
        XCTAssertEqual(PresenterActionParser.action(from: "escape"), .escape)
        XCTAssertEqual(PresenterActionParser.action(from: "esc"), .escape)
        XCTAssertEqual(PresenterActionParser.action(from: "zoom+"), .zoomIn)
        XCTAssertEqual(PresenterActionParser.action(from: "zoom-"), .zoomOut)
        XCTAssertEqual(PresenterActionParser.action(from: "Key_Code_Unknown"), nil)
        XCTAssertEqual(PresenterActionParser.action(from: "frobnicate"), nil)
        XCTAssertTrue(PresenterActionParser.isStopAlias("endSession"))
        XCTAssertTrue(PresenterActionParser.isStopAlias("QUIT"))
        XCTAssertFalse(PresenterActionParser.isStopAlias("next"))
        let targets: [(PresenterAction, RemoteSpecialKey)] = [
            (.goLeft, .left), (.goRight, .right), (.goUp, .up), (.goDown, .down),
            (.goNext, .pageDown), (.goPrevious, .pageUp), (.goBegin, .home),
            (.goEnd, .end), (.goFullscreen, .f5), (.goBlackScreen, .keyB),
            (.escape, .escape)
        ]
        for (action, key) in targets {
            XCTAssertEqual(PresenterActionParser.targetKey(for: action), key)
        }
        XCTAssertNil(PresenterActionParser.targetKey(for: .zoomIn))
        XCTAssertNil(PresenterActionParser.targetKey(for: .zoomOut))
        XCTAssertEqual(PresenterAction.allCases.count, 13)

        // Android PresenterPlugin sends slide/fullscreen/escape/zoom via
        // kdeconnect.mousepad.request.
        XCTAssertEqual(PresenterActionParser.action(fromMousepadBody: ["specialKey": 8]), .goPrevious)
        XCTAssertEqual(PresenterActionParser.action(fromMousepadBody: ["specialKey": 9]), .goNext)
        XCTAssertEqual(PresenterActionParser.action(fromMousepadBody: ["specialKey": 25]), .goFullscreen)
        XCTAssertEqual(PresenterActionParser.action(fromMousepadBody: ["specialKey": 14]), .escape)
        XCTAssertEqual(PresenterActionParser.action(fromMousepadBody: ["key": "+", "ctrl": true]), .zoomIn)
        XCTAssertEqual(PresenterActionParser.action(fromMousepadBody: ["key": "-", "ctrl": true]), .zoomOut)
        XCTAssertNil(PresenterActionParser.action(fromMousepadBody: ["key": "+", "ctrl": false]))
        XCTAssertNil(PresenterActionParser.action(fromMousepadBody: ["key": "a"]))
        XCTAssertNil(PresenterActionParser.action(fromMousepadBody: ["specialKey": 12]))
        XCTAssertNil(PresenterActionParser.action(fromMousepadBody: ["dx": 1, "dy": 2]))
    }

    func testPresenterPointerStateAndOverlayTiming() {
        var pointer = PresenterPointerState()
        XCTAssertEqual(pointer.x, 0.5)
        XCTAssertEqual(pointer.y, 0.5)
        XCTAssertFalse(pointer.isVisible)
        XCTAssertTrue(pointer.applyDelta(dx: 0.1, dy: 0.05, aspectRatio: 2.0))
        XCTAssertTrue(pointer.isVisible)
        XCTAssertEqual(pointer.x, 0.6, accuracy: 1e-9)
        XCTAssertEqual(pointer.y, 0.6, accuracy: 1e-9)
        XCTAssertTrue(pointer.applyDelta(dx: 0.1, dy: 0.1, screenWidth: 1920, screenHeight: 1080))
        XCTAssertEqual(pointer.x, 0.7, accuracy: 1e-9)
        XCTAssertEqual(pointer.y, 0.6 + 0.1 * (1920.0 / 1080.0), accuracy: 1e-9)

        var clampedTopLeft = PresenterPointerState()
        XCTAssertTrue(clampedTopLeft.applyDelta(dx: -10, dy: -10, aspectRatio: 1))
        XCTAssertEqual(clampedTopLeft.x, 0)
        XCTAssertEqual(clampedTopLeft.y, 0)
        var clampedBottomRight = PresenterPointerState()
        XCTAssertTrue(clampedBottomRight.applyDelta(dx: 10, dy: 10, aspectRatio: 1))
        XCTAssertEqual(clampedBottomRight.x, 1)
        XCTAssertEqual(clampedBottomRight.y, 1)

        var invalid = PresenterPointerState()
        XCTAssertFalse(invalid.applyDelta(dx: .nan, dy: 1, aspectRatio: 1))
        XCTAssertFalse(invalid.applyDelta(dx: 1, dy: 1, aspectRatio: 0))
        XCTAssertFalse(invalid.applyDelta(dx: 1, dy: 1, screenWidth: 0, screenHeight: 100))
        XCTAssertFalse(invalid.isVisible)

        pointer.stop()
        XCTAssertFalse(pointer.isVisible)
        XCTAssertEqual(pointer.x, 0.5)
        XCTAssertEqual(pointer.y, 0.5)
        XCTAssertEqual(PresenterProtocol.pointerHideDelay, 0.5)
    }

    func testRemoteInputActivityState() {
        XCTAssertEqual(RemoteInputActivityState(inactivityTimeout: 0).inactivityTimeout, 5.0)
        XCTAssertEqual(RemoteInputActivityState(inactivityTimeout: -1).inactivityTimeout, 5.0)
        XCTAssertEqual(RemoteInputActivityState(inactivityTimeout: .infinity).inactivityTimeout, 5.0)
        XCTAssertEqual(RemoteInputActivityState(inactivityTimeout: .nan).inactivityTimeout, 5.0)
        XCTAssertEqual(RemoteInputActivityState(inactivityTimeout: 2.5).inactivityTimeout, 2.5)

        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var state = RemoteInputActivityState(inactivityTimeout: 5)
        XCTAssertFalse(state.isActive)
        XCTAssertEqual(state.remainingTime(at: start), 0)
        XCTAssertFalse(state.expireIfNeeded(at: start))
        XCTAssertFalse(state.stop())
        XCTAssertTrue(state.recordActivity(at: start))
        XCTAssertTrue(state.isActive)
        XCTAssertEqual(state.lastActivityAt, start)
        XCTAssertEqual(state.expiresAt, start.addingTimeInterval(5))
        XCTAssertEqual(state.remainingTime(at: start.addingTimeInterval(2)), 3)
        XCTAssertFalse(state.recordActivity(at: start.addingTimeInterval(2)), "Repeated activity is not a transition")
        XCTAssertEqual(state.expiresAt, start.addingTimeInterval(7))
        XCTAssertFalse(state.expireIfNeeded(at: start.addingTimeInterval(6.9)))
        XCTAssertTrue(state.expireIfNeeded(at: start.addingTimeInterval(7)))
        XCTAssertFalse(state.isActive)
        XCTAssertNil(state.expiresAt)
        XCTAssertTrue(state.recordActivity(at: start))
        XCTAssertTrue(state.stop())
        XCTAssertFalse(state.isActive)
        XCTAssertFalse(state.expireIfNeeded(at: start))
    }

    // MARK: - Digitizer

    func testDigitizerProtocolMathAndStateMachine() {
        let session = DigitizerSession(width: 1000, height: 500, resolutionX: 2, resolutionY: 2, isNormalized: false)
        XCTAssertEqual(
            DigitizerProtocol.parseSession([
                "action": "start", "width": 1000, "height": 500,
                "resolutionX": 2, "resolutionY": 2
            ]),
            .start(session)
        )
        let normalizedDefault = DigitizerSession(width: 1, height: 1, resolutionX: 1, resolutionY: 1, isNormalized: true)
        XCTAssertEqual(DigitizerProtocol.parseSession(["action": "start"]), .start(normalizedDefault))
        XCTAssertEqual(
            DigitizerProtocol.parseSession(["action": "start", "width": 100, "height": 200, "normalized": true]),
            .start(DigitizerSession(width: 100, height: 200, resolutionX: 1, resolutionY: 1, isNormalized: true))
        )
        XCTAssertEqual(DigitizerProtocol.parseSession(["start": true, "width": 10, "height": 20, "mode": "normalized"]).isStartNormalized, true)
        XCTAssertEqual(DigitizerProtocol.parseSession(["action": "end"]), .end)
        XCTAssertEqual(DigitizerProtocol.parseSession(["stop": true]), .end)
        XCTAssertEqual(DigitizerProtocol.parseSession(["active": false]), .end)
        XCTAssertEqual(DigitizerProtocol.parseSession(["action": "bogus"]), .invalid(.unknownAction))
        XCTAssertEqual(DigitizerProtocol.parseSession([:]), .invalid(.missingAction))
        XCTAssertEqual(DigitizerProtocol.parseSession(["action": "start", "width": 10]), .invalid(.invalidDimensions))
        XCTAssertEqual(DigitizerProtocol.parseSession(["action": "start", "width": 0, "height": 10]), .invalid(.invalidDimensions))
        XCTAssertEqual(DigitizerProtocol.parseSession(["action": "start", "width": 10, "height": 10, "resolutionX": 0]), .invalid(.invalidResolution))
        XCTAssertEqual(DigitizerProtocol.parseSession(["action": "start", "normalized": "maybe"]), .invalid(.malformed))
        XCTAssertEqual(DigitizerProtocol.parseSession(["action": "start", "width": 10, "height": 10, "mode": "weird"]), .invalid(.malformed))
        XCTAssertEqual(DigitizerProtocol.parseSession(["action": 5]), .invalid(.malformed))
        XCTAssertEqual(DigitizerProtocol.parseSession(["active": "maybe"]), .invalid(.invalidState))

        let parsedBoundary = DigitizerProtocol.parseEvent(["x": 500, "y": 250, "pressure": 0.5, "active": true, "touching": true, "tool": "Pen"], session: session)
        XCTAssertEqual(parsedBoundary, .event(DigitizerEvent(
            normalizedX: 0.5, normalizedY: 0.5, pressure: 0.5, active: true, touching: true, tool: .pen
        )))
        XCTAssertEqual(DigitizerProtocol.parseEvent(["x": 1000, "y": 500], session: session).eventValue?.normalizedX, 1)
        XCTAssertEqual(DigitizerProtocol.parseEvent(["x": 1, "y": 1], session: normalizedDefault).eventValue?.normalizedX, 1)
        XCTAssertEqual(DigitizerProtocol.parseEvent(["x": 0.5, "y": 0.5, "tool": "eraser"], session: normalizedDefault).eventValue?.tool, .rubber)
        XCTAssertEqual(DigitizerProtocol.parseEvent(["x": 1, "y": 1], session: nil), .ignored(.noSession))
        XCTAssertEqual(DigitizerProtocol.parseEvent(["x": 1], session: session), .ignored(.partialCoordinates))
        XCTAssertEqual(DigitizerProtocol.parseEvent(["x": 1001, "y": 1], session: session), .ignored(.outOfRange))
        XCTAssertEqual(DigitizerProtocol.parseEvent(["x": 1.1, "y": 0.5], session: normalizedDefault), .ignored(.outOfRange))
        XCTAssertEqual(DigitizerProtocol.parseEvent(["x": Double.nan, "y": 1], session: session), .ignored(.nonFinite))
        XCTAssertEqual(DigitizerProtocol.parseEvent(["pressure": 1.5], session: session), .ignored(.invalidPressure))
        XCTAssertEqual(DigitizerProtocol.parseEvent(["tool": "brush"], session: session), .ignored(.invalidTool))
        XCTAssertEqual(DigitizerProtocol.parseEvent(["active": "maybe"], session: session), .ignored(.invalidState))
        XCTAssertEqual(DigitizerProtocol.parseEvent([:], session: session), .ignored(.empty))
        XCTAssertTrue(DigitizerEvent(normalizedX: 0.1, normalizedY: 0.1, pressure: nil, active: nil, touching: false, tool: nil).isLift)
        XCTAssertTrue(DigitizerEvent(normalizedX: nil, normalizedY: nil, pressure: nil, active: false, touching: nil, tool: nil).isLift)
        XCTAssertFalse(DigitizerEvent(normalizedX: nil, normalizedY: nil, pressure: nil, active: true, touching: true, tool: nil).isLift)

        let bounds = RemotePointerBounds(x: 10, y: 20, width: 1000, height: 500)
        let center = DigitizerMath.screenPoint(normalizedX: 0.5, normalizedY: 0.5, in: bounds)
        XCTAssertEqual(center, RemotePointerPoint(x: 510, y: 270))
        let clamped = DigitizerMath.screenPoint(normalizedX: 2, normalizedY: -1, in: bounds)
        XCTAssertEqual(clamped, RemotePointerPoint(x: 1010, y: 20))
        XCTAssertNil(DigitizerMath.screenPoint(normalizedX: .nan, normalizedY: 0, in: bounds))
        XCTAssertNil(DigitizerMath.screenPoint(normalizedX: 0, normalizedY: 0, in: RemotePointerBounds(x: 0, y: 0, width: 0, height: 1)))

        var machine = DigitizerStateMachine()
        XCTAssertTrue(machine.apply(DigitizerEvent(normalizedX: 0.5, normalizedY: 0.5, pressure: nil, active: true, touching: true, tool: nil)).isEmpty)
        _ = machine.startSession(session)
        var actions = machine.apply(DigitizerEvent(normalizedX: 0.25, normalizedY: 0.5, pressure: nil, active: true, touching: nil, tool: nil))
        XCTAssertEqual(actions, [.hover(DigitizerPoint(normalizedX: 0.25, normalizedY: 0.5), pressure: nil)])
        actions = machine.apply(DigitizerEvent(normalizedX: 0.25, normalizedY: 0.5, pressure: 0.4, active: true, touching: true, tool: nil))
        XCTAssertEqual(actions, [.penDown(DigitizerPoint(normalizedX: 0.25, normalizedY: 0.5), pressure: 0.4)])
        actions = machine.apply(DigitizerEvent(normalizedX: 0.5, normalizedY: 0.75, pressure: 0.6, active: true, touching: true, tool: .rubber))
        XCTAssertEqual(actions, [.penDrag(DigitizerPoint(normalizedX: 0.5, normalizedY: 0.75), pressure: 0.6)])
        XCTAssertEqual(machine.tool, .rubber)
        actions = machine.apply(DigitizerEvent(normalizedX: nil, normalizedY: nil, pressure: nil, active: nil, touching: false, tool: nil))
        XCTAssertEqual(actions, [.penUp(DigitizerPoint(normalizedX: 0.5, normalizedY: 0.75), pressure: 0.6)])
        _ = machine.apply(DigitizerEvent(normalizedX: 0.5, normalizedY: 0.75, pressure: nil, active: true, touching: true, tool: nil))
        let flushed = machine.endSession()
        XCTAssertEqual(flushed.count, 1)
        if case .penUp = flushed.first {} else { XCTFail("endSession must release an active stroke") }
        XCTAssertFalse(machine.isSessionActive)
        XCTAssertEqual(machine.stop(), [])
        _ = machine.startSession(session)
        _ = machine.apply(DigitizerEvent(normalizedX: 0.1, normalizedY: 0.1, pressure: nil, active: true, touching: true, tool: nil))
        let restarted = machine.startSession(normalizedDefault)
        XCTAssertEqual(restarted.count, 1, "Replacing a session releases the previous stroke")
        XCTAssertEqual(machine.session, normalizedDefault)
    }

    // MARK: - Input capture and sharing

    func testInputCapturePolicyEncodingAndKillSwitch() {
        XCTAssertEqual(
            InputCapturePermissionPolicy.evaluate(accessibility: .granted, listenAccess: true, listenRequested: false),
            .granted
        )
        XCTAssertEqual(
            InputCapturePermissionPolicy.evaluate(accessibility: .denied, listenAccess: true, listenRequested: true),
            .accessibilityRequired(.denied)
        )
        XCTAssertEqual(
            InputCapturePermissionPolicy.evaluate(accessibility: .granted, listenAccess: false, listenRequested: false),
            .listenAccessRequired
        )
        XCTAssertEqual(
            InputCapturePermissionPolicy.evaluate(accessibility: .granted, listenAccess: false, listenRequested: true),
            .denied
        )
        XCTAssertTrue(InputCapturePermission.granted.canCapture)
        XCTAssertFalse(InputCapturePermission.listenAccessRequired.canCapture)
        XCTAssertFalse(InputCapturePermission.denied.canCapture)
        XCTAssertFalse(InputCapturePermission.accessibilityRequired(.notDetermined).canCapture)
        XCTAssertTrue(InputCapturePermission.listenAccessRequired.message.contains("Input Monitoring"))
        XCTAssertTrue(InputCapturePermission.denied.message.contains("System Settings"))

        let move = InputCaptureEncoder.encode(.mouseMove(dx: 12.5, dy: -4.25))
        XCTAssertEqual(move?.type, "kdeconnect.mousepad.request")
        XCTAssertEqual(move?.body["dx"], .number(12.5))
        XCTAssertEqual(move?.body["dy"], .number(-4.25))
        let clampedMove = InputCaptureEncoder.encode(.mouseMove(dx: 99_999, dy: -99_999))
        XCTAssertEqual(clampedMove?.body["dx"], .number(4096))
        XCTAssertEqual(clampedMove?.body["dy"], .number(-4096))
        XCTAssertNil(InputCaptureEncoder.encode(.mouseMove(dx: .nan, dy: 1)))
        XCTAssertNil(InputCaptureEncoder.encode(.mouseMove(dx: 0, dy: 0)))

        let hold = InputCaptureEncoder.encode(.mouseButton(.left, down: true))
        let release = InputCaptureEncoder.encode(.mouseButton(.left, down: false))
        XCTAssertEqual(hold?.body["singlehold"], .bool(true))
        XCTAssertEqual(release?.body["singlerelease"], .bool(true))
        XCTAssertEqual(InputCaptureEncoder.encode(.mouseButton(.right, down: true))?.body["rightclick"], .bool(true))
        XCTAssertNil(InputCaptureEncoder.encode(.mouseButton(.right, down: false)))
        XCTAssertEqual(InputCaptureEncoder.encode(.mouseButton(.middle, down: true))?.body["middleclick"], .bool(true))
        XCTAssertNil(InputCaptureEncoder.encode(.mouseButton(.middle, down: false)))

        let scroll = InputCaptureEncoder.encode(.scroll(horizontal: 2.5, vertical: -3))
        XCTAssertEqual(scroll?.body["scroll"], .bool(true))
        XCTAssertEqual(scroll?.body["dx"], .number(2.5))
        XCTAssertEqual(scroll?.body["dy"], .number(-3))
        let clampedScroll = InputCaptureEncoder.encode(.scroll(horizontal: 100, vertical: -100))
        XCTAssertEqual(clampedScroll?.body["dx"], .number(32))
        XCTAssertEqual(clampedScroll?.body["dy"], .number(-32))
        XCTAssertNil(InputCaptureEncoder.encode(.scroll(horizontal: 0, vertical: 0)))
        XCTAssertNil(InputCaptureEncoder.encode(.scroll(horizontal: .nan, vertical: 1)))
        XCTAssertEqual(InputCaptureEncoder.encode(.scroll(horizontal: 0.2, vertical: 0))?.body["dx"], .number(0.2))

        let key = InputCaptureEncoder.encode(.key(text: "a", specialKey: nil, modifiers: [.shift, .command]))
        XCTAssertEqual(key?.body["key"], .string("a"))
        XCTAssertEqual(key?.body["shift"], .bool(true))
        XCTAssertEqual(key?.body["ctrl"], .bool(false))
        XCTAssertEqual(key?.body["alt"], .bool(false))
        XCTAssertEqual(key?.body["super"], .bool(true))
        let special = InputCaptureEncoder.encode(.key(text: nil, specialKey: .backspace, modifiers: []))
        XCTAssertEqual(special?.body["specialKey"], .integer(1))
        XCTAssertNil(special?.body["key"])
        let spaceSpecial = InputCaptureEncoder.encode(.key(text: nil, specialKey: .space, modifiers: []))
        XCTAssertEqual(spaceSpecial?.body["key"], .string(" "))
        XCTAssertNil(spaceSpecial?.body["specialKey"])
        let bSpecial = InputCaptureEncoder.encode(.key(text: nil, specialKey: .keyB, modifiers: []))
        XCTAssertEqual(bSpecial?.body["key"], .string("b"))
        XCTAssertNil(InputCaptureEncoder.encode(.key(text: "", specialKey: nil, modifiers: [])))
        XCTAssertNil(InputCaptureEncoder.encode(.key(text: nil, specialKey: nil, modifiers: [])))
        XCTAssertNil(InputCaptureEncoder.encode(.key(text: "a\nb", specialKey: nil, modifiers: [])))
        XCTAssertNil(InputCaptureEncoder.encode(.key(text: "a\u{0}b", specialKey: nil, modifiers: [])))
        XCTAssertNil(InputCaptureEncoder.encode(.key(text: String(repeating: "a", count: 257), specialKey: nil, modifiers: [])))
        XCTAssertNotNil(InputCaptureEncoder.encode(.key(text: String(repeating: "a", count: 256), specialKey: nil, modifiers: [])))
        XCTAssertFalse(InputCaptureEncoder.isValidText(""))
        XCTAssertFalse(InputCaptureEncoder.isValidText("a\rb"))
        XCTAssertTrue(InputCaptureEncoder.isValidText("hello world"))

        let expectedCodes: [(RemoteSpecialKey, Int)] = [
            (.backspace, 1), (.tab, 2), (.left, 4), (.up, 5), (.right, 6), (.down, 7),
            (.pageUp, 8), (.pageDown, 9), (.home, 10), (.end, 11), (.returnKey, 12),
            (.deleteForward, 13), (.escape, 14),
            (.f1, 21), (.f2, 22), (.f3, 23), (.f4, 24), (.f5, 25), (.f6, 26),
            (.f7, 27), (.f8, 28), (.f9, 29), (.f10, 30), (.f11, 31), (.f12, 32)
        ]
        for (key, code) in expectedCodes {
            XCTAssertEqual(InputCaptureKeyMap.kdeSpecialKeyCode(for: key), code)
        }
        XCTAssertNil(InputCaptureKeyMap.kdeSpecialKeyCode(for: .space))
        XCTAssertNil(InputCaptureKeyMap.kdeSpecialKeyCode(for: .keyB))
        XCTAssertEqual(InputCaptureKeyMap.specialKey(forVirtualKeyCode: 0x33), .backspace)
        XCTAssertEqual(InputCaptureKeyMap.specialKey(forVirtualKeyCode: 0x7E), .up)
        XCTAssertEqual(InputCaptureKeyMap.specialKey(forVirtualKeyCode: 0x31), .space)
        XCTAssertNil(InputCaptureKeyMap.specialKey(forVirtualKeyCode: 0x0B))
        XCTAssertNil(InputCaptureKeyMap.specialKey(forVirtualKeyCode: 0x00))

        var state = InputCaptureState()
        XCTAssertFalse(state.isCapturing)
        XCTAssertTrue(state.start())
        XCTAssertTrue(state.start())
        state.recordForwarded(hold!)
        XCTAssertEqual(state.forwardedEventCount, 1)
        XCTAssertTrue(state.heldLeftButton)
        state.recordForwarded(scroll!)
        XCTAssertEqual(state.forwardedEventCount, 2)
        let releasedOnStop = state.stop()
        XCTAssertFalse(state.isCapturing)
        XCTAssertFalse(state.heldLeftButton)
        XCTAssertEqual(releasedOnStop.count, 1)
        XCTAssertEqual(releasedOnStop.first?.body["singlerelease"], .bool(true))
        XCTAssertTrue(state.stop().isEmpty)
        state.recordForwarded(hold!)
        XCTAssertEqual(state.forwardedEventCount, 2, "Packets are ignored after stop")
        state.noteTapReenabled()
        state.recordDropped()
        XCTAssertEqual(state.tapReenableCount, 1)
        XCTAssertEqual(state.droppedEventCount, 1)
    }

    func testInputSharingProtocolMathPolicyAndLifecycle() {
        XCTAssertEqual(InputSharingProtocol.parse(type: "kdeconnect.other", body: [:]), .ignored(.unsupportedType))
        XCTAssertEqual(
            InputSharingProtocol.parse(type: InputSharingProtocol.shareType, body: ["releaseDeltax": 12, "releaseDeltay": -4]),
            .release(deltaX: 12, deltaY: -4)
        )
        XCTAssertEqual(
            InputSharingProtocol.parse(type: InputSharingProtocol.shareType, body: ["releaseDeltaX": 1.5]),
            .release(deltaX: 1.5, deltaY: nil)
        )
        XCTAssertEqual(
            InputSharingProtocol.parse(type: InputSharingProtocol.shareType, body: ["releaseDeltax": 1_000_001]),
            .ignored(.outOfRange)
        )
        XCTAssertEqual(
            InputSharingProtocol.parse(type: InputSharingProtocol.shareType, body: ["releaseDeltax": Double.nan]),
            .ignored(.nonFinite)
        )
        XCTAssertEqual(
            InputSharingProtocol.parse(type: InputSharingProtocol.shareType, body: ["releaseDeltax": true]),
            .ignored(.malformed)
        )
        XCTAssertEqual(
            InputSharingProtocol.parse(type: InputSharingProtocol.shareType, body: [:]),
            .ignored(.empty)
        )
        XCTAssertEqual(
            InputSharingProtocol.parse(type: InputSharingProtocol.requestType, body: ["exitEdge": 4, "deltaX": 15, "deltaY": -7]),
            .edgeEntry(InputSharingEntryPoint(edge: .right, deltaX: 15, deltaY: -7))
        )
        XCTAssertEqual(
            InputSharingProtocol.parse(type: InputSharingProtocol.requestType, body: ["startEdge": 8]),
            .edgeEntry(InputSharingEntryPoint(edge: .bottom, deltaX: 0, deltaY: 0))
        )
        XCTAssertEqual(
            InputSharingProtocol.parse(type: InputSharingProtocol.requestType, body: ["exitEdge": 3]),
            .ignored(.unknownEdge)
        )
        XCTAssertEqual(
            InputSharingProtocol.parse(type: InputSharingProtocol.requestType, body: ["action": "enable"]),
            .enableRequested
        )
        XCTAssertEqual(
            InputSharingProtocol.parse(type: InputSharingProtocol.requestType, body: ["enabled": true]),
            .enableRequested
        )
        XCTAssertEqual(
            InputSharingProtocol.parse(type: InputSharingProtocol.requestType, body: ["disable": true]),
            .disableRequested
        )
        XCTAssertEqual(
            InputSharingProtocol.parse(type: InputSharingProtocol.requestType, body: ["action": "bogus"]),
            .ignored(.invalidState)
        )
        XCTAssertEqual(
            InputSharingProtocol.parse(type: InputSharingProtocol.shareType, body: ["dx": 5, "dy": 6, "singleclick": true]),
            .pointer(MousepadRequestParser.parse(["dx": 5, "dy": 6, "singleclick": true]))
        )
        XCTAssertEqual(
            InputSharingProtocol.parse(type: InputSharingProtocol.shareType, body: ["dx": 0, "dy": 0]),
            .ignored(.empty)
        )
        XCTAssertEqual(
            InputSharingProtocol.encodeSessionState(enabled: true),
            InputCapturePacket(type: InputSharingProtocol.requestType, body: ["enabled": .bool(true)])
        )
        XCTAssertEqual(
            InputSharingProtocol.encodeSessionState(enabled: false),
            InputCapturePacket(type: InputSharingProtocol.requestType, body: ["enabled": .bool(false)])
        )
        XCTAssertEqual(InputSharingProtocol.handledTypes, [
            "kdeconnect.shareinputdevices",
            "kdeconnect.shareinputdevices.request"
        ])
        XCTAssertEqual(InputSharingProtocol.outgoingTypes, [
            "kdeconnect.mousepad.request",
            "kdeconnect.shareinputdevices.request"
        ])

        let bounds = RemotePointerBounds(x: 0, y: 0, width: 100, height: 100)
        XCTAssertEqual(
            InputSharingMath.entryPoint(exitEdge: .bottom, deltaX: 10, deltaY: 0, in: bounds),
            RemotePointerPoint(x: 10, y: 0)
        )
        XCTAssertEqual(
            InputSharingMath.entryPoint(exitEdge: .top, deltaX: 200, deltaY: 0, in: bounds),
            RemotePointerPoint(x: 100, y: 100)
        )
        XCTAssertEqual(
            InputSharingMath.entryPoint(exitEdge: .right, deltaX: 0, deltaY: 50, in: bounds),
            RemotePointerPoint(x: 0, y: 50)
        )
        XCTAssertEqual(
            InputSharingMath.entryPoint(exitEdge: .left, deltaX: 0, deltaY: 10, in: bounds),
            RemotePointerPoint(x: 100, y: 10)
        )
        XCTAssertNil(InputSharingMath.entryPoint(exitEdge: .top, deltaX: 0, deltaY: 0, in: RemotePointerBounds(x: 0, y: 0, width: 0, height: 1)))

        XCTAssertEqual(InputSharingPolicy.decision(isPaired: false, isPluginEnabled: true, permission: .granted), .rejectUnpaired)
        XCTAssertEqual(InputSharingPolicy.decision(isPaired: true, isPluginEnabled: false, permission: .granted), .rejectDisabled)
        XCTAssertEqual(
            InputSharingPolicy.decision(isPaired: true, isPluginEnabled: true, permission: .listenAccessRequired),
            .permissionRequired(.listenAccessRequired)
        )
        XCTAssertEqual(InputSharingPolicy.decision(isPaired: true, isPluginEnabled: true, permission: .granted), .startCapture)

        var lifecycle = InputSharingLifecycle()
        XCTAssertFalse(lifecycle.setUserEnabled(true, decision: .permissionRequired(.listenAccessRequired)))
        XCTAssertFalse(lifecycle.wantsSharing)
        XCTAssertFalse(lifecycle.incomingEnable(decision: .startCapture), "Remote enable never turns sharing on by itself")
        XCTAssertTrue(lifecycle.setUserEnabled(true, decision: .startCapture))
        XCTAssertTrue(lifecycle.wantsSharing)
        XCTAssertTrue(lifecycle.isSharingEnabled)
        XCTAssertFalse(lifecycle.incomingEnable(decision: .startCapture), "Already enabled is not a transition")
        lifecycle.setRemoteControlActive(true)
        XCTAssertTrue(lifecycle.isRemoteControlActive)
        XCTAssertTrue(lifecycle.incomingDisable())
        XCTAssertFalse(lifecycle.wantsSharing)
        XCTAssertFalse(lifecycle.isSharingEnabled)
        XCTAssertFalse(lifecycle.incomingDisable())
        XCTAssertTrue(lifecycle.setUserEnabled(true, decision: .startCapture))
        lifecycle.setRemoteControlActive(true)
        XCTAssertTrue(lifecycle.teardown())
        XCTAssertFalse(lifecycle.isRemoteControlActive)
        XCTAssertFalse(lifecycle.teardown())
        XCTAssertTrue(lifecycle.setUserEnabled(true, decision: .startCapture))
        lifecycle.setRemoteControlActive(true)
        XCTAssertTrue(lifecycle.permissionRevoked())
        XCTAssertFalse(lifecycle.wantsSharing)
        XCTAssertFalse(lifecycle.isSharingEnabled)
        XCTAssertTrue(lifecycle.isRemoteControlActive)
        XCTAssertFalse(lifecycle.permissionRevoked())
    }
}

private extension DigitizerSessionOutcome {
    var isStartNormalized: Bool {
        if case .start(let session) = self { return session.isNormalized }
        return false
    }
}

private extension DigitizerEventOutcome {
    var eventValue: DigitizerEvent? {
        if case .event(let event) = self { return event }
        return nil
    }
}
