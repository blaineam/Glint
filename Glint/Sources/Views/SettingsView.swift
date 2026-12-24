import SwiftUI

import MillerKit
struct SettingsView: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var interceptor: MediaKeyInterceptor

    /// The app uses the shared instances; tests inject throwaway ones.
    init(prefs: Preferences = .shared, interceptor: MediaKeyInterceptor = .shared) {
        self.prefs = prefs
        self.interceptor = interceptor
    }

    var body: some View {
        Form {
            Section("Keyboard Controls") {
                Toggle("Intercept brightness keys", isOn: $prefs.interceptBrightness)
                    .accessibilityIdentifier("glint.settings.interceptBrightness")
                if prefs.interceptBrightness {
                    Toggle("Always intercept brightness", isOn: $prefs.alwaysInterceptBrightness)
                        .accessibilityIdentifier("glint.settings.alwaysInterceptBrightness")
                        .help("Intercept brightness keys even when DDC brightness control wasn't detected. Useful if your monitor responds to DDC writes but not reads.")
                        .padding(.leading, 16)
                }
                Toggle("Intercept volume keys", isOn: $prefs.interceptVolume)
                    .accessibilityIdentifier("glint.settings.interceptVolume")
                if prefs.interceptVolume {
                    Toggle("Always intercept volume", isOn: $prefs.alwaysInterceptVolume)
                        .accessibilityIdentifier("glint.settings.alwaysInterceptVolume")
                        .help("Intercept volume keys even when DDC volume control wasn't detected. Useful if your monitor responds to DDC writes but not reads.")
                        .padding(.leading, 16)
                    Toggle("Write-only volume", isOn: $prefs.writeOnlyVolume)
                        .accessibilityIdentifier("glint.settings.writeOnlyVolume")
                        .help("Skip DDC volume reads and start at 50%. Volume is tracked in memory and sent via DDC writes only. Enable this if your monitor ignores DDC volume reads but responds to writes.")
                        .padding(.leading, 16)
                }
                if prefs.wantsKeys {
                    Picker("Read the keys with", selection: $prefs.keyMethod) {
                        Text("Shortcuts (no permission)").tag(KeyMethod.shortcuts)
                        Text("Input Monitoring").tag(KeyMethod.listen)
                        Text("Accessibility").tag(KeyMethod.control)
                    }
                    .accessibilityIdentifier("glint.settings.keyMethod")
                    .help(keyMethodHelp)
                }
                Picker("Brightness step", selection: $prefs.brightnessStep) {
                    ForEach(Preferences.stepOptions, id: \.self) { step in
                        Text(step / 100, format: .percent).tag(step)
                    }
                }
                .help("How much each brightness key press changes brightness.")
                .accessibilityIdentifier("glint.settings.brightnessStep")
                Picker("Volume step", selection: $prefs.volumeStep) {
                    ForEach(Preferences.stepOptions, id: \.self) { step in
                        Text(step / 100, format: .percent).tag(step)
                    }
                }
                .help("How much each volume key press changes volume.")
                .accessibilityIdentifier("glint.settings.volumeStep")
                Toggle("Sync with built-in display", isOn: $prefs.syncWithBuiltIn)
                    .accessibilityIdentifier("glint.settings.syncWithBuiltIn")
                    .help("When on, brightness/volume keys also adjust the built-in display and Mac speakers alongside external displays.")
            }

            Section("General") {
                Toggle("Launch at login", isOn: $prefs.launchAtLogin)
                    .accessibilityIdentifier("glint.settings.launchAtLogin")
                Toggle("Hide menu bar icon", isOn: $prefs.hideMenuBarIcon)
                    .accessibilityIdentifier("glint.settings.hideMenuBarIcon")
                    .help("Glint disappears completely. To access settings again, open Glint from Applications.")
            }

            // No key feature on: Glint needs no access, so there is nothing to grant.
            if prefs.wantsKeys {
                accessSection
            }

            Section("Diagnostics") {
                Toggle("Debug logging", isOn: $prefs.debugLogging)
                    .accessibilityIdentifier("glint.settings.debugLogging")
                    .help("Writes detailed DDC and audio routing info to a log file for troubleshooting.")
                if prefs.debugLogging {
                    HStack {
                        Text("Logs DDC commands, audio detection, and display info")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Show Log File") {
                            DebugLogger.shared.revealInFinder()
                        }
                        .accessibilityIdentifier("glint.settings.showLogFile")
                    }
                }
            }

            Section("About") {
                Text("Glint")
                    .font(.headline)
                    .accessibilityIdentifier("glint.settings.aboutTitle")
                Text("DDC display control from your keyboard.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Text("Open source — MIT License")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }

            Section {
                Button("Quit Glint") {
                    NSApplication.shared.terminate(nil)
                }
                .foregroundStyle(.red)
                .accessibilityIdentifier("glint.settings.quit")
            }

            // Support is already fully usable inline via SupportSection above —
            // no second "open in its own window" control (menu bar still has
            // Support… → SupportWindowController for a detachable window).
            SupportSection(app: .glint)
            LoveThisAppSection(app: .glint)
            // The version had been a raw `Bundle.main` Info.plist read that fell
            // back to "?", and there was no privacy row. AboutSection owns both.
            AboutSection(app: .glint)
        }
        .formStyle(.grouped)
        .frame(width: 400, height: 500)
    }
}

// MARK: - Key access

private extension SettingsView {
    @ViewBuilder var accessSection: some View {
        switch prefs.keyMethod {
        case .shortcuts:
            if prefs.wantsKeys && !interceptor.isActive {
                Section("Keyboard Controls") {
                    Text("Another app is using F16–F20, so Glint can't read some of the keys.")
                        .foregroundStyle(.orange)
                }
            }
        case .listen:
            Section("Input Monitoring") {
                accessRow(
                    granted: Text("Input Monitoring access granted"),
                    required: Text("Input Monitoring access required"),
                    steps: Text("Open System Settings > Privacy & Security > Input Monitoring and turn on Glint. You will need to quit and relaunch Glint after enabling access."),
                    pane: "Privacy_ListenEvent"
                )
            }
        case .control:
            Section("Accessibility") {
                accessRow(
                    granted: Text("Accessibility access granted"),
                    required: Text("Accessibility access required"),
                    steps: Text("Open System Settings > Privacy & Security > Accessibility and add Glint. You will need to quit and relaunch Glint after enabling access."),
                    pane: "Privacy_Accessibility"
                )
            }
        }
    }

    var keyMethodHelp: LocalizedStringKey {
        switch prefs.keyMethod {
        case .shortcuts:
            "While a monitor Glint controls is connected, the keys act as F16–F20, which Glint uses as shortcuts. If Glint is force-quit, open it again to get the keys back."
        case .listen:
            "Glint uses Input Monitoring instead of control of your Mac. macOS then reacts to the keys too: its own indicator appears, and its own screen and speakers change in its own steps."
        case .control:
            "Glint keeps the keys from macOS. macOS 27.3 and later warn that this lets an app control your entire Mac."
        }
    }

    func accessRow(granted: Text, required: Text, steps: Text, pane: String) -> some View {
        HStack {
            Circle()
                .fill(interceptor.isActive ? .green : .orange)
                .frame(width: 8, height: 8)
            if interceptor.isActive {
                granted
                    .accessibilityIdentifier("glint.settings.accessibilityStatus")
            } else {
                VStack(alignment: .leading) {
                    required
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("glint.settings.accessibilityStatus")
                    steps
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !interceptor.isActive {
                Button("Open Settings") {
                    let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
                    #if DEBUG
                    if !UITestMode.isActive && prefs.keyMethod == .control { interceptor.requestControl() }
                    UITestMode.open(url)
                    #else
                    if prefs.keyMethod == .control { interceptor.requestControl() }
                    NSWorkspace.shared.open(url)
                    #endif
                }
                .accessibilityIdentifier("glint.settings.openAccessibilitySettings")
            }
        }
    }
}

// MARK: - Settings Window Controller

final class SettingsWindowController: @unchecked Sendable {
    static let shared = SettingsWindowController()

    private(set) var window: NSWindow?
    /// False only in tests: the window is built but never ordered onto the real screen,
    /// and the app is not activated.
    private let presentsWindow: Bool

    init(presentsWindow: Bool = true) {
        self.presentsWindow = presentsWindow
    }

    @MainActor func show() {
        if let window = window {
            present(window)
            return
        }

        let settingsView = SettingsView()
        #if DEBUG
        let hostingController = NSHostingController(rootView: UITestMode.host(settingsView))
        #else
        let hostingController = NSHostingController(rootView: settingsView)
        #endif

        let window = NSWindow(contentViewController: hostingController)
        window.title = String(localized: "Glint Settings", comment: "Title of the settings window")
        window.styleMask = [.titled, .closable]
        window.center()
        #if DEBUG
        UITestMode.place(window)
        #endif
        window.isReleasedWhenClosed = false
        present(window)

        self.window = window
    }

    @MainActor private func present(_ window: NSWindow) {
        guard presentsWindow else { return }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
