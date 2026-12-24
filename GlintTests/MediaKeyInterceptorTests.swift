import AppKit
import Carbon.HIToolbox
import CoreAudio
import XCTest
@testable import Glint

/// The event-tap plumbing around `MediaKeyInterceptor.action`: start/stop, decoding a real
/// NX_SYSDEFINED CGEvent, consuming vs passing the key, the C callback, and the DDC/OSD work
/// that follows. The tap is a plain Mach port and the display stack is the in-memory fakes,
/// so no keyboard tap is installed and no monitor is touched.
@MainActor
final class MediaKeyInterceptorTests: XCTestCase {
    private var transport: FakeDDCTransport!
    private var audio: FakeSystemAudio!
    private var env: FakeDisplayEnvironment!
    private var prefs: Preferences!
    private var manager: DisplayManager!
    private var osd: [(icon: String, value: Int)] = []
    private var osdArrived: XCTestExpectation?
    private var ports: [CFMachPort] = []
    private var keyboard: FakeKeyboard!

    override func setUp() async throws {
        try await super.setUp()
        transport = FakeDDCTransport()
        audio = FakeSystemAudio()
        env = FakeDisplayEnvironment()
        (prefs, _) = makePreferences()
        prefs.syncWithBuiltIn = false
        osd = []
        keyboard = FakeKeyboard()
        env.addExternal(10, name: "LG HDR 4K")
        env.cursor = 10
        transport.set(.brightness, current: 50, max: 100, on: 10)
        transport.set(.volume, current: 20, max: 100, on: 10)
        manager = makeFakeDisplayManager(preferences: prefs, transport: transport, audio: audio, environment: env)
    }

    override func tearDown() async throws {
        for port in ports { CFMachPortInvalidate(port) }
        ports = []
        try await super.tearDown()
    }

    private func makeInterceptor(
        factory: MediaKeyInterceptor.TapFactory? = nil,
        switchTap: @escaping MediaKeyInterceptor.TapSwitch = { _, _ in },
        listenAccess: MediaKeyInterceptor.KeyAccess = .init(granted: { true }, request: {}),
        controlAccess: MediaKeyInterceptor.KeyAccess = .init(granted: { true }, request: {})
    ) -> MediaKeyInterceptor {
        MediaKeyInterceptor(
            preferences: { [unowned self] in prefs },
            displayManager: { [unowned self] in manager },
            tapFactory: factory ?? { [unowned self] _, _, _ in
                let port = makeFakeTapPort()
                ports.append(port)
                return port
            },
            tapSwitch: switchTap,
            listenAccess: listenAccess,
            controlAccess: controlAccess,
            shortcutFactory: { [unowned self] in keyboard.shortcuts(wanted: $0) },
            presentOSD: { [unowned self] icon, value, _ in
                osd.append((icon, value))
                osdArrived?.fulfill()
            }
        )
    }

    /// A real NX_SYSDEFINED "aux control button" event, as the HID system delivers media keys.
    private func mediaKeyEvent(_ keyCode: Int32, down: Bool = true, subtype: Int16 = 8) throws -> CGEvent {
        let data1 = (Int(keyCode) << 16) | ((down ? 0x0A : 0x0B) << 8)
        let event = NSEvent.otherEvent(
            with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, subtype: subtype, data1: data1, data2: -1
        )
        return try XCTUnwrap(event?.cgEvent)
    }

    private let proxy = OpaquePointer(bitPattern: 0x1)!
    private let systemDefined = CGEventType(rawValue: 14)!

    /// Presses a key through `handleMediaKey` and waits for the queued DDC work and OSD.
    private func press(_ keyCode: Int32, on interceptor: MediaKeyInterceptor, expectOSD: Bool = true) throws -> CGEvent? {
        osdArrived = expectOSD ? expectation(description: "OSD shown") : nil
        let result = interceptor.handleMediaKey(proxy: proxy, type: systemDefined, event: try mediaKeyEvent(keyCode))
        if expectOSD { wait(for: [osdArrived!], timeout: 5) }
        interceptor.waitForPendingWork()
        return result
    }

    // MARK: - start / stop

    func testStartInstallsTheTapAndStopRemovesIt() {
        var switches: [Bool] = []
        var masks: [CGEventMask] = []
        let interceptor = makeInterceptor(
            factory: { [unowned self] mask, options, _ in
                masks.append(mask)
                XCTAssertEqual(options, .defaultTap, "swallowing the keys is the default")
                let port = makeFakeTapPort()
                ports.append(port)
                return port
            },
            switchTap: { _, enabled in switches.append(enabled) }
        )
        XCTAssertFalse(interceptor.isActive)

        interceptor.start()
        XCTAssertTrue(interceptor.isActive)
        XCTAssertEqual(switches, [true])
        XCTAssertEqual(masks.count, 1)
        XCTAssertEqual(masks[0], 1 << 14, "only NX_SYSDEFINED: Glint must never be handed typed keys")
        XCTAssertFalse(interceptor.isListening)

        interceptor.start()                       // already running: no second tap
        XCTAssertEqual(masks.count, 1)
        XCTAssertEqual(switches, [true])

        interceptor.stop()
        XCTAssertFalse(interceptor.isActive)
        XCTAssertEqual(switches, [true, false])

        interceptor.stop()                        // stopping twice is harmless
        XCTAssertEqual(switches, [true, false])
    }

    func testStartWithoutAccessibilityLeavesTheInterceptorInactive() {
        let interceptor = makeInterceptor(factory: { _, _, _ in nil })
        interceptor.start()
        XCTAssertFalse(interceptor.isActive)
        interceptor.stop()
        XCTAssertFalse(interceptor.isActive)
    }

    /// macOS 27.3 warns about an app as soon as it creates a swallowing tap without control
    /// of the Mac, so neither may happen before the user asks for it.
    func testWithoutControlNothingIsCreatedOrAskedUntilTheUserAsks() {
        var asked = 0
        var granted = false
        var created = 0
        let interceptor = makeInterceptor(
            factory: { [unowned self] _, _, _ in
                created += 1
                let port = makeFakeTapPort()
                ports.append(port)
                return port
            },
            controlAccess: .init(granted: { granted }, request: { asked += 1 })
        )
        interceptor.start()
        interceptor.checkAccess()
        XCTAssertEqual(asked, 0)
        XCTAssertEqual(created, 0)
        XCTAssertFalse(interceptor.isActive)

        interceptor.requestControl()
        XCTAssertEqual(asked, 1)
        granted = true
        interceptor.checkAccess()
        XCTAssertTrue(interceptor.isActive, "the keys must work without a relaunch")
        interceptor.checkAccess()
        XCTAssertEqual(created, 1)
    }

    func testStoppingWhileWaitingForAccessStaysStopped() {
        var granted = false
        let interceptor = makeInterceptor(controlAccess: .init(granted: { granted }, request: {}))
        interceptor.start()
        interceptor.stop()
        granted = true
        interceptor.checkAccess()
        XCTAssertFalse(interceptor.isActive)
    }

    func testCanRestartAfterStop() {
        var created = 0
        let interceptor = makeInterceptor(factory: { [unowned self] _, _, _ in
            created += 1
            let port = makeFakeTapPort()
            ports.append(port)
            return port
        })
        interceptor.start()
        interceptor.stop()
        interceptor.start()
        XCTAssertEqual(created, 2)
        XCTAssertTrue(interceptor.isActive)
    }

    func testNoKeyFeatureMeansNoTapAndNoRequest() {
        prefs.interceptBrightness = false
        prefs.interceptVolume = false
        prefs.keyMethod = .listen
        var asked = 0
        let interceptor = makeInterceptor(
            factory: { _, _, _ in XCTFail("no tap may be created"); return nil },
            listenAccess: .init(granted: { false }, request: { asked += 1 })
        )
        interceptor.start()
        XCTAssertFalse(interceptor.isActive)
        XCTAssertEqual(asked, 0)
    }

    // MARK: - Shortcuts

    func testShortcutsNeedNoTapAndNoPermission() {
        prefs.keyMethod = .shortcuts
        manager.refresh()
        let interceptor = makeInterceptor(
            factory: { _, _, _ in XCTFail("no tap: macOS 27.3 warns about it"); return nil },
            listenAccess: .init(granted: { XCTFail("not needed"); return false }, request: { XCTFail("not needed") }),
            controlAccess: .init(granted: { XCTFail("not needed"); return false }, request: { XCTFail("not needed") })
        )
        interceptor.start()
        XCTAssertTrue(interceptor.isActive)
        XCTAssertEqual(keyboard.mappedKeys.count, 5)

        osdArrived = expectation(description: "OSD shown")
        interceptor.handleShortcut(Int(NX_KEYTYPE_BRIGHTNESS_UP))
        wait(for: [osdArrived!], timeout: 5)
        XCTAssertEqual(transport.writtenValues(.brightness, on: 10), [56])

        interceptor.stop()
        XCTAssertFalse(interceptor.isActive)
        XCTAssertTrue(keyboard.map.isEmpty)
    }

    func testShortcutsTakeOnlyTheKeysAMonitorCanUse() {
        prefs.keyMethod = .shortcuts
        prefs.interceptVolume = false
        manager.refresh()
        let interceptor = makeInterceptor()
        interceptor.start()
        XCTAssertEqual(keyboard.mappedKeys, Set(KeyShortcuts.brightnessKeys.map(\.mediaKey)))
        env.externals = []
        manager.refresh()
        interceptor.refreshShortcuts()
        XCTAssertTrue(keyboard.map.isEmpty, "with no monitor the keys belong to macOS")
        XCTAssertTrue(interceptor.isActive)
    }

    func testOverlappingAbsencesAllEndBeforeTheKeysAreTakenAgain() {
        prefs.keyMethod = .shortcuts
        manager.refresh()
        let interceptor = makeInterceptor()
        interceptor.start()
        interceptor.setAway(true, because: "screen saver")
        interceptor.setAway(true, because: "locked")
        interceptor.setAway(false, because: "screen saver")
        XCTAssertTrue(keyboard.map.isEmpty)
        interceptor.setAway(false, because: "locked")
        XCTAssertEqual(keyboard.mappedKeys.count, 5)
    }

    func testLeavingShortcutsClearsTheirMap() {
        keyboard.map = Array(KeyShortcuts.allMappings)
        prefs.keyMethod = .control
        let interceptor = makeInterceptor()
        interceptor.start()
        XCTAssertTrue(keyboard.map.isEmpty)
        XCTAssertTrue(interceptor.isActive)
    }

    // MARK: - Listen only

    private func makeListening() -> MediaKeyInterceptor {
        prefs.keyMethod = .listen
        let interceptor = makeInterceptor(factory: { [unowned self] mask, options, _ in
            XCTAssertEqual(options, .listenOnly, "a filtering tap would need control of the Mac")
            XCTAssertEqual(mask, 1 << 14)
            let port = makeFakeTapPort()
            ports.append(port)
            return port
        })
        interceptor.start()
        XCTAssertTrue(interceptor.isActive)
        XCTAssertTrue(interceptor.isListening)
        return interceptor
    }

    func testListenOnlyAsksForInputMonitoringAndWaits() {
        prefs.keyMethod = .listen
        var asked = 0
        let interceptor = makeInterceptor(
            factory: { _, _, _ in XCTFail("no tap before Input Monitoring is granted"); return nil },
            listenAccess: .init(granted: { false }, request: { asked += 1 })
        )
        interceptor.start()
        interceptor.checkAccess()
        XCTAssertEqual(asked, 1)
        XCTAssertFalse(interceptor.isActive)
    }

    func testListeningStartsAsSoonAsInputMonitoringIsGranted() {
        prefs.keyMethod = .listen
        var granted = false
        let interceptor = makeInterceptor(listenAccess: .init(granted: { granted }, request: {}))
        interceptor.start()
        XCTAssertFalse(interceptor.isActive)
        granted = true
        interceptor.checkAccess()
        XCTAssertTrue(interceptor.isActive)
        XCTAssertTrue(interceptor.isListening)
    }

    func testListeningStepsTheMonitorAndLeavesTheKeyToMacOS() throws {
        let interceptor = makeListening()
        XCTAssertNotNil(try press(Int32(NX_KEYTYPE_BRIGHTNESS_UP), on: interceptor))
        XCTAssertEqual(transport.writtenValues(.brightness, on: 10), [56])
        XCTAssertEqual(osd.map(\.value), [56])
        interceptor.stop()
        XCTAssertFalse(interceptor.isListening)
    }

    func testListeningNeverStepsTheMacsOwnSpeakers() throws {
        prefs.syncWithBuiltIn = true
        let interceptor = makeListening()
        // Built-in output: macOS changes it and shows its own indicator, so Glint does neither.
        XCTAssertNotNil(try press(Int32(NX_KEYTYPE_SOUND_UP), on: interceptor, expectOSD: false))
        XCTAssertTrue(audio.setVolumeCalls.isEmpty)
        XCTAssertFalse(transport.writtenValues(.volume, on: 10).isEmpty, "the monitor still follows")
        XCTAssertTrue(osd.isEmpty)
    }

    func testListeningMuteFollowsWhatMacOSDid() throws {
        prefs.syncWithBuiltIn = true
        let interceptor = makeListening()
        audio.muted = true                        // macOS has just muted the Mac
        XCTAssertNotNil(try press(Int32(NX_KEYTYPE_MUTE), on: interceptor, expectOSD: false))
        XCTAssertEqual(transport.writtenValues(.volume, on: 10), [0])
        audio.muted = false                       // and unmuted it again
        _ = try press(Int32(NX_KEYTYPE_MUTE), on: interceptor, expectOSD: false)
        XCTAssertEqual(transport.writtenValues(.volume, on: 10), [0, 20], "back to its own volume")
        XCTAssertTrue(audio.setMutedCalls.isEmpty)
    }

    func testListeningMuteTogglesAMonitorThatPlaysTheSound() throws {
        prefs.syncWithBuiltIn = true
        audio.transport = kAudioDeviceTransportTypeHDMI
        audio.muted = false                       // reported, but macOS can't flip it
        let interceptor = makeListening()
        _ = try press(Int32(NX_KEYTYPE_MUTE), on: interceptor)
        _ = try press(Int32(NX_KEYTYPE_MUTE), on: interceptor)
        XCTAssertEqual(transport.writtenValues(.volume, on: 10), [0, 20])
        XCTAssertEqual(osd.map(\.icon), ["speaker.slash.fill", "speaker.wave.2.fill"])
        XCTAssertTrue(audio.setMutedCalls.isEmpty)
    }

    // MARK: - handleMediaKey

    func testBrightnessKeyIsConsumedAndStepsTheCursorMonitor() throws {
        let interceptor = makeInterceptor()
        let result = try press(Int32(NX_KEYTYPE_BRIGHTNESS_UP), on: interceptor)
        XCTAssertNil(result, "a handled key is swallowed so macOS never sees it")
        XCTAssertEqual(transport.writtenValues(.brightness, on: 10), [56])   // 50 + 6.25% of 100, truncated
        XCTAssertEqual(osd.map(\.icon), ["sun.max.fill"])
        XCTAssertEqual(osd.map(\.value), [56])
    }

    func testBrightnessDownLowersIt() throws {
        let interceptor = makeInterceptor()
        _ = try press(Int32(NX_KEYTYPE_BRIGHTNESS_DOWN), on: interceptor)
        XCTAssertEqual(transport.writtenValues(.brightness, on: 10), [44])
        XCTAssertEqual(osd.map(\.value), [44])
    }

    func testVolumeKeysStepTheSystemOutputAndShowTheSpeakerPill() throws {
        let interceptor = makeInterceptor()
        let up = try press(Int32(NX_KEYTYPE_SOUND_UP), on: interceptor)
        XCTAssertNil(up)
        XCTAssertEqual(audio.setVolumeCalls.count, 1)
        XCTAssertEqual(audio.setVolumeCalls[0], 0.5625, accuracy: 0.0001)
        XCTAssertEqual(osd.map(\.icon), ["speaker.wave.2.fill"])
        XCTAssertEqual(osd.map(\.value), [56])
    }

    func testMuteKeyTogglesAndShowsTheSlashedSpeaker() throws {
        let interceptor = makeInterceptor()
        let result = try press(Int32(NX_KEYTYPE_MUTE), on: interceptor)
        XCTAssertNil(result)
        XCTAssertEqual(audio.setMutedCalls, [true])
        XCTAssertEqual(osd.map(\.icon), ["speaker.slash.fill"])
        XCTAssertEqual(osd.map(\.value), [0])

        _ = try press(Int32(NX_KEYTYPE_MUTE), on: interceptor)
        XCTAssertEqual(audio.setMutedCalls, [true, false])
        XCTAssertEqual(osd.map(\.icon), ["speaker.slash.fill", "speaker.wave.2.fill"])
    }

    func testKeyIsPassedThroughWhenInterceptionIsOff() throws {
        prefs.interceptBrightness = false
        let interceptor = makeInterceptor()
        let result = try press(Int32(NX_KEYTYPE_BRIGHTNESS_UP), on: interceptor, expectOSD: false)
        XCTAssertNotNil(result)
        XCTAssertTrue(transport.writes.isEmpty)
        XCTAssertTrue(osd.isEmpty)
    }

    func testUnrelatedMediaKeysAndKeyUpsPassThrough() throws {
        let interceptor = makeInterceptor()
        XCTAssertNotNil(try press(Int32(NX_KEYTYPE_PLAY), on: interceptor, expectOSD: false))
        let up = interceptor.handleMediaKey(
            proxy: proxy, type: systemDefined, event: try mediaKeyEvent(Int32(NX_KEYTYPE_BRIGHTNESS_UP), down: false)
        )
        XCTAssertNotNil(up)
        interceptor.waitForPendingWork()
        XCTAssertTrue(transport.writes.isEmpty)
    }

    func testOtherEventTypesAndSubtypesPassThrough() throws {
        let interceptor = makeInterceptor()
        let keyDown = try mediaKeyEvent(Int32(NX_KEYTYPE_BRIGHTNESS_UP))
        XCTAssertNotNil(interceptor.handleMediaKey(proxy: proxy, type: .keyDown, event: keyDown))

        let otherSubtype = try mediaKeyEvent(Int32(NX_KEYTYPE_BRIGHTNESS_UP), subtype: 7)
        XCTAssertNotNil(interceptor.handleMediaKey(proxy: proxy, type: systemDefined, event: otherSubtype))
        interceptor.waitForPendingWork()
        XCTAssertTrue(transport.writes.isEmpty)
    }

    func testNoDDCMonitorMeansBrightnessKeysAreLeftToMacOS() throws {
        env.externals = []
        manager.refresh()
        let interceptor = makeInterceptor()
        let result = try press(Int32(NX_KEYTYPE_BRIGHTNESS_UP), on: interceptor, expectOSD: false)
        XCTAssertNotNil(result)
    }

    // MARK: - simulate (UI-test hook)

    func testSimulateRoutesAKeyExactlyLikeTheTap() {
        let interceptor = makeInterceptor()
        osdArrived = expectation(description: "OSD shown")
        interceptor.simulate(MediaKey(keyCode: Int(NX_KEYTYPE_BRIGHTNESS_UP), isDown: true))
        wait(for: [osdArrived!], timeout: 5)
        XCTAssertEqual(transport.writtenValues(.brightness, on: 10), [56])

        interceptor.simulate(MediaKey(keyCode: Int(NX_KEYTYPE_BRIGHTNESS_UP), isDown: false))   // key-up: nothing
        interceptor.waitForPendingWork()
        XCTAssertEqual(transport.writtenValues(.brightness, on: 10), [56])
    }

    // MARK: - C callback

    func testCallbackPassesEventsThroughWhenThereIsNoInterceptor() throws {
        let event = try mediaKeyEvent(Int32(NX_KEYTYPE_BRIGHTNESS_UP))
        let result = mediaKeyCallback(proxy: proxy, type: systemDefined, event: event, userInfo: nil)
        XCTAssertNotNil(result)
        result?.release()
    }

    func testCallbackHandsMediaKeysToTheInterceptor() throws {
        let interceptor = makeInterceptor()
        let userInfo = Unmanaged.passUnretained(interceptor).toOpaque()

        osdArrived = expectation(description: "OSD shown")
        let consumed = mediaKeyCallback(proxy: proxy, type: systemDefined, event: try mediaKeyEvent(Int32(NX_KEYTYPE_BRIGHTNESS_UP)), userInfo: userInfo)
        XCTAssertNil(consumed)
        wait(for: [osdArrived!], timeout: 5)

        let passed = mediaKeyCallback(proxy: proxy, type: systemDefined, event: try mediaKeyEvent(Int32(NX_KEYTYPE_PLAY)), userInfo: userInfo)
        XCTAssertNotNil(passed)
        passed?.release()
    }

    func testCallbackReEnablesATapMacOSDisabled() throws {
        var switches: [Bool] = []
        let interceptor = makeInterceptor(switchTap: { _, enabled in switches.append(enabled) })
        interceptor.start()                       // switches == [true]
        let userInfo = Unmanaged.passUnretained(interceptor).toOpaque()

        for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            let result = mediaKeyCallback(proxy: proxy, type: type, event: try mediaKeyEvent(Int32(NX_KEYTYPE_MUTE)), userInfo: userInfo)
            XCTAssertNotNil(result, "the event itself is never dropped")
            result?.release()
        }
        // The re-enable hops to the main queue.
        let deadline = Date().addingTimeInterval(5)
        while switches.count < 3 && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(switches, [true, true, true])

        let noInterceptor = mediaKeyCallback(proxy: proxy, type: .tapDisabledByTimeout, event: try mediaKeyEvent(Int32(NX_KEYTYPE_MUTE)), userInfo: nil)
        XCTAssertNotNil(noInterceptor)
        noInterceptor?.release()
    }
}
