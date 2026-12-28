import AppKit
import ApplicationServices
import SwiftUI
import ServiceManagement

enum Panel: String, CaseIterable {
    case general = "通用", buttons = "按键", scroll = "滚动", dock = "程序坞", about = "关于"
    var icon: String {
        switch self {
        case .general: return "gearshape.fill"
        case .buttons: return "computermouse.fill"
        case .scroll: return "arrow.up.arrow.down"
        case .dock: return "rectangle.bottomthird.inset.filled"
        case .about: return "info.circle.fill"
        }
    }
    var module: Modules {
        switch self {
        case .buttons: return .buttons
        case .scroll: return .scroll
        case .dock: return .dock
        default: return []
        }
    }
    var tint: Color {
        switch self {
        case .general: return .gray
        case .buttons: return .blue
        case .scroll: return .teal
        case .dock: return .indigo
        case .about: return .blue
        }
    }
}

final class Model: ObservableObject {
    @Published var panel = Panel.general {
        didSet { if panel != oldValue { engine.cancelCapture() } }
    }
    @Published var resetButtons = false
    @Published var recording: ButtonBinding?
    @Published var proposed: Shortcut?
    @Published var preferences: Preferences {
        didSet {
            engine.preferences = preferences
            if let data = try? JSONEncoder().encode(preferences) {
                defaults.set(data, forKey: Migration.mouseKey)
            }
        }
    }
    @Published private(set) var enabled: Bool
    @Published private(set) var modules: Modules
    @Published private(set) var activeModules: Modules = []
    @Published private(set) var conflicts: [LegacyApp] = []
    var running: Bool { !activeModules.isEmpty }
    let imported: [String]
    var conflictNames: String { conflicts.map(\.title).joined(separator: " / ") }
    var status: String {
        if !enabled { return "已暂停" }
        if modules.isEmpty { return "未选择功能" }
        if !authorized { return "等待授权" }
        if suspended { return "已挂起" }
        if !conflicts.isEmpty { return running ? "部分运行" : "等待接管" }
        return running ? "运行中" : "已暂停"
    }
    private var suspended = false
    private var launched = false
    @Published private(set) var authorized = false
    @Published var menuVisible: Bool {
        didSet { defaults.set(menuVisible, forKey: "menu"); updateMenu() }
    }
    @Published private(set) var login = false
    @Published private(set) var approvalNeeded = false
    @Published var message: String?
    @Published var focusedBinding: Int?
    @Published var captureFeedback: String?
    @Published private(set) var capturePending: (number: Int, kind: GestureKind)?
    var updateMenu: () -> Void = {}
    weak var window: NSWindow?
    var captureFrame = CGRect.null
    private let defaults: UserDefaults
    let engine = EventEngine(modules: [])
    private var accessTimer: Timer?
    private var feedbackTimer: Timer?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        modules = Modules(rawValue: defaults.object(forKey: "modules") as? Int ?? Modules.all.rawValue).intersection(.all)
        enabled = defaults.object(forKey: "enabled") as? Bool ?? true
        imported = defaults.stringArray(forKey: Migration.imports) ?? []
        preferences = defaults.data(forKey: Migration.mouseKey)
            .flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
        menuVisible = defaults.bool(forKey: "menu")
        engine.preferences = preferences
        engine.isCapturePoint = { [weak self] point in self?.inCaptureArea(at: point) == true }
        engine.capture.onPreview = { [weak self] number, kind in
            guard let self else { return }
            if self.capturePending == nil {
                self.feedbackTimer?.invalidate()
                self.focusedBinding = nil
                self.captureFeedback = nil
            }
            self.capturePending = (number, kind)
        }
        engine.capture.onCancel = { [weak self] in self?.capturePending = nil }
        engine.capture.onGesture = { [weak self] number, kind in
            guard let self else { return }
            self.capturePending = nil
            guard self.panel == .buttons else { return }
            self.record(number, kind)
        }
        engine.onDisabled = { [weak self] in
            guard let self, !self.engine.active, !self.suspended, self.enabled else { return }
            self.pause()
            self.message = "系统已暂停输入处理. 请检查辅助功能权限后重新启用."
        }
    }

    func launch() {
        launched = true
        if defaults.bool(forKey: "importWarning") {
            message = "旧版鼠标配置未能读取, 当前使用默认设置. 旧版配置仍保留."
            defaults.removeObject(forKey: "importWarning")
        }
        refreshAccess()
    }

    func setModule(_ module: Modules, to value: Bool) {
        if value { modules.insert(module) } else { modules.remove(module) }
        defaults.set(modules.rawValue, forKey: "modules")
        sync()
    }

    func moduleBinding(_ module: Modules) -> Binding<Bool> {
        Binding(get: { self.modules.contains(module) }, set: { self.setModule(module, to: $0) })
    }

    // 不靠启动顺序互斥. 旧程序后来启动时也让出对应模块, 退出后再接手.
    func sync() {
        guard launched else { return }
        let overlapping = LegacyApp.allCases.filter { !modules.isDisjoint(with: $0.modules) && !$0.instances.isEmpty }
        if conflicts != overlapping { conflicts = overlapping }
        let blocked = overlapping.reduce(Modules()) { $0.union($1.modules) }
        let target = modules.available(enabled: enabled && !suspended, authorized: authorized, conflicts: blocked)
        if target.isEmpty {
            if engine.active || !activeModules.isEmpty { engine.stop() }
            activeModules = []
        } else if engine.start(target) {
            activeModules = target
        } else {
            engine.stop()
            activeModules = []
            enabled = false
            defaults.set(false, forKey: "enabled")
            message = "无法启用输入处理. 请核对 MacWTFix 的辅助功能权限并重新启用."
        }
        updateMenu()
    }

    func takeOver() {
        guard authorized, enabled else { return }
        var failed = [String]()
        for item in conflicts {
            for app in item.instances where !app.terminate() && !app.isTerminated {
                failed.append(item.title)
            }
        }
        if !failed.isEmpty { message = "请手动退出 " + failed.joined(separator: " / ") }
        // 等系统确认旧进程已经退出后, 对应模块才会开始工作.
        sync()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.sync() }
    }

    func suspend() {
        suspended = true
        engine.stop()
        activeModules = []
        updateMenu()
    }

    func resume() {
        suspended = false
        refreshAccess()
    }

    func stop() {
        launched = false
        stopWaiting()
        feedbackTimer?.invalidate()
        engine.stop()
    }

    private func inCaptureArea(at quartzPoint: CGPoint) -> Bool {
        guard panel == .buttons, let window, window.isVisible, !window.isMiniaturized,
              let primary = NSScreen.screens.first else { return false }
        let screen = CGPoint(x: quartzPoint.x, y: primary.frame.maxY - quartzPoint.y)
        guard inCaptureArea(inWindow: window.convertPoint(fromScreen: screen)) else { return false }
        return window.isKeyWindow || NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0) == window.windowNumber
    }

    private func inCaptureArea(inWindow point: CGPoint) -> Bool {
        guard panel == .buttons, let window, let content = window.contentView,
              window.attachedSheet == nil else { return false }
        let local = CGPoint(x: point.x - content.frame.minX, y: content.frame.maxY - point.y)
        return captureFrame.contains(local)
    }

    func handleLocal(_ event: NSEvent) -> Bool {
        let type: CGEventType
        switch event.type {
        case .otherMouseDown:
            guard inCaptureArea(inWindow: event.locationInWindow) else { return false }
            type = .otherMouseDown
        case .otherMouseDragged: type = .otherMouseDragged
        case .otherMouseUp: type = .otherMouseUp
        default: return false
        }
        let location = event.cgEvent?.location ?? CGPoint(x: event.locationInWindow.x, y: -event.locationInWindow.y)
        return engine.consumeButton(type, number: event.buttonNumber + 1, at: event.timestamp,
                                    location: location, recording: true)
    }

    func refreshAccess() {
        let granted = AXIsProcessTrusted()
        if authorized != granted { authorized = granted }
        let status = SMAppService.mainApp.status
        login = status == .enabled
        approvalNeeded = status == .requiresApproval
        if granted && accessTimer != nil { stopWaiting() }
        sync()
    }

    func setLogin(_ value: Bool) {
        do {
            if value { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            message = "无法更改登录项, 请在系统设置中检查 MacWTFix.\n\(error.localizedDescription)"
        }
        refreshAccess()
    }

    func requestAccess() {
        enabled = true
        defaults.set(true, forKey: "enabled")
        if AXIsProcessTrusted() { refreshAccess(); return }
        accessTimer?.invalidate()
        accessTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            if AXIsProcessTrusted() { self.refreshAccess() }
        }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        updateMenu()
    }

    func enable() {
        enabled = true
        defaults.set(true, forKey: "enabled")
        if !authorized && !modules.isEmpty { requestAccess() } else { sync() }
    }

    func pause() {
        stopWaiting()
        enabled = false
        defaults.set(false, forKey: "enabled")
        sync()
    }

    private func stopWaiting() {
        accessTimer?.invalidate()
        accessTimer = nil
    }

    func record(_ number: Int, _ kind: GestureKind) {
        let row = ButtonBinding(number: number, kind: kind, action: .unassigned)
        let existing = preferences.action(number, kind)
        if existing == nil { preferences.addBinding(row) }
        focusedBinding = row.id
        captureFeedback = "按键 \(number) / \(kind.rawValue)   \(existing?.title ?? "请选择操作")"
        feedbackTimer?.invalidate()
        feedbackTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            self?.focusedBinding = nil
            self?.captureFeedback = nil
        }
    }

    func setAction(_ action: Action, for id: Int) {
        if let index = preferences.buttons.firstIndex(where: { $0.id == id }) {
            preferences.buttons[index].action = action
            if focusedBinding == id { captureFeedback = "已绑定 / \(action.title)" }
        }
    }
}
