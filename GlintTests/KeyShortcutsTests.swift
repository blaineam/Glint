import Carbon.HIToolbox
import XCTest
@testable import Glint

/// The system key map and global shortcuts, in memory: tests never remap the real keyboard.
final class FakeKeyboard {
    var map: [KeyShortcuts.Mapping] = []
    var keyboards: Set<UInt64> = [1]
    var writes = 0
    var refused: Set<Int> = []
    private(set) var hotKeys: Set<Int> = []
    /// Set if a key was ever mapped with no shortcut to catch it, which would kill the key.
    private(set) var deadKeySeen = false

    func shortcuts(wanted: @escaping () -> [KeyShortcuts.Key]) -> KeyShortcuts {
        KeyShortcuts(
            keyMap: .init(read: { self.map }, write: { self.map = $0; self.writes += 1; self.check() }, keyboards: { self.keyboards }),
            hotKeys: .init(
                register: { key in
                    guard !self.refused.contains(key.mediaKey) else { return false }
                    self.hotKeys.insert(key.mediaKey)
                    return true
                },
                unregister: { self.hotKeys.remove($0.mediaKey); self.check() }
            ),
            wanted: wanted
        )
    }

    var mappedKeys: Set<Int> {
        Set(KeyShortcuts.allKeys.filter { !Set(KeyShortcuts.mappings(for: $0)).isDisjoint(with: map) }.map(\.mediaKey))
    }

    private func check() {
        if !mappedKeys.isSubset(of: hotKeys) { deadKeySeen = true }
    }
}

final class KeyShortcutsTests: XCTestCase {
    private let keyboard = FakeKeyboard()
    private var wanted = KeyShortcuts.allKeys
    private lazy var shortcuts = keyboard.shortcuts { [unowned self] in wanted }
    /// Caps Lock to Escape, set by the user or another app.
    private let foreign = KeyShortcuts.Mapping(source: 0x0007_0000_0039, destination: 0x0007_0000_0029)

    override func tearDown() {
        XCTAssertFalse(keyboard.deadKeySeen, "a key was remapped with no shortcut to catch it")
        super.tearDown()
    }

    func testEveryKeyHasItsOwnFunctionKeyAndSources() {
        XCTAssertEqual(Set(KeyShortcuts.allKeys.map(\.functionKeyUsage)).count, 5)
        XCTAssertEqual(Set(KeyShortcuts.allKeys.map(\.functionKeyCode)).count, 5)
        let sources = KeyShortcuts.allKeys.flatMap(\.sources)
        XCTAssertEqual(Set(sources).count, sources.count)
        XCTAssertTrue(Set(sources).isDisjoint(with: KeyShortcuts.allKeys.map(\.functionKeyUsage)))
    }

    func testStartMapsAndStopRestoresOtherMappings() {
        keyboard.map = [foreign]
        shortcuts.start()
        XCTAssertTrue(shortcuts.hasEveryKey)
        XCTAssertEqual(Set(keyboard.map), KeyShortcuts.allMappings.union([foreign]))
        XCTAssertEqual(keyboard.hotKeys.count, 5)
        shortcuts.stop()
        XCTAssertEqual(keyboard.map, [foreign])
        XCTAssertTrue(keyboard.hotKeys.isEmpty)
        XCTAssertFalse(shortcuts.hasEveryKey)
    }

    func testStopClearsAMapLeftByACrash() {
        keyboard.map = [foreign] + KeyShortcuts.allMappings
        shortcuts.stop()
        XCTAssertEqual(keyboard.map, [foreign])
    }

    func testKeysGlintCannotActOnStayWithMacOS() {
        wanted = []
        shortcuts.start()
        XCTAssertTrue(shortcuts.hasEveryKey)
        XCTAssertEqual(keyboard.writes, 0)
        wanted = KeyShortcuts.volumeKeys                 // a monitor with volume control arrives
        shortcuts.refresh()
        XCTAssertEqual(keyboard.mappedKeys, Set(KeyShortcuts.volumeKeys.map(\.mediaKey)))
        wanted = []                                      // and is unplugged
        shortcuts.refresh()
        XCTAssertTrue(keyboard.map.isEmpty)
        XCTAssertTrue(keyboard.hotKeys.isEmpty)
    }

    func testARefusedShortcutLeavesItsKeyAlone() {
        keyboard.refused = [Int(NX_KEYTYPE_MUTE)]
        shortcuts.start()
        XCTAssertFalse(shortcuts.hasEveryKey)
        XCTAssertFalse(keyboard.mappedKeys.contains(Int(NX_KEYTYPE_MUTE)))
        XCTAssertEqual(keyboard.mappedKeys.count, 4)
        keyboard.refused = []
        shortcuts.refresh()
        XCTAssertTrue(shortcuts.hasEveryKey)
    }

    func testTheUsersOwnRemapOfAKeyWins() {
        let own = KeyShortcuts.Mapping(source: 0x000C_0000_00E2, destination: 0x0007_0000_0068)
        keyboard.map = [own]
        shortcuts.start()
        XCTAssertTrue(keyboard.map.contains(own))
        XCTAssertEqual(keyboard.map.filter { $0.source == own.source }, [own])
    }

    func testPauseGivesTheKeysBackAndResumeTakesThemAgain() {
        shortcuts.start()
        shortcuts.setPaused(true)
        XCTAssertTrue(keyboard.map.isEmpty)
        XCTAssertTrue(shortcuts.hasEveryKey, "locked is not a fault to report")
        shortcuts.refresh()
        XCTAssertTrue(keyboard.map.isEmpty)
        shortcuts.setPaused(false)
        XCTAssertEqual(Set(keyboard.map), KeyShortcuts.allMappings)
    }

    func testRefreshRepairsTheMapOnlyWhenNeeded() {
        shortcuts.start()
        XCTAssertEqual(keyboard.writes, 1)
        shortcuts.refresh()
        XCTAssertEqual(keyboard.writes, 1)
        keyboard.map = []                                // another app replaced it
        shortcuts.refresh()
        XCTAssertEqual(Set(keyboard.map), KeyShortcuts.allMappings)
        keyboard.keyboards = [1, 2]                      // a second keyboard is plugged in
        shortcuts.refresh()
        XCTAssertEqual(keyboard.writes, 3)
    }

    // MARK: - After Glint dies

    func testTheGuardTakesOutOnlyGlintsEntriesAndRetriesUntilTheyAreGone() {
        var map = [foreign] + KeyShortcuts.allMappings
        var writes = 0
        let stubborn = KeyShortcuts.KeyMap(read: { map }, write: { writes += 1; if writes == 3 { map = $0 } }, keyboards: { [1] })
        KeyMapGuard.giveKeysBack(keyMap: stubborn, pause: {})
        XCTAssertEqual(map, [foreign])
        XCTAssertEqual(writes, 3)
    }

    func testTheGuardWaitsForTheProcessAndOnlyRunsWhenAsked() throws {
        XCTAssertFalse(KeyMapGuard.runIfRequested(["Glint"]))
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["1"]
        let started = Date()
        try sleeper.run()
        KeyMapGuard.waitForExit(of: sleeper.processIdentifier)
        XCTAssertGreaterThan(Date().timeIntervalSince(started), 0.8)
        KeyMapGuard.waitForExit(of: sleeper.processIdentifier) // already gone: returns at once
    }

    // MARK: - The real shortcuts' press handling

    @MainActor
    func testAHeldKeyRepeatsUntilReleasedAndMuteDoesNot() {
        let hotKeys = MediaHotKeys()
        var presses: [Int] = []
        hotKeys.onPress = { presses.append($0) }
        hotKeys.handle(mediaKey: Int(NX_KEYTYPE_SOUND_UP), pressed: true)
        XCTAssertEqual(presses.count, 1)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: NSEvent.keyRepeatDelay + NSEvent.keyRepeatInterval * 3 + 0.3))
        XCTAssertGreaterThan(presses.count, 1)
        hotKeys.handle(mediaKey: Int(NX_KEYTYPE_SOUND_UP), pressed: false)
        let released = presses.count
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        XCTAssertEqual(presses.count, released)
        hotKeys.handle(mediaKey: Int(NX_KEYTYPE_MUTE), pressed: true)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: NSEvent.keyRepeatDelay + 0.3))
        XCTAssertEqual(presses.count, released + 1)
    }
}
