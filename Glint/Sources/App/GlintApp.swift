import Combine
import SwiftUI

@main
struct GlintApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // No window — menu bar only (LSUIElement = true in Info.plist)
        Settings {
            SettingsView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private let preferences: Preferences
    private let settings: SettingsWindowController
    private var keyAccessObserver: AnyCancellable?

    override init() {
        preferences = .shared
        settings = .shared
        super.init()
    }

    /// Tests inject a throwaway Preferences and a settings controller that never shows.
    init(preferences: Preferences, settings: SettingsWindowController) {
        self.preferences = preferences
        self.settings = settings
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // GlintTests runs hosted inside Glint.app. Under XCTest, skip the menu
        // bar item, the global media-key event tap and the modal Accessibility
        // alert — a test run must not hijack the keyboard or block on a dialog.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }

        // Show menu bar icon unless user chose invisible mode
        if !preferences.hideMenuBarIcon {
            setupMenuBar()
        }

        #if DEBUG
        if UITestMode.isActive {
            // GlintUITests: no event tap; Accessibility state and alert are stubbed.
            UITestMode.applicationDidFinishLaunching(self) { [weak self] in self?.promptAccessibility() }
        } else {
            followKeyPreferences()
            startInterceptingMediaKeys()
        }
        #else
        followKeyPreferences()
        startInterceptingMediaKeys()
        #endif

        // Listen for preference changes to show/hide menu bar icon
        NotificationCenter.default.addObserver(
            forName: .glintMenuBarVisibilityChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Delivered on `.main`, so this is already the main actor — assert
            // it instead of calling MainActor-isolated methods from a
            // nonisolated closure (a Swift 6 warning today, an error later).
            MainActor.assumeIsolated {
                if self?.preferences.hideMenuBarIcon == true {
                    self?.removeMenuBar()
                } else {
                    self?.setupMenuBar()
                }
            }
        }
    }

    private func startInterceptingMediaKeys() {
        // Start intercepting media keys
        MediaKeyInterceptor.shared.start()

        // If event tap failed, prompt for accessibility. Not when no key feature is on, and
        // not in listen-only mode, where macOS shows its own Input Monitoring prompt.
        if !MediaKeyInterceptor.shared.isActive && preferences.wantsKeys && !preferences.listenOnlyKeys {
            promptAccessibility()
        }
    }

    /// Turning the key features off drops the tap; turning them on, or switching between
    /// swallowing and listening, installs the right one (and only then asks for access).
    private func followKeyPreferences() {
        keyAccessObserver = preferences.$interceptBrightness
            .combineLatest(preferences.$interceptVolume, preferences.$listenOnlyKeys)
            .map { brightness, volume, listen in [brightness || volume, (brightness || volume) && listen] }
            .removeDuplicates()
            .dropFirst()
            // @Published fires before the value is stored; start() reads the stored one.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    MediaKeyInterceptor.shared.stop()
                    self?.startInterceptingMediaKeys()
                }
            }
    }

    /// Called when the user opens the app a second time (e.g., from Applications).
    /// In invisible mode this is the only way to access settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if preferences.hideMenuBarIcon {
            // In invisible mode: open settings directly
            settings.show()
        } else if statusItem?.button != nil {
            // In menu bar mode: show the popover
            togglePopover()
        }
        return false
    }

    // MARK: - Menu Bar

    private func setupMenuBar() {
        guard statusItem == nil else { return }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: "Glint")
            button.image?.size = NSSize(width: 16, height: 16)
            button.action = #selector(togglePopover)
            button.target = self
            button.setAccessibilityIdentifier("glint.statusItem")
        }

        let popover = NSPopover()
        #if DEBUG
        popover.contentViewController = NSHostingController(rootView: UITestMode.host(MenuBarView()))
        #else
        popover.contentViewController = NSHostingController(rootView: MenuBarView())
        #endif
        popover.behavior = .transient
        self.popover = popover
    }

    private func removeMenuBar() {
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
        }
        statusItem = nil
        popover = nil
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button, let popover = popover else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func promptAccessibility() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Accessibility Access Required", comment: "Title of the alert asking for Accessibility permission")
        alert.informativeText = String(localized: "Glint needs Accessibility access to intercept media keys and control your display brightness and volume via DDC.\n\nPlease add Glint in System Settings > Privacy & Security > Accessibility.\n\nAfter enabling access, you will need to quit and relaunch Glint for it to take effect.", comment: "Body of the alert asking for Accessibility permission")
        alert.addButton(withTitle: String(localized: "Open System Settings", comment: "Alert button that opens System Settings"))
        alert.addButton(withTitle: String(localized: "Later", comment: "Alert button that dismisses the permission prompt"))
        alert.alertStyle = .informational

        if alert.runModal() == .alertFirstButtonReturn {
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
            #if DEBUG
            if !UITestMode.isActive { MediaKeyInterceptor.shared.requestControl() }
            UITestMode.open(url)
            #else
            MediaKeyInterceptor.shared.requestControl() // macOS only lists Glint once it asks
            NSWorkspace.shared.open(url)
            #endif
        }
    }
}

extension Notification.Name {
    static let glintMenuBarVisibilityChanged = Notification.Name("glintMenuBarVisibilityChanged")
}
