import AppKit
import Combine
import CoreAudio

// DisplayServices — resolved at runtime via dlopen/dlsym for resilience.
// If Apple removes or renames this private framework, the app still launches
// and falls back to IOKit brightness APIs.
private enum DisplayServicesAPI {
    typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32

    nonisolated(unsafe) private static let handle: UnsafeMutableRawPointer? = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY
    )

    static let setBrightness: SetBrightnessFn? = {
        guard let h = handle, let sym = dlsym(h, "DisplayServicesSetBrightness") else { return nil }
        return unsafeBitCast(sym, to: SetBrightnessFn.self)
    }()

    static let getBrightness: GetBrightnessFn? = {
        guard let h = handle, let sym = dlsym(h, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(sym, to: GetBrightnessFn.self)
    }()
}

struct ExternalDisplay: Identifiable, Hashable {
    let id: CGDirectDisplayID
    let name: String
    let vendorNumber: UInt32
    let modelNumber: UInt32
    /// EDID serial number (0 when the monitor doesn't report one).
    var serialNumber: UInt32 = 0
    var brightness: UInt16?
    var maxBrightness: UInt16?
    var volume: UInt16?
    var maxVolume: UInt16?
    var ddcBrightnessAvailable = false
    var ddcVolumeAvailable = false

    var brightnessPercent: Int {
        guard let b = brightness, let m = maxBrightness, m > 0 else { return 0 }
        return Int(round(Double(b) / Double(m) * 100))
    }

    var volumePercent: Int {
        guard let v = volume, let m = maxVolume, m > 0 else { return 0 }
        return Int(round(Double(v) / Double(m) * 100))
    }

    /// Stable identity of the physical monitor across reconnects and relaunches
    /// (a CGDirectDisplayID can change). Used as the key for per-display state kept in
    /// Preferences, such as the volume to restore on unmute.
    var identityKey: String {
        "\(vendorNumber)-\(modelNumber)-\(serialNumber)"
    }
}

// MARK: - Seams

/// CoreAudio default-output access, behind a protocol so routing logic is testable.
protocol SystemAudio: AnyObject {
    func defaultOutputDevice() -> AudioDeviceID?
    func deviceName(of device: AudioDeviceID) -> String?
    /// kAudioDevicePropertyTransportType, nil when the query fails.
    func transportType(of device: AudioDeviceID) -> UInt32?
    func volume(of device: AudioDeviceID) -> Float?
    func setVolume(_ volume: Float, on device: AudioDeviceID)
    func isMuted(_ device: AudioDeviceID) -> Bool?
    func setMuted(_ muted: Bool, on device: AudioDeviceID)
}

/// Window-server / IOKit facts about the connected displays and the built-in panel.
protocol DisplayEnvironment: AnyObject {
    /// Active non-built-in displays with id, name, vendor and model filled in (no DDC state).
    func externalDisplays() -> [ExternalDisplay]
    func isBuiltIn(_ displayID: CGDirectDisplayID) -> Bool
    func builtInDisplayID() -> CGDirectDisplayID?
    /// Built-in panel brightness 0–1, nil when there is no built-in display or it can't be read.
    func builtInBrightness() -> Float?
    func setBuiltInBrightness(_ brightness: Float)
    func displayUnderCursor() -> CGDirectDisplayID?
}

final class DisplayManager: ObservableObject, @unchecked Sendable {
    static let shared: DisplayManager = {
        #if DEBUG
        if UITestMode.isActive { return UITestMode.makeDisplayManager() }
        #endif
        let manager = DisplayManager(
            preferences: .shared,
            ddc: .shared,
            audio: CoreAudioSystemAudio(),
            environment: SystemDisplayEnvironment()
        )
        manager.refresh()
        manager.startMonitoring()
        return manager
    }()

    /// Published by hand rather than with @Published: media keys update this on the
    /// DDC queue, and @Published would fire objectWillChange on that background thread
    /// *before* the new value lands, so SwiftUI could re-render the menu from the old
    /// value and never hear about the new one (a key press, e.g. unmute, left the
    /// popover showing a stale percentage). The change is announced on the main thread
    /// once it has been stored.
    var displays: [ExternalDisplay] = [] {
        didSet { announceChange() }
    }

    private func announceChange() {
        if Thread.isMainThread {
            objectWillChange.send()
        } else {
            DispatchQueue.main.async { [weak self] in self?.objectWillChange.send() }
        }
    }

    private let ddc: DDCService
    private let preferences: Preferences
    private let audio: SystemAudio
    private let environment: DisplayEnvironment

    /// Tracks whether we've synced on first keystroke
    private var brightnessSynced = false
    private var volumeSynced = false

    /// Whether any external display supports DDC brightness control.
    var ddcBrightnessAvailable: Bool {
        displays.contains { $0.ddcBrightnessAvailable }
    }

    /// Whether any external display supports DDC volume control.
    var ddcVolumeAvailable: Bool {
        displays.contains { $0.ddcVolumeAvailable }
    }

    /// The app uses `shared`; tests inject fakes. Does not refresh or start monitoring.
    init(preferences: Preferences, ddc: DDCService, audio: SystemAudio, environment: DisplayEnvironment) {
        self.preferences = preferences
        self.ddc = ddc
        self.audio = audio
        self.environment = environment
    }

    func refresh() {
        let log = DebugLogger.shared
        // Displays may have moved to a different physical port — re-discover which port answers.
        ddc.invalidateServiceCache()

        var externals: [ExternalDisplay] = []

        for var display in environment.externalDisplays() {
            let id = display.id
            let name = display.name

            // DDC reads — DDCService handles retries with exponential backoff internally.
            let brightness = ddc.read(vcp: .brightness, from: id)
            if let brightness = brightness {
                display.brightness = brightness.currentValue
                display.maxBrightness = brightness.maxValue > 0 ? brightness.maxValue : 100
                display.ddcBrightnessAvailable = true
            }

            let volume = ddc.read(vcp: .volume, from: id)
            if let volume = volume {
                display.volume = volume.currentValue
                display.maxVolume = volume.maxValue > 0 ? volume.maxValue : 100
                display.ddcVolumeAvailable = true
            } else if preferences.writeOnlyVolume {
                // Write-only mode: assume 50% volume and track in memory
                display.volume = 50
                display.maxVolume = 100
                display.ddcVolumeAvailable = true
                log.log("DISPLAYS: write-only volume mode — initializing \(name) at 50/100")
            }

            externals.append(display)
        }

        displays = externals
        log.log("DISPLAYS: found \(externals.count) external(s): \(externals.map { "\($0.name) (id=\($0.id), brightness=\($0.brightness ?? 0)/\($0.maxBrightness ?? 0), volume=\($0.volume ?? 0)/\($0.maxVolume ?? 0))" })")
    }

    // MARK: - Cursor Display Detection

    /// Returns the CGDirectDisplayID of the display the mouse cursor is currently on.
    func displayUnderCursor() -> CGDirectDisplayID? {
        environment.displayUnderCursor()
    }

    /// Returns the NSScreen the mouse cursor is currently on.
    func screenUnderCursor() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouseLocation) }
    }

    func isBuiltIn(_ displayID: CGDirectDisplayID) -> Bool {
        environment.isBuiltIn(displayID)
    }

    /// Returns brightness percent for any display (built-in or external).
    func brightnessPercent(for displayID: CGDirectDisplayID) -> Int? {
        if environment.isBuiltIn(displayID) {
            guard let b = environment.builtInBrightness() else { return nil }
            return Int(round(b * 100))
        }
        return displays.first(where: { $0.id == displayID })?.brightnessPercent
    }

    /// Returns the current volume percent based on the audio output.
    /// Uses DDC volume if audio is routed to HDMI/DP, system volume otherwise.
    func currentVolumePercent() -> Int {
        if isAudioOutputDisplayBased() {
            // Audio going to a monitor — use DDC volume from first external display
            return displays.first?.volumePercent ?? 0
        } else {
            return Int(round(getSystemVolume() * 100))
        }
    }

    /// Returns true if the default audio output is a monitor (HDMI/DisplayPort/USB).
    /// Checks transport type for HDMI, DisplayPort, and USB connections, then also
    /// matches the audio device name against connected display names to catch any
    /// edge cases where the transport type doesn't clearly indicate a monitor.
    func isAudioOutputDisplayBased() -> Bool {
        let log = DebugLogger.shared
        guard let device = audio.defaultOutputDevice() else {
            log.log("AUDIO: No default output device")
            return false
        }

        let deviceName = audio.deviceName(of: device)
        let transportType = audio.transportType(of: device)
        if let transportType {
            log.log("AUDIO: device=\"\(deviceName ?? "unknown")\" transport=\(Self.transportTypeName(transportType)) (0x\(String(transportType, radix: 16)))")
        } else {
            log.log("AUDIO: device=\"\(deviceName ?? "unknown")\" transport=unknown (query failed)")
        }

        let displayNames = displays.map { $0.name }
        let result = Self.isDisplayAudio(transportType: transportType) {
            guard let audioName = deviceName else { return false }
            log.log("AUDIO: matching audio=\"\(audioName.lowercased())\" against displays=\(displayNames)")
            return Self.audioNameMatchesDisplay(audioName: audioName, displayNames: displayNames)
        }
        log.log("AUDIO: -> display-based = \(result)")
        return result
    }

    /// HDMI / DisplayPort output is always a monitor. Anything else — USB (a monitor via a
    /// USB-C hub, or a USB headset/DAC), an unknown transport, or a failed query — counts
    /// only when the audio device's name matches a connected display.
    static func isDisplayAudio(transportType: UInt32?, nameMatchesDisplay: () -> Bool) -> Bool {
        if let transportType,
           transportType == kAudioDeviceTransportTypeHDMI
            || transportType == kAudioDeviceTransportTypeDisplayPort {
            return true
        }
        return nameMatchesDisplay()
    }

    /// Returns true if the audio device name matches any connected external display name.
    /// Uses word-level partial matching to handle cases where names partially overlap
    /// (e.g., audio "LG HDR 4K" matching display "LG HDR 4K (2)").
    static func audioNameMatchesDisplay(audioName rawAudioName: String, displayNames: [String]) -> Bool {
        let audioName = rawAudioName.lowercased()
        return displayNames.contains { name in
            let displayName = name.lowercased()
            // Full containment match
            if audioName.contains(displayName) || displayName.contains(audioName) {
                return true
            }
            // Partial word match — check if significant words overlap
            let audioWords = Set(audioName.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
            let displayWords = Set(displayName.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
            let common = audioWords.intersection(displayWords)
            return common.count >= 2 || (!audioWords.isEmpty && common == audioWords) || (!displayWords.isEmpty && common == displayWords)
        }
    }

    private static func transportTypeName(_ type: UInt32) -> String {
        switch type {
        case kAudioDeviceTransportTypeBuiltIn: return "BuiltIn"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeHDMI: return "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
        case kAudioDeviceTransportTypeBluetooth: return "Bluetooth"
        case kAudioDeviceTransportTypeBluetoothLE: return "BluetoothLE"
        case kAudioDeviceTransportTypeThunderbolt: return "Thunderbolt"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        case kAudioDeviceTransportTypeVirtual: return "Virtual"
        default: return "Other"
        }
    }

    // MARK: - Brightness

    /// `macOSActsToo`: the key wasn't swallowed, so macOS steps the built-in panel itself.
    func adjustBrightness(by step: Int, macOSActsToo: Bool = false) {
        let syncMode = preferences.syncWithBuiltIn
        let cursorDisplayID = displayUnderCursor()

        if syncMode {
            // On first keystroke, sync ALL displays to the cursor display's brightness
            if !brightnessSynced {
                if let cursorID = cursorDisplayID {
                    syncAllBrightnesses(to: cursorID)
                }
                brightnessSynced = true
            }

            // Adjust ALL external displays via DDC
            for i in displays.indices {
                let delta = Self.stepToAbsolute(step, max: displays[i].maxBrightness ?? 100, percent: preferences.brightnessStep)
                if let result = ddc.adjust(vcp: .brightness, by: delta, on: displays[i].id) {
                    displays[i].brightness = result.currentValue
                    displays[i].maxBrightness = result.maxValue
                }
            }

            // Also adjust built-in display
            if hasBuiltInDisplay() && !macOSActsToo {
                adjustBuiltInBrightness(by: step)
            }
        } else {
            // Only adjust the display the cursor is on
            guard let cursorID = cursorDisplayID else { return }

            if environment.isBuiltIn(cursorID) {
                if !macOSActsToo { adjustBuiltInBrightness(by: step) }
            } else if let i = displays.firstIndex(where: { $0.id == cursorID }) {
                let delta = Self.stepToAbsolute(step, max: displays[i].maxBrightness ?? 100, percent: preferences.brightnessStep)
                if let result = ddc.adjust(vcp: .brightness, by: delta, on: cursorID) {
                    displays[i].brightness = result.currentValue
                    displays[i].maxBrightness = result.maxValue
                }
            }
        }
    }

    func setBrightness(_ percent: Int, for displayID: CGDirectDisplayID) {
        guard let idx = displays.firstIndex(where: { $0.id == displayID }),
              let maxVal = displays[idx].maxBrightness else { return }
        let value = UInt16(Double(maxVal) * Double(percent) / 100.0)
        if ddc.write(vcp: .brightness, value: value, to: displayID) {
            displays[idx].brightness = value
            // Keep the adjust() cache in step, or a key press within the TTL would step
            // from the stale pre-slider value and jump the brightness back.
            ddc.updateCache(vcp: .brightness, displayID: displayID, newValue: value, maxValue: maxVal)
        }
    }

    /// Sets brightness on ALL displays (externals + built-in) to the same percentage.
    func setBrightnessForAll(_ percent: Int) {
        for display in displays {
            setBrightness(percent, for: display.id)
        }
        if hasBuiltInDisplay() {
            environment.setBuiltInBrightness(Float(percent) / 100.0)
        }
    }

    // MARK: - Volume

    /// `macOSActsToo`: the key wasn't swallowed, so macOS steps the system output itself.
    func adjustVolume(by step: Int, macOSActsToo: Bool = false) {
        let syncMode = preferences.syncWithBuiltIn
        let displayAudio = isAudioOutputDisplayBased()

        if syncMode {
            // On first keystroke, sync externals to system volume
            if !volumeSynced && hasBuiltInDisplay() {
                syncVolumeToSystem()
                volumeSynced = true
            }

            // Adjust both DDC and system volume
            for i in displays.indices {
                adjustDisplayVolume(at: i, step: step)
            }
            if !macOSActsToo { adjustSystemVolume(by: step) }
        } else if displayAudio {
            // Audio going to HDMI/DP — adjust DDC volume only
            for i in displays.indices {
                adjustDisplayVolume(at: i, step: step)
            }
        } else if !macOSActsToo {
            // Audio going to built-in/headphones/USB/BT — adjust system volume only
            adjustSystemVolume(by: step)
        }
    }

    /// Adjusts volume for a single display. Uses ddc.adjust (read+write) normally,
    /// falls back to write-only from in-memory state when writeOnlyVolume is enabled.
    private func adjustDisplayVolume(at i: Int, step: Int) {
        let maxVal = displays[i].maxVolume ?? 100
        let delta = Self.stepToAbsolute(step, max: maxVal, percent: preferences.volumeStep)

        // Try ddc.adjust first (cached read + write)
        if let result = ddc.adjust(vcp: .volume, by: delta, on: displays[i].id) {
            displays[i].volume = result.currentValue
            displays[i].maxVolume = result.maxValue
            return
        }

        // Read failed — if write-only mode, compute from in-memory state and write directly
        if preferences.writeOnlyVolume {
            let current = Int(displays[i].volume ?? 50)
            let newValue = UInt16(clamping: min(max(current + delta, 0), Int(maxVal)))
            if ddc.write(vcp: .volume, value: newValue, to: displays[i].id) {
                displays[i].volume = newValue
                ddc.updateCache(vcp: .volume, displayID: displays[i].id, newValue: newValue, maxValue: maxVal)
            }
        }
    }

    func setVolume(_ percent: Int, for displayID: CGDirectDisplayID) {
        guard let idx = displays.firstIndex(where: { $0.id == displayID }),
              let maxVal = displays[idx].maxVolume else { return }
        let value = UInt16(Double(maxVal) * Double(percent) / 100.0)
        writeVolume(value, at: idx)
    }

    /// Writes a raw DDC volume and keeps both the published state and the adjust() cache in
    /// step, so a volume key pressed right after steps from this value. Returns success.
    @discardableResult
    private func writeVolume(_ value: UInt16, at idx: Int) -> Bool {
        guard let maxVal = displays[idx].maxVolume else { return false }
        let displayID = displays[idx].id
        guard ddc.write(vcp: .volume, value: value, to: displayID) else { return false }
        displays[idx].volume = value
        ddc.updateCache(vcp: .volume, displayID: displayID, newValue: value, maxValue: maxVal)
        return true
    }

    /// Volume restored on unmute when the pre-mute volume is unknown (or was 0).
    static let fallbackUnmutePercent = 50

    /// Toggles mute and returns whether the output is now muted.
    ///
    /// One decision covers every output Glint controls on the current route (DDC volume on
    /// external displays, and/or the system output): if ANY of them is audible, all are
    /// muted; otherwise all are unmuted, each display back to the volume it had before it
    /// was muted (remembered per monitor and persisted, so it survives a relaunch).
    /// Displays without DDC volume are ignored.
    ///
    /// `macOSActsToo`: the key wasn't swallowed, so macOS has already flipped the system
    /// output. The displays follow it, or toggle on their own when sound plays through
    /// one of them or the output has no mute.
    func toggleMute(macOSActsToo: Bool = false) -> Bool {
        let syncMode = preferences.syncWithBuiltIn
        let displayAudio = isAudioOutputDisplayBased()

        let ddcIndices = (syncMode || displayAudio)
            ? displays.indices.filter { displays[$0].ddcVolumeAvailable && displays[$0].maxVolume != nil }
            : []
        let systemDevice = (syncMode || !displayAudio) ? audio.defaultOutputDevice() : nil

        let displayAudible = ddcIndices.contains { (displays[$0].volume ?? 0) > 0 }
        let systemAudible = systemDevice.map { !(audio.isMuted($0) ?? false) } ?? false
        let mute: Bool
        if macOSActsToo {
            // A monitor's own output can report a mute that macOS never flips, so don't follow it.
            let systemMuted = displayAudio ? nil : systemDevice.flatMap { audio.isMuted($0) }
            mute = systemMuted ?? displayAudible
        } else {
            mute = displayAudible || systemAudible
        }

        for idx in ddcIndices {
            if mute {
                muteDisplay(at: idx)
            } else {
                unmuteDisplay(at: idx)
            }
        }
        if let device = systemDevice, !macOSActsToo {
            audio.setMuted(mute, on: device)
        }

        DebugLogger.shared.log("MUTE: -> \(mute ? "muted" : "unmuted") (displays=\(ddcIndices.count), system=\(systemDevice != nil))")
        return mute
    }

    private func muteDisplay(at idx: Int) {
        let current = displays[idx].volume ?? 0
        guard current > 0 else { return } // already silent — keep whatever was remembered
        if writeVolume(0, at: idx) {
            preferences.setPreMuteVolume(current, forDisplay: displays[idx].identityKey)
        }
    }

    private func unmuteDisplay(at idx: Int) {
        let maxVal = displays[idx].maxVolume ?? 100
        let remembered = preferences.preMuteVolume(forDisplay: displays[idx].identityKey) ?? 0
        let target = remembered > 0
            ? min(remembered, maxVal)
            : UInt16(Double(maxVal) * Double(Self.fallbackUnmutePercent) / 100.0)
        writeVolume(target, at: idx)
    }

    // MARK: - System Volume Control (CoreAudio)

    private func adjustSystemVolume(by step: Int) {
        guard let device = audio.defaultOutputDevice() else { return }
        let currentVolume = audio.volume(of: device) ?? 0.5
        let delta = Float(step) * Float(Preferences.stepFraction(preferences.volumeStep))
        let newVolume = max(0, min(1, currentVolume + delta))
        audio.setVolume(newVolume, on: device)

        // Unmute if adjusting volume up
        if step > 0 {
            audio.setMuted(false, on: device)
        }
    }

    // MARK: - Built-in Brightness Control

    private func adjustBuiltInBrightness(by step: Int) {
        guard let current = environment.builtInBrightness() else { return }
        let delta = Float(step) * Float(Preferences.stepFraction(preferences.brightnessStep))
        let newBrightness = max(0, min(1, current + delta))
        environment.setBuiltInBrightness(newBrightness)
    }

    // MARK: - Sync

    func hasBuiltInDisplay() -> Bool {
        environment.builtInDisplayID() != nil
    }

    /// Syncs ALL displays to match the brightness of the given target display.
    private func syncAllBrightnesses(to targetDisplayID: CGDirectDisplayID) {
        let targetPercent: Int
        let targetIsBuiltIn = environment.isBuiltIn(targetDisplayID)

        if targetIsBuiltIn {
            guard let brightness = environment.builtInBrightness() else { return }
            targetPercent = Int(round(brightness * 100))
        } else {
            guard let display = displays.first(where: { $0.id == targetDisplayID }) else { return }
            targetPercent = display.brightnessPercent
        }

        // Set all external displays to target
        for display in displays {
            if display.id != targetDisplayID {
                setBrightness(targetPercent, for: display.id)
            }
        }

        // Set built-in to target if target is not the built-in
        if !targetIsBuiltIn, hasBuiltInDisplay() {
            environment.setBuiltInBrightness(Float(targetPercent) / 100.0)
        }
    }

    private func syncVolumeToSystem() {
        guard let device = audio.defaultOutputDevice() else { return }
        let vol = audio.volume(of: device) ?? 0.5
        let percent = Int(vol * 100)
        for display in displays {
            setVolume(percent, for: display.id)
        }
    }

    /// Gets the system output volume (0.0–1.0) using CoreAudio.
    private func getSystemVolume() -> Float {
        guard let device = audio.defaultOutputDevice() else { return 0.5 }
        return audio.volume(of: device) ?? 0.5
    }

    // MARK: - Private Helpers

    private func startMonitoring() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.screenParametersChanged()
        }
    }

    /// Displays were connected, disconnected or rearranged: re-sync on the next keystroke
    /// and re-enumerate.
    func screenParametersChanged() {
        brightnessSynced = false
        volumeSynced = false
        refresh()
    }

    /// Convert a ±step (e.g., ±1) to an absolute DDC value delta, sized by the
    /// user's step percent of the display's max.
    static func stepToAbsolute(_ step: Int, max: UInt16, percent: Double) -> Int {
        let perStep = Swift.max(1, Int(Double(max) * Preferences.stepFraction(percent)))
        return step > 0 ? perStep : -perStep
    }
}

// MARK: - Real implementations

/// CoreAudio-backed default output device.
final class CoreAudioSystemAudio: SystemAudio {
    func defaultOutputDevice() -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID()
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID
        )
        return status == noErr ? deviceID : nil
    }

    func deviceName(of deviceID: AudioDeviceID) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        // CoreAudio hands back a +1 CFStringRef. Receive it as Unmanaged so the
        // raw-pointer write never aliases an ARC-managed reference (the compiler
        // warns about forming an UnsafeMutableRawPointer to a CFString variable).
        var name: Unmanaged<CFString>? = nil
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &name) == noErr,
              let cfName = name?.takeRetainedValue() else {
            return nil
        }
        return cfName as String
    }

    func transportType(of device: AudioDeviceID) -> UInt32? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transportType: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &transportType) == noErr else { return nil }
        return transportType
    }

    func volume(of device: AudioDeviceID) -> Float? {
        for element: UInt32 in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &volume) == noErr {
                return volume
            }
        }
        return nil
    }

    func setVolume(_ volume: Float, on device: AudioDeviceID) {
        var vol = volume
        for element: UInt32 in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(device, &addr, &settable) == noErr && settable.boolValue {
                AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &vol)
            }
        }
    }

    func isMuted(_ device: AudioDeviceID) -> Bool? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &muted) == noErr {
            return muted != 0
        }
        return nil
    }

    func setMuted(_ muted: Bool, on device: AudioDeviceID) {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var val: UInt32 = muted ? 1 : 0
        var settable: DarwinBoolean = false
        if AudioObjectIsPropertySettable(device, &addr, &settable) == noErr && settable.boolValue {
            AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &val)
        }
    }
}

/// CoreGraphics / IOKit / DisplayServices-backed display facts.
final class SystemDisplayEnvironment: DisplayEnvironment {
    func externalDisplays() -> [ExternalDisplay] {
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: 16)
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(16, &displayIDs, &displayCount)

        return (0..<Int(displayCount)).compactMap { i -> ExternalDisplay? in
            let id = displayIDs[i]
            if CGDisplayIsBuiltin(id) != 0 { return nil }
            return ExternalDisplay(
                id: id,
                name: displayName(for: id),
                vendorNumber: CGDisplayVendorNumber(id),
                modelNumber: CGDisplayModelNumber(id),
                serialNumber: CGDisplaySerialNumber(id)
            )
        }
    }

    func isBuiltIn(_ displayID: CGDirectDisplayID) -> Bool {
        CGDisplayIsBuiltin(displayID) != 0
    }

    func displayUnderCursor() -> CGDirectDisplayID? {
        let mouseLocation = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            if screen.frame.contains(mouseLocation) {
                return screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            }
        }
        return nil
    }

    func builtInBrightness() -> Float? {
        guard let builtInID = builtInDisplayID() else { return nil }
        if let getBrightness = DisplayServicesAPI.getBrightness {
            var brightness: Float = 0
            if getBrightness(builtInID, &brightness) == 0 {
                return brightness
            }
        }
        // Fallback to IOKit
        guard let service = builtInDisplayService() else { return nil }
        defer { IOObjectRelease(service) }
        var brightness: Float = 0
        let result = IODisplayGetFloatParameter(service, 0, kIODisplayBrightnessKey as CFString, &brightness)
        return result == kIOReturnSuccess ? brightness : nil
    }

    func setBuiltInBrightness(_ brightness: Float) {
        guard let builtInID = builtInDisplayID() else { return }
        if let setBrightness = DisplayServicesAPI.setBrightness {
            if setBrightness(builtInID, brightness) == 0 { return }
        }
        // Fallback to IOKit
        if let service = builtInDisplayService() {
            IODisplaySetFloatParameter(service, 0, kIODisplayBrightnessKey as CFString, brightness)
            IOObjectRelease(service)
        }
    }

    func builtInDisplayID() -> CGDirectDisplayID? {
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &displayIDs, &count)
        for i in 0..<Int(count) {
            if CGDisplayIsBuiltin(displayIDs[i]) != 0 {
                return displayIDs[i]
            }
        }
        return nil
    }

    private func builtInDisplayService() -> io_service_t? {
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &displayIDs, &count)

        for i in 0..<Int(count) {
            let id = displayIDs[i]
            guard CGDisplayIsBuiltin(id) != 0 else { continue }

            let vendorNumber = CGDisplayVendorNumber(id)
            let modelNumber = CGDisplayModelNumber(id)

            var iter: io_iterator_t = 0
            let matching = IOServiceMatching("IODisplayConnect")
            guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else {
                continue
            }

            var service = IOIteratorNext(iter)
            while service != 0 {
                let info = IODisplayCreateInfoDictionary(service, IOOptionBits(kIODisplayOnlyPreferredName))
                    .takeRetainedValue() as NSDictionary
                let vid = info[kDisplayVendorID] as? UInt32 ?? 0
                let pid = info[kDisplayProductID] as? UInt32 ?? 0

                if vid == vendorNumber && pid == modelNumber {
                    IOObjectRelease(iter)
                    return service
                }
                IOObjectRelease(service)
                service = IOIteratorNext(iter)
            }
            IOObjectRelease(iter)
        }
        return nil
    }

    private func displayName(for displayID: CGDirectDisplayID) -> String {
        var iter: io_iterator_t = 0
        let matching = IOServiceMatching("IODisplayConnect")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else {
            return "External Display"
        }
        defer { IOObjectRelease(iter) }

        let vendorNumber = CGDisplayVendorNumber(displayID)
        let modelNumber = CGDisplayModelNumber(displayID)

        var service = IOIteratorNext(iter)
        while service != 0 {
            let info = IODisplayCreateInfoDictionary(service, IOOptionBits(kIODisplayOnlyPreferredName))
                .takeRetainedValue() as NSDictionary
            let vid = info[kDisplayVendorID] as? UInt32 ?? 0
            let pid = info[kDisplayProductID] as? UInt32 ?? 0

            if vid == vendorNumber && pid == modelNumber {
                if let names = info[kDisplayProductName] as? [String: String],
                   let name = names.values.first {
                    IOObjectRelease(service)
                    return name
                }
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iter)
        }
        return "External Display"
    }
}
