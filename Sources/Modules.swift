import AppKit

// 保存用户的选择. 实际运行的集合还要扣除旧应用正在处理的部分.
struct Modules: OptionSet, Hashable {
    let rawValue: Int
    static let buttons = Self(rawValue: 1)
    static let scroll = Self(rawValue: 2)
    static let dock = Self(rawValue: 4)
    static let mouse: Self = [.buttons, .scroll]
    static let all: Self = [.mouse, .dock]

    var eventTypes: [CGEventType] {
        var types: [CGEventType] = []
        if contains(.buttons) { types += [.otherMouseDown, .otherMouseUp, .otherMouseDragged] }
        if contains(.scroll) { types.append(.scrollWheel) }
        if contains(.dock) { types += [.leftMouseDown, .leftMouseUp, .leftMouseDragged] }
        return types
    }

    func available(enabled: Bool, authorized: Bool, conflicts: Self) -> Self {
        guard enabled, authorized else { return [] }
        return intersection(.all).subtracting(conflicts)
    }
}

enum LegacyApp: String, CaseIterable {
    case mouse = "local.macmouse.settings"
    case dock = "local.dockfold.settings"
    var title: String { self == .mouse ? "MacMouse" : "DockFold" }
    var modules: Modules { self == .mouse ? .mouse : .dock }
    var instances: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).filter { !$0.isTerminated }
    }
}

enum Migration {
    static let done = "migration.v1"
    static let imports = "importedApps"
    static let mouseKey = "settings.v1"

    // 只从两个已知域复制白名单字段. 不改旧应用, 也不转移权限和登录项.
    static func run(in store: UserDefaults,
                    source: (LegacyApp) -> [String: Any]? = { UserDefaults.standard.persistentDomain(forName: $0.rawValue) }) {
        guard !store.bool(forKey: done) else { return }
        let mouse = source(.mouse) ?? [:]
        let dock = source(.dock) ?? [:]
        var modules: Modules = .all
        var imported: [String] = []
        if let data = mouse[mouseKey] as? Data, store.data(forKey: mouseKey) == nil {
            if (try? JSONDecoder().decode(Preferences.self, from: data)) != nil {
                store.set(data, forKey: mouseKey)
                imported.append(LegacyApp.mouse.title)
            } else {
                store.set(true, forKey: "importWarning")
            }
        }
        if mouse["enabled"] as? Bool == false { modules.subtract(.mouse) }
        if let paused = dock["paused"] as? Bool {
            if paused { modules.remove(.dock) }
            imported.append(LegacyApp.dock.title)
        }
        if store.object(forKey: "modules") == nil { store.set(modules.rawValue, forKey: "modules") }
        if store.object(forKey: "menu") == nil { store.set(mouse["menu"] as? Bool ?? true, forKey: "menu") }
        if store.object(forKey: "enabled") == nil { store.set(!modules.isEmpty, forKey: "enabled") }
        store.set(imported, forKey: imports)
        store.set(true, forKey: done)
    }
}
