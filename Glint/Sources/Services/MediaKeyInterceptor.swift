import AppKit
import Carbon.HIToolbox

/// Gets the system media keys (brightness, volume) and routes them to DDC control, by the
/// method `Preferences.keyMethod` names. With `.shortcuts` it needs no permission. With
/// `.control` a filtering event tap consumes the keys it handles, so macOS never reacts to
/// them. With `.listen` the tap only listens; macOS then acts on the keys too, so Glint
/// leaves the Mac's own screen and speakers to it.
final class MediaKeyInterceptor: ObservableObject, @unchecked Sendable {
    static let shared = MediaKeyInterceptor()

    @Published var isActive = false
    /// The running tap can see the keys but not swallow them.
    private(set) var isListening = false

    private var shortcuts: KeyShortcuts?
    private var shortcutTimer: Timer?
    private var awayReasons: Set<String> = []
    private let hotKeys = MediaHotKeys()
    private let shortcutFactory: ShortcutFactory?
    /// Makes the shortcuts for the keys `wanted` returns.
    typealias ShortcutFactory = (_ wanted: @escaping () -> [KeyShortcuts.Key]) -> KeyShortcuts

    fileprivate var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    /// Background queue for DDC operations so we don't block the event tap.
    private let ddcQueue = DispatchQueue(label: "com.blainemiller.Glint.ddc", qos: .userInteractive)

    /// The only events Glint asks for: NX_SYSDEFINED, which carries the brightness and volume
    /// keys. Typed keys are never delivered to it.
    static let eventMask: CGEventMask = 1 << 14

    /// Creates the session event tap for `mask`, passing `userInfo` to the C callback.
    typealias TapFactory = (_ mask: CGEventMask, _ options: CGEventTapOptions, _ userInfo: UnsafeMutableRawPointer) -> CFMachPort?
    /// A macOS permission: whether Glint has it (never prompts), and the request that makes
    /// macOS ask for it and list Glint.
    struct KeyAccess {
        var granted: () -> Bool
        var request: () -> Void
        /// Input Monitoring, for a tap that only listens.
        static var listen: KeyAccess {
            KeyAccess(
                granted: { CGPreflightListenEventAccess() || listeningWorks() },
                request: { _ = CGRequestListenEventAccess() }
            )
        }
        /// The preflight keeps its first answer until a relaunch. A new listening tap knows
        /// better: without the permission macOS creates it switched off.
        private static func listeningWorks() -> Bool {
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                eventsOfInterest: MediaKeyInterceptor.eventMask, callback: { _, _, event, _ in Unmanaged.passUnretained(event) }, userInfo: nil
            ) else { return false }
            defer { CFMachPortInvalidate(tap) }
            CGEvent.tapEnable(tap: tap, enable: true)
            return CGEvent.tapIsEnabled(tap: tap)
        }
        /// Control of the Mac, for a tap that swallows keys.
        static var control: KeyAccess {
            KeyAccess(granted: { CGPreflightPostEventAccess() || AXIsProcessTrusted() }, request: { _ = CGRequestPostEventAccess() })
        }
    }
    /// Switches a tap on or off.
    typealias TapSwitch = (_ tap: CFMachPort, _ enable: Bool) -> Void
    /// Shows the on-screen pill: icon, value, screen.
    typealias OSDPresenter = @MainActor (_ icon: String, _ value: Int, _ screen: NSScreen?) -> Void

    private let preferences: () -> Preferences
    private let displayManager: () -> DisplayManager
    private let tapFactory: TapFactory
    private let tapSwitch: TapSwitch
    private let listenAccess: KeyAccess
    private let controlAccess: KeyAccess
    /// Looks again for a permission the user is still granting in System Settings.
    private var accessTimer: Timer?
    static let accessCheckInterval: TimeInterval = 2
    private let presentOSD: OSDPresenter

    /// The app uses `shared`; tests inject a fake tap, preferences, display manager and OSD
    /// so no real event tap, DDC traffic or on-screen pill is involved.
    init(
        preferences: @escaping () -> Preferences = { Preferences.shared },
        displayManager: @escaping () -> DisplayManager = { DisplayManager.shared },
        tapFactory: @escaping TapFactory = MediaKeyInterceptor.systemTap,
        tapSwitch: @escaping TapSwitch = { CGEvent.tapEnable(tap: $0, enable: $1) },
        listenAccess: KeyAccess = .listen,
        controlAccess: KeyAccess = .control,
        shortcutFactory: ShortcutFactory? = nil,
        presentOSD: @escaping OSDPresenter = { OSDOverlay.shared.show(icon: $0, value: $1, on: $2) }
    ) {
        self.preferences = preferences
        self.displayManager = displayManager
        self.tapFactory = tapFactory
        self.tapSwitch = tapSwitch
        self.listenAccess = listenAccess
        self.controlAccess = controlAccess
        self.shortcutFactory = shortcutFactory
        self.presentOSD = presentOSD
    }

    private static func systemTap(mask: CGEventMask, options: CGEventTapOptions, userInfo: UnsafeMutableRawPointer) -> CFMachPort? {
        CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: options,
            eventsOfInterest: mask,
            callback: mediaKeyCallback,
            userInfo: userInfo
        )
    }

    /// Runs after every DDC job already queued has finished (tests only need it to wait).
    func waitForPendingWork() {
        ddcQueue.sync {}
    }

    /// Installs the tap the preferences call for. Does nothing, and asks macOS for nothing,
    /// while neither key interception is switched on. Without the permission the tap needs,
    /// it waits for it. Creating a swallowing tap without control of the Mac makes macOS warn
    /// about Glint, so that is only asked for in `requestControl()`, when the user says so.
    func start() {
        guard preferences().wantsKeys else { return clearLeftoverShortcuts() }
        guard preferences().keyMethod != .shortcuts else { return startShortcuts() }
        clearLeftoverShortcuts()
        guard eventTap == nil else { return }
        if access.granted() {
            installTap()
        } else {
            if preferences().keyMethod == .listen { listenAccess.request() }
            waitForAccess()
        }
    }

    private var access: KeyAccess { preferences().keyMethod == .listen ? listenAccess : controlAccess }

    // MARK: Shortcuts

    private func makeShortcuts() -> KeyShortcuts {
        let wanted: () -> [KeyShortcuts.Key] = { [weak self] in self?.shortcutKeys() ?? [] }
        if let shortcutFactory { return shortcutFactory(wanted) }
        hotKeys.onPress = { [weak self] in self?.handleShortcut($0) }
        if preferences().keyMethod == .shortcuts && preferences().wantsKeys { KeyMapGuard.start() }
        return KeyShortcuts(keyMap: .system, hotKeys: hotKeys.hotKeys, wanted: wanted)
    }

    private func startShortcuts() {
        guard shortcuts == nil else { return }
        let shortcuts = makeShortcuts()
        self.shortcuts = shortcuts
        shortcuts.setPaused(!awayReasons.isEmpty)
        shortcuts.start()
        isActive = shortcuts.hasEveryKey
        // Monitors and keyboards come and go, and other apps replace the key map.
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.refreshShortcuts() }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        shortcutTimer = timer
    }

    /// A crashed Glint leaves its key map behind; without this the keys would stay dead.
    private func clearLeftoverShortcuts() {
        if shortcuts == nil { makeShortcuts().stop() }
    }

    func refreshShortcuts() {
        guard let shortcuts else { return }
        shortcuts.refresh()
        if isActive != shortcuts.hasEveryKey { isActive = shortcuts.hasEveryKey }
    }

    /// Locked, screen saver or another user's session: the keys go back to macOS.
    /// They can overlap (the screen saver ends on the lock screen), so each reason counts.
    func setAway(_ away: Bool, because reason: String) {
        if away { awayReasons.insert(reason) } else { awayReasons.remove(reason) }
        shortcuts?.setPaused(!awayReasons.isEmpty)
    }

    /// The keys Glint would handle right now. The rest keep working as macOS has them.
    private func shortcutKeys() -> [KeyShortcuts.Key] {
        KeyShortcuts.allKeys.filter { action(for: MediaKey(keyCode: $0.mediaKey, isDown: true)) != .passThrough }
    }

    func handleShortcut(_ mediaKey: Int) {
        perform(action(for: MediaKey(keyCode: mediaKey, isDown: true)), macOSActsToo: false)
    }

    private func action(for key: MediaKey) -> Action {
        Self.action(
            for: key,
            prefs: preferences(),
            ddcBrightnessAvailable: displayManager().ddcBrightnessAvailable,
            ddcVolumeAvailable: displayManager().ddcVolumeAvailable
        )
    }

    // MARK: Event tap

    /// The user chose to give Glint control of the Mac: has macOS list Glint for it.
    func requestControl() {
        controlAccess.request()
    }

    private func waitForAccess() {
        accessTimer?.invalidate()
        let timer = Timer(timeInterval: Self.accessCheckInterval, repeats: true) { [weak self] _ in self?.checkAccess() }
        RunLoop.main.add(timer, forMode: .common)
        accessTimer = timer
    }

    /// Installs the tap once the permission has arrived, so no relaunch is needed.
    func checkAccess() {
        guard accessTimer != nil else { return }
        guard access.granted() else { return }
        accessTimer?.invalidate()
        accessTimer = nil
        if eventTap == nil { installTap() }
    }

    private func installTap() {
        let listenOnly = preferences().keyMethod == .listen
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = tapFactory(Self.eventMask, listenOnly ? .listenOnly : .defaultTap, selfPtr) else {
            print("[Glint] Failed to create event tap. Grant Glint access in Privacy & Security.")
            isActive = false
            return
        }

        isListening = listenOnly
        eventTap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
        tapSwitch(tap, true)
        isActive = true
    }

    /// macOS switches a tap off when its callback is too slow (or on user input); turn it
    /// back on so the keys keep working.
    fileprivate func reenableTap() {
        if let tap = eventTap { tapSwitch(tap, true) }
    }

    func stop() {
        shortcutTimer?.invalidate()
        shortcutTimer = nil
        if let shortcuts {
            shortcuts.stop()
            if shortcutFactory == nil { KeyMapGuard.giveKeysBack(keyMap: .system, attempts: 3) }
        }
        shortcuts = nil
        accessTimer?.invalidate()
        accessTimer = nil
        if let tap = eventTap {
            tapSwitch(tap, false)
            if let source = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
            }
            // A switched-off tap still counts as holding the access; give it back.
            CFMachPortInvalidate(tap)
        }
        eventTap = nil
        runLoopSource = nil
        isListening = false
        isActive = false
    }

    /// Called from the C callback. Returns immediately — DDC work is dispatched async.
    func handleMediaKey(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> CGEvent? {
        guard type == CGEventType(rawValue: 14)! else { return event }

        let nsEvent = NSEvent(cgEvent: event)
        guard let nsEvent = nsEvent,
              nsEvent.subtype.rawValue == 8 else {
            return event
        }

        let action = action(for: MediaKey(data1: nsEvent.data1))

        guard action != .passThrough else { return event }
        perform(action, macOSActsToo: isListening)
        return isListening ? event : nil // Consumed unless Glint may only listen
    }

    /// Carries out an action off the event-tap thread. `macOSActsToo`: the key also reached
    /// macOS, which steps the Mac's own screen/speakers and shows its own indicator.
    private func perform(_ action: Action, macOSActsToo: Bool) {
        switch action {
        case .passThrough:
            return
        case .brightness(let step):
            ddcQueue.async {
                let dm = self.displayManager()
                dm.adjustBrightness(by: step, macOSActsToo: macOSActsToo)
                // Pointer on the Mac's own screen: macOS already shows the level.
                if macOSActsToo, let id = dm.displayUnderCursor(), dm.isBuiltIn(id) { return }
                self.showOSD(.brightness)
            }
        case .volume(let step):
            ddcQueue.async {
                let dm = self.displayManager()
                dm.adjustVolume(by: step, macOSActsToo: macOSActsToo)
                if macOSActsToo && !dm.isAudioOutputDisplayBased() { return }
                self.showOSD(.volume)
            }
        case .toggleMute:
            ddcQueue.async {
                let dm = self.displayManager()
                // Let macOS flip its own mute first; the monitors then follow it.
                if macOSActsToo { Thread.sleep(forTimeInterval: Self.systemMuteSettleTime) }
                let muted = dm.toggleMute(macOSActsToo: macOSActsToo)
                if macOSActsToo && !dm.isAudioOutputDisplayBased() { return }
                self.showMuteOSD(muted: muted)
            }
        }
    }

    /// How long macOS gets to apply its own mute before Glint reads it.
    static let systemMuteSettleTime: TimeInterval = 0.15

    #if DEBUG
    /// UI-test mode: routes a decoded key exactly as the event tap would (XCUITest
    /// cannot synthesize NX_SYSDEFINED events).
    func simulate(_ key: MediaKey) {
        perform(action(for: key), macOSActsToo: false)
    }
    #endif

    /// What Glint does with a decoded media key. Anything but `.passThrough` consumes the
    /// event (unless Glint only listens), so macOS never sees it — getting this wrong kills the user's keys.
    enum Action: Equatable {
        case passThrough
        case brightness(Int)
        case volume(Int)
        case toggleMute
    }

    /// Decides whether to consume a media key and what to do with it. The DDC availability
    /// flags are autoclosures so they are only evaluated when the "always intercept"
    /// preference doesn't already decide.
    static func action(
        for key: MediaKey,
        prefs: Preferences,
        ddcBrightnessAvailable: @autoclosure () -> Bool,
        ddcVolumeAvailable: @autoclosure () -> Bool
    ) -> Action {
        guard key.isDown else { return .passThrough }

        switch key.keyCode {
        case Int(NX_KEYTYPE_BRIGHTNESS_UP), Int(NX_KEYTYPE_BRIGHTNESS_DOWN):
            guard prefs.interceptBrightness,
                  prefs.alwaysInterceptBrightness || ddcBrightnessAvailable() else { return .passThrough }
            return .brightness(key.keyCode == Int(NX_KEYTYPE_BRIGHTNESS_UP) ? 1 : -1)

        case Int(NX_KEYTYPE_SOUND_UP), Int(NX_KEYTYPE_SOUND_DOWN), Int(NX_KEYTYPE_MUTE):
            guard prefs.interceptVolume,
                  prefs.alwaysInterceptVolume || ddcVolumeAvailable() else { return .passThrough }
            switch key.keyCode {
            case Int(NX_KEYTYPE_SOUND_UP): return .volume(1)
            case Int(NX_KEYTYPE_SOUND_DOWN): return .volume(-1)
            default: return .toggleMute
            }

        default:
            return .passThrough
        }
    }

    // MARK: - OSD

    private enum OSDType { case brightness, volume }

    private func showOSD(_ type: OSDType) {
        let dm = displayManager()
        let cursorDisplayID = dm.displayUnderCursor()
        let cursorScreen = dm.screenUnderCursor()

        let percent: Int
        let icon: String
        switch type {
        case .brightness:
            icon = "sun.max.fill"
            if let cursorID = cursorDisplayID,
               let p = dm.brightnessPercent(for: cursorID) {
                percent = p
            } else {
                percent = dm.displays.first?.brightnessPercent ?? 0
            }
        case .volume:
            icon = "speaker.wave.2.fill"
            percent = dm.currentVolumePercent()
        }
        let present = presentOSD
        Task { @MainActor in
            present(icon, percent, cursorScreen)
        }
    }

    private func showMuteOSD(muted: Bool) {
        let dm = displayManager()
        let cursorScreen = dm.screenUnderCursor()
        let icon = muted ? "speaker.slash.fill" : "speaker.wave.2.fill"
        let percent = muted ? 0 : dm.currentVolumePercent()
        let present = presentOSD
        Task { @MainActor in
            present(icon, percent, cursorScreen)
        }
    }
}

// MARK: - C Callback

func mediaKeyCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let userInfo = userInfo {
            let interceptor = Unmanaged<MediaKeyInterceptor>.fromOpaque(userInfo).takeUnretainedValue()
            DispatchQueue.main.async { interceptor.reenableTap() }
        }
        return Unmanaged.passRetained(event)
    }

    guard let userInfo = userInfo else {
        return Unmanaged.passRetained(event)
    }

    let interceptor = Unmanaged<MediaKeyInterceptor>.fromOpaque(userInfo).takeUnretainedValue()
    let result = interceptor.handleMediaKey(proxy: proxy, type: type, event: event)

    if let result = result {
        return Unmanaged.passRetained(result)
    }
    return nil
}

// MARK: - Media key decoding

/// An NX_SYSDEFINED (subtype 8, "aux control button") event's payload, decoded from
/// NSEvent.data1: the NX_KEYTYPE in the high 16 bits, key state in bits 8–15
/// (0x0A = down, 0x0B = up).
struct MediaKey: Equatable {
    let keyCode: Int
    let isDown: Bool

    init(keyCode: Int, isDown: Bool) {
        self.keyCode = keyCode
        self.isDown = isDown
    }

    init(data1: Int) {
        keyCode = Int((data1 & 0xFFFF_0000) >> 16)
        let keyFlags = data1 & 0x0000_FFFF
        let keyState = (keyFlags & 0xFF00) >> 8
        isDown = keyState == 0x0A
    }
}
