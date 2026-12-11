import AppKit
import Foundation
import SwiftUI

@main
struct KnockOpenApp {
    @MainActor
    static func main() {
        if CommandLine.arguments.contains("--selftest") {
            exit(SelfTest.run() ? 0 : 1)
        }
        if CommandLine.arguments.contains("--probe") {
            exit(Probe.run() ? 0 : 1)
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var model: AppModel?
    private var statusItem: NSStatusItem?
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = AppModel()
        self.model = model

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "hand.tap", accessibilityDescription: "KnockOpen")
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        statusItem = item

        if model.settings.actions.isEmpty {
            showSettings()
        }
    }

    /// Opening KnockOpen again while it is running shows the settings window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let model = model else { return }
        menu.removeAllItems()

        let status = NSMenuItem(title: model.sensorState.text, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(NSMenuItem.separator())

        let pauseTitle = model.settings.enabled ? "Pause" : "Resume"
        addItem(to: menu, title: pauseTitle, action: #selector(togglePause), key: "")
        addItem(to: menu, title: "Settings…", action: #selector(showSettings), key: ",")
        menu.addItem(NSMenuItem.separator())
        addItem(to: menu, title: "Quit KnockOpen", action: #selector(quit), key: "q")
    }

    private func addItem(to menu: NSMenu, title: String, action: Selector, key: String) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    @objc private func togglePause() {
        model?.settings.enabled.toggle()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    @objc private func showSettings() {
        guard let model = model else { return }
        if window == nil {
            let controller = NSHostingController(rootView: SettingsView(model: model))
            let newWindow = NSWindow(contentViewController: controller)
            newWindow.title = "KnockOpen"
            newWindow.styleMask = [.titled, .closable, .miniaturizable]
            newWindow.isReleasedWhenClosed = false
            newWindow.delegate = self
            newWindow.center()
            window = newWindow
        }
        model.setMeterRunning(true)
        NSApplication.shared.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model?.refresh()
    }

    func windowDidResignKey(_ notification: Notification) {
        model?.stopRecording()
    }

    func windowWillClose(_ notification: Notification) {
        model?.stopRecording()
        model?.setMeterRunning(false)
    }
}
