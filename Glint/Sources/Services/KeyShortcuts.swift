import AppKit
import Carbon.HIToolbox

/// Gets the brightness and volume keys without any macOS permission.
///
/// An event tap needs Input Monitoring, or control of the whole Mac if it swallows keys. This
/// asks for neither: it has macOS turn each key into a spare function key (F16–F20, Apple TN2450)
/// and registers that function key as an ordinary global shortcut. macOS never sees the original
/// key, so nothing reacts twice.
///
/// The key map belongs to the system, not to Glint: it outlives the process until a restart. So
/// it is set only while Glint can act on the keys, taken back on quit, lock and screen saver
/// (where shortcuts don't fire), and `KeyMapGuard` takes it back if Glint dies any other way.
final class KeyShortcuts {
    /// One key: every code keyboards send for it, and the function key standing in for it.
    struct Key: Equatable {
        let mediaKey: Int
        let sources: [UInt64]
        let functionKeyUsage: UInt64
        let functionKeyCode: UInt32
    }

    struct Mapping: Hashable {
        let source: UInt64
        let destination: UInt64
    }

    // HID usage page << 32 | usage. Pages: 0x07 keyboard, 0x0C consumer, 0xFF01 and 0x00FF Apple.
    static let brightnessKeys = [
        Key(mediaKey: Int(NX_KEYTYPE_BRIGHTNESS_DOWN), sources: [0xFF01_0000_0021, 0x00FF_0000_0005, 0x000C_0000_0070],
            functionKeyUsage: 0x0007_0000_006B, functionKeyCode: UInt32(kVK_F16)),
        Key(mediaKey: Int(NX_KEYTYPE_BRIGHTNESS_UP), sources: [0xFF01_0000_0020, 0x00FF_0000_0004, 0x000C_0000_006F],
            functionKeyUsage: 0x0007_0000_006C, functionKeyCode: UInt32(kVK_F17)),
    ]
    static let volumeKeys = [
        Key(mediaKey: Int(NX_KEYTYPE_MUTE), sources: [0x000C_0000_00E2, 0x0007_0000_007F],
            functionKeyUsage: 0x0007_0000_006D, functionKeyCode: UInt32(kVK_F18)),
        Key(mediaKey: Int(NX_KEYTYPE_SOUND_DOWN), sources: [0x000C_0000_00EA, 0x0007_0000_0081],
            functionKeyUsage: 0x0007_0000_006E, functionKeyCode: UInt32(kVK_F19)),
        Key(mediaKey: Int(NX_KEYTYPE_SOUND_UP), sources: [0x000C_0000_00E9, 0x0007_0000_0080],
            functionKeyUsage: 0x0007_0000_006F, functionKeyCode: UInt32(kVK_F20)),
    ]
    static let allKeys = brightnessKeys + volumeKeys
    static let allMappings = Set(allKeys.flatMap(mappings))

    static func mappings(for key: Key) -> [Mapping] {
        key.sources.map { Mapping(source: $0, destination: key.functionKeyUsage) }
    }

    /// The system-wide key map. Injected so tests never change the real keyboard.
    struct KeyMap: @unchecked Sendable {
        var read: () -> [Mapping]
        var write: ([Mapping]) -> Void
        /// Identifies the connected keyboards: a new one doesn't get an existing map.
        var keyboards: () -> Set<UInt64>
    }

    /// Global shortcuts. `register` returns false when macOS refuses the key.
    struct HotKeys {
        var register: (Key) -> Bool
        var unregister: (Key) -> Void
    }

    private let keyMap: KeyMap
    private let hotKeys: HotKeys
    /// The keys Glint can act on right now; asked again on every refresh.
    private let wanted: () -> [Key]
    private var registered: [Key] = []
    private var keyboards: Set<UInt64> = []
    private(set) var isRunning = false
    private(set) var isPaused = false

    init(keyMap: KeyMap, hotKeys: HotKeys, wanted: @escaping () -> [Key]) {
        self.keyMap = keyMap
        self.hotKeys = hotKeys
        self.wanted = wanted
    }

    func start() {
        isRunning = true
        refresh()
    }

    func stop() {
        isRunning = false
        apply([])
    }

    /// Locked or in the screen saver: shortcuts don't fire there, so macOS gets its keys back.
    func setPaused(_ paused: Bool) {
        isPaused = paused
        if isRunning { refresh() }
    }

    /// False when macOS refused one of the shortcuts Glint wants.
    var hasEveryKey: Bool {
        guard isRunning, !isPaused else { return isRunning }
        return wanted().allSatisfy(registered.contains)
    }

    /// Brings the shortcuts and the key map in line with what Glint can act on, and repairs the
    /// map after a new keyboard or another app replaced it.
    func refresh() {
        guard isRunning else { return }
        apply(isPaused ? [] : wanted())
    }

    private func apply(_ keys: [Key]) {
        // Shortcut first, map second, and the reverse on the way out: a key must never be
        // turned into a function key nobody handles.
        for key in keys where !registered.contains(key) && hotKeys.register(key) { registered.append(key) }
        let active = keys.filter(registered.contains)

        let current = keyMap.read()
        let others = current.filter { !Self.allMappings.contains($0) }
        let taken = Set(others.map(\.source)) // the user's own remap of a key wins
        let ours = active.flatMap(Self.mappings).filter { !taken.contains($0.source) }
        let connected = keyMap.keyboards()
        if Set(current) != Set(others + ours) || (!ours.isEmpty && connected != keyboards) {
            keyMap.write(others + ours)
        }
        keyboards = connected

        for key in registered where !active.contains(key) { hotKeys.unregister(key) }
        registered = active
    }
}

// MARK: - The real key map

extension KeyShortcuts.KeyMap {
    private static let sourceKey = "HIDKeyboardModifierMappingSrc"
    private static let destinationKey = "HIDKeyboardModifierMappingDst"

    static let system = Self(
        read: {
            ((GlintCopyKeyMap() as? [[String: Any]]) ?? []).compactMap { entry in
                guard let source = (entry[sourceKey] as? NSNumber)?.uint64Value,
                      let destination = (entry[destinationKey] as? NSNumber)?.uint64Value else { return nil }
                return .init(source: source, destination: destination)
            }
        },
        write: { mappings in
            let map = mappings.map { [sourceKey: NSNumber(value: $0.source), destinationKey: NSNumber(value: $0.destination)] }
            if !GlintSetKeyMap(map as CFArray) { print("[Glint] macOS refused the key map.") }
        },
        keyboards: { Set(((GlintCopyKeyboardIDs() as? [NSNumber]) ?? []).map(\.uint64Value)) }
    )
}

// MARK: - Giving the keys back when Glint dies

/// A second, idle copy of Glint's program that waits for Glint to end, however it ends (quit,
/// crash, force-quit), and then removes Glint's entries from the key map. Without it the
/// brightness and volume keys would do nothing until a restart.
enum KeyMapGuard {
    static let argument = "--give-keys-back-after"
    nonisolated(unsafe) private static var process: Process?

    /// Starts the guard for this process, once.
    static func start() {
        guard process?.isRunning != true, let program = Bundle.main.executableURL else { return }
        let guardProcess = Process()
        guardProcess.executableURL = program
        guardProcess.arguments = [argument, String(getpid())]
        guardProcess.standardInput = FileHandle.nullDevice
        do { try guardProcess.run(); process = guardProcess } catch { print("[Glint] No key map guard: \(error)") }
    }

    /// In the guard's own process: waits, gives the keys back and returns true.
    static func runIfRequested(_ arguments: [String] = CommandLine.arguments) -> Bool {
        guard let index = arguments.firstIndex(of: argument) else { return false }
        guard index + 1 < arguments.count, let glint = pid_t(arguments[index + 1]) else { return true }
        // Whatever ends Glint may be sent to the guard as well; it has to outlive it.
        for number in [SIGTERM, SIGINT, SIGHUP] { signal(number, SIG_IGN) }
        waitForExit(of: glint)
        giveKeysBack(keyMap: .system)
        return true
    }

    static func waitForExit(of pid: pid_t) {
        let queue = kqueue()
        guard queue >= 0 else { return }
        defer { close(queue) }
        var change = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT),
                            fflags: NOTE_EXIT, data: 0, udata: nil)
        guard kevent(queue, &change, 1, nil, 0, nil) == 0 else { return } // already gone
        var event = kevent()
        while kevent(queue, nil, 0, &event, 1, nil) < 0 && errno == EINTR {}
    }

    /// Checks its work: a map that stays behind means dead keys.
    static func giveKeysBack(keyMap: KeyShortcuts.KeyMap, attempts: Int = 5, pause: () -> Void = { usleep(200_000) }) {
        for _ in 0..<attempts {
            KeyShortcuts(keyMap: keyMap, hotKeys: .init(register: { _ in false }, unregister: { _ in }), wanted: { [] }).stop()
            if KeyShortcuts.allMappings.isDisjoint(with: keyMap.read()) { return }
            pause()
        }
    }
}

// MARK: - The real shortcuts

/// Carbon global shortcuts for the stand-in function keys, with key repeat (which Carbon
/// shortcuts don't have). Used on the main thread only.
final class MediaHotKeys: @unchecked Sendable {
    /// Called on the main thread for each press and repeat, with the NX_KEYTYPE.
    var onPress: (Int) -> Void = { _ in }

    private static let signature: OSType = 0x474C_4E54 // "GLNT"
    /// The keys work with any modifier held, as they do in macOS.
    private static let modifierSets: [UInt32] = {
        let flags = [cmdKey, shiftKey, optionKey, controlKey].map(UInt32.init)
        return (0..<16).map { bits in flags.enumerated().reduce(0) { bits & (1 << $1.offset) == 0 ? $0 : $0 | $1.element } }
    }()

    private var handler: EventHandlerRef?
    private var refs: [Int: [EventHotKeyRef]] = [:]
    private var repeatTimer: Timer?

    var hotKeys: KeyShortcuts.HotKeys {
        .init(register: { [self] in register($0) }, unregister: { [self] in unregister($0) })
    }

    private func register(_ key: KeyShortcuts.Key) -> Bool {
        installHandler()
        var made: [EventHotKeyRef] = []
        for (index, modifiers) in Self.modifierSets.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(key.mediaKey << 8 | index))
            let status = RegisterEventHotKey(key.functionKeyCode, modifiers, id, GetEventDispatcherTarget(), 0, &ref)
            if status == noErr, let ref { made.append(ref) } else if modifiers == 0 { return false }
        }
        refs[key.mediaKey] = made
        return true
    }

    private func unregister(_ key: KeyShortcuts.Key) {
        repeatTimer?.invalidate()
        refs.removeValue(forKey: key.mediaKey)?.forEach { UnregisterEventHotKey($0) }
    }

    private func installHandler() {
        guard handler == nil else { return }
        let types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, userInfo in
            guard let event, let userInfo else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard id.signature == MediaHotKeys.signature else { return OSStatus(eventNotHandledErr) }
            Unmanaged<MediaHotKeys>.fromOpaque(userInfo).takeUnretainedValue()
                .handle(mediaKey: Int(id.id >> 8), pressed: GetEventKind(event) == UInt32(kEventHotKeyPressed))
            return noErr
        }, types.count, types, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func handle(mediaKey: Int, pressed: Bool) {
        repeatTimer?.invalidate()
        repeatTimer = nil
        guard pressed else { return }
        onPress(mediaKey)
        guard mediaKey != Int(NX_KEYTYPE_MUTE) else { return }
        let timer = Timer(fire: Date(timeIntervalSinceNow: NSEvent.keyRepeatDelay), interval: max(NSEvent.keyRepeatInterval, 0.03),
                          repeats: true) { [weak self] _ in self?.onPress(mediaKey) }
        RunLoop.main.add(timer, forMode: .common)
        repeatTimer = timer
    }
}
