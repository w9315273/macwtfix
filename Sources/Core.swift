import Foundation
import CoreGraphics

// 只匹配设置中向用户开放的四种修饰键.
struct Modifiers: OptionSet, Codable, Hashable {
    let rawValue: UInt64
    init(rawValue: UInt64) { self.rawValue = rawValue }
    init(flags: CGEventFlags) { self = Modifiers(rawValue: flags.rawValue).intersection(.supported) }
    static let shift = Self(rawValue: CGEventFlags.maskShift.rawValue)
    static let control = Self(rawValue: CGEventFlags.maskControl.rawValue)
    static let option = Self(rawValue: CGEventFlags.maskAlternate.rawValue)
    static let command = Self(rawValue: CGEventFlags.maskCommand.rawValue)
    static let supported: Self = [.shift, .control, .option, .command]
    static let choices: [Self] = [
        .shift, .command, .control, .option, [.control, .option], [.control, .shift],
        [.option, .shift], [.command, .shift], [.command, .control], [.command, .option],
        [.control, .option, .shift], [.control, .shift, .command], [.option, .shift, .command],
        [.control, .option, .command], .supported
    ]
    var symbols: String {
        [(Self.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .filter { contains($0.0) }.map(\.1).joined()
    }
}

struct Shortcut: Codable, Hashable {
    let code: UInt16
    let modifiers: Modifiers
    let key: String
    init(_ code: UInt16, _ modifiers: Modifiers, _ key: String) {
        self.code = code
        self.modifiers = modifiers
        self.key = key
    }
    var label: String { modifiers.symbols + key }
}

enum Action: Hashable, Codable {
    case unassigned, back, forward, missionControl, appExpose, exitOrMinimize, minimize, previousTab, nextTab, ignore
    case shortcut(Shortcut)

    static let options: [Action] = [.back, .forward, .missionControl, .exitOrMinimize, .appExpose, .minimize, .previousTab, .nextTab, .ignore]
    var title: String {
        switch self {
        case .unassigned: return "选择操作..."
        case .back: return "返回"
        case .forward: return "前进"
        case .missionControl: return "调度中心"
        case .exitOrMinimize: return "退出调度中心或最小化"
        case .appExpose: return "App Exposé"
        case .minimize: return "最小化窗口"
        case .previousTab: return "上一个标签页"
        case .nextTab: return "下一个标签页"
        case .ignore: return "禁用按键"
        case .shortcut(let value): return value.label
        }
    }
    var shortcut: Shortcut? {
        switch self {
        case .appExpose: return Shortcut(125, .control, "↓")
        case .back: return Shortcut(33, .command, "[")
        case .forward: return Shortcut(30, .command, "]")
        case .minimize: return Shortcut(46, .command, "M")
        case .previousTab: return Shortcut(48, [.control, .shift], "⇥")
        case .nextTab: return Shortcut(48, .control, "⇥")
        case .shortcut(let value): return value
        default: return nil
        }
    }
}

enum GestureKind: String, Codable, CaseIterable {
    case click = "点按", hold = "按住"
    case dragUp = "向上拖动", dragDown = "向下拖动", dragLeft = "向左拖动", dragRight = "向右拖动"

    var isDrag: Bool { self != .click && self != .hold }
}

// Quartz 纵轴朝下. 按起点和终点计算, 途中转弯和事件合并都不影响最终方向.
struct ButtonMotion {
    static let minimumDistance: CGFloat = 12
    let origin: CGPoint

    func direction(at point: CGPoint) -> GestureKind? {
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        guard max(abs(dx), abs(dy)) >= Self.minimumDistance else { return nil }
        if abs(dx) >= abs(dy) { return dx < 0 ? .dragLeft : .dragRight }
        return dy < 0 ? .dragUp : .dragDown
    }
}

struct ButtonBinding: Identifiable, Codable, Equatable {
    // 界面按键从 1 计数, 只在事件入口换算系统编号.
    var number: Int
    var kind: GestureKind
    var action: Action
    var id: Int {
        let kinds = GestureKind.allCases
        return number * kinds.count + (kinds.firstIndex(of: kind) ?? 0)
    }
}

enum Smoothness: String, CaseIterable, Codable {
    case off = "关闭", normal = "常规", soft = "柔和"
}
enum Speed: String, CaseIterable, Codable {
    case slow = "慢", medium = "中", fast = "快"
    var factor: Double {
        switch self { case .slow: return 0.65; case .medium: return 1; case .fast: return 1.7 }
    }
}
enum WheelMode: String, Codable, CaseIterable {
    case horizontal = "水平滚动", zoom = "放大或缩小", fast = "快速滚动", precision = "精准滚动"
    var symbol: String {
        switch self {
        case .horizontal: return "arrow.left.and.right"
        case .zoom: return "plus.magnifyingglass"
        case .fast: return "forward.fill"
        case .precision: return "scope"
        }
    }
}

struct Preferences: Codable, Equatable {
    var reverse = true
    var smooth = Smoothness.normal
    var speed = Speed.medium
    var slowPrecision = false
    var modifiers: [WheelMode: Modifiers] = [
        .horizontal: .shift, .zoom: .command, .fast: .control, .precision: .option
    ]
    // 沿用秒存储以兼容旧配置, 滑块以整数毫秒取整.
    static let holdRange = 200.0...2000.0
    static let holdStep = 50.0
    var holdTime = 0.35
    var holdMilliseconds: Double {
        get { (holdTime * 1000).rounded() }
        set {
            let step = (newValue / Self.holdStep).rounded() * Self.holdStep
            holdTime = min(Self.holdRange.upperBound, max(Self.holdRange.lowerBound, step)) / 1000
        }
    }
    var buttons: [ButtonBinding] = [
        .init(number: 4, kind: .click, action: .back),
        .init(number: 4, kind: .hold, action: .missionControl),
        .init(number: 5, kind: .click, action: .forward),
        .init(number: 5, kind: .hold, action: .shortcut(Shortcut(46, .command, "M")))
    ]
    mutating func setModifier(_ newValue: Modifiers, for mode: WheelMode) {
        if let other = modifiers.first(where: { $0.value == newValue })?.key, other != mode {
            modifiers[other] = modifiers[mode]
        }
        modifiers[mode] = newValue.isEmpty ? nil : newValue
    }
    func mode(for keys: Modifiers) -> WheelMode? {
        keys.isEmpty ? nil : modifiers.first { $0.value == keys }?.key
    }
    func action(_ number: Int, _ kind: GestureKind) -> Action? {
        guard number >= 3 else { return nil }
        return buttons.first { $0.number == number && $0.kind == kind && $0.action != .unassigned }?.action
    }
    mutating func addBinding(_ row: ButtonBinding) {
        guard row.number >= 3, !buttons.contains(where: { $0.id == row.id }) else { return }
        buttons.append(row)
        buttons.sort { $0.id < $1.id }
    }
}

// 按下时固定配置. 有拖动绑定时, 长按到时仍可改向, 所以等到松开再执行.
struct Press {
    let start: TimeInterval
    let limit: TimeInterval
    private let click: Action?
    private let hold: Action?
    private let motion: ButtonMotion
    private let directions: [ButtonBinding]
    private(set) var didHold = false
    var needsHoldTimer: Bool { hold != nil && directions.isEmpty }

    init?(number: Int, at time: TimeInterval, prefs: Preferences, location: CGPoint = .zero) {
        guard number >= 3 else { return nil }
        click = prefs.action(number, .click)
        hold = prefs.action(number, .hold)
        directions = prefs.buttons.filter { $0.number == number && $0.kind.isDrag && $0.action != .unassigned }
        guard click != nil || hold != nil || !directions.isEmpty else { return nil }
        motion = ButtonMotion(origin: location)
        start = time
        limit = prefs.holdTime
    }
    mutating func held() -> Action? {
        guard needsHoldTimer, !didHold, let hold else { return nil }
        didHold = true
        return hold
    }
    func released(at time: TimeInterval, location: CGPoint = .zero) -> Action? {
        guard !didHold else { return nil }
        if !directions.isEmpty, let direction = motion.direction(at: location) {
            // 未绑定的方向不能误触短按或长按.
            return directions.first { $0.kind == direction }?.action
        }
        if let hold, time >= start + limit { return hold }
        return click
    }
}

struct WheelSample {
    var lines: Int64
    var fixed: Double
    var points: Int64
    var horizontal: Bool
    var continuous: Bool
    var phased: Bool
    var modifiers: Modifiers
    var invertedBySystem: Bool
    var isWheel: Bool {
        !continuous && !phased && !horizontal && (lines != 0 || fixed != 0)
    }
    var signedLines: Double { fixed != 0 ? fixed : Double(lines) }
    var signedPoints: Double { points == 0 ? signedLines * 10 : Double(points) }
}
