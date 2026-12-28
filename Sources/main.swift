import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model: Model = {
        Migration.run(in: .standard)
        return Model()
    }()
    private var window: SettingsWindow!
    private var item: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureMenu()
        let host = NSHostingView(rootView: MainView(model: model))
        host.safeAreaRegions = []
        host.sizingOptions = []
        let initial = MainView.size
        window = SettingsWindow(contentRect: NSRect(origin: .zero, size: initial),
                          styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "MacWTFix"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.model = model
        model.window = window
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("MacWTFix.Settings")
        model.updateMenu = { [weak self] in self?.refreshMenu() }
        model.launch()
        refreshMenu()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(suspendInput), name: name, object: nil)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(resumeInput), name: name, object: nil)
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(self, selector: #selector(legacyChanged(_:)), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screenChange),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let launchedAtLogin = NSAppleEventManager.shared().currentAppleEvent?
            .paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if launchedAtLogin && model.running {
            NSApp.setActivationPolicy(.accessory)
        } else {
            openSettings()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) { model.refreshAccess() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }
    func applicationWillTerminate(_ notification: Notification) { model.stop() }
    func windowWillClose(_ notification: Notification) {
        model.engine.cancelCapture()
        NSApp.setActivationPolicy(.accessory)
    }
    func windowWillMiniaturize(_ notification: Notification) { model.engine.cancelCapture() }
    @objc private func suspendInput() { model.suspend() }
    @objc private func resumeInput() { model.resume() }
    @objc private func screenChange() { model.engine.updateScreens() }

    @objc private func legacyChanged(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let name = app.bundleIdentifier, LegacyApp(rawValue: name) != nil else { return }
        model.sync()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.model.sync() }
    }
    @objc private func openSettings() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
    }
    @objc private func toggle() {
        if model.enabled { model.pause() }
        else { model.enable() }
    }
    @objc private func quit() { NSApp.terminate(nil) }

    private func command(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let option = NSMenuItem(title: title, action: action, keyEquivalent: key)
        option.target = self
        return option
    }
    private func configureMenu() {
        let root = NSMenu()
        let menu = NSMenu(title: "MacWTFix")
        let app = root.addItem(withTitle: "MacWTFix", action: nil, keyEquivalent: "")
        app.submenu = menu
        menu.addItem(command("设置...", #selector(openSettings), ","))
        menu.addItem(.separator())
        menu.addItem(withTitle: "隐藏 MacWTFix", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        menu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(.separator())
        menu.addItem(command("退出 MacWTFix", #selector(quit), "q"))
        NSApp.mainMenu = root
    }
    private func refreshMenu() {
        if !model.menuVisible {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        if item == nil { item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength) }
        let symbol = model.running ? "wrench.and.screwdriver.fill" : "wrench.and.screwdriver"
        item?.button?.toolTip = "MacWTFix / " + model.status
        item?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "MacWTFix")
        let menu = NSMenu()
        menu.addItem(command("MacWTFix 设置...", #selector(openSettings)))
        let title = model.enabled ? "暂停全部功能" : "启用 MacWTFix"
        menu.addItem(command(title, #selector(toggle)))
        menu.addItem(.separator())
        menu.addItem(command("退出 MacWTFix", #selector(quit)))
        item?.menu = menu
    }
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
