import Foundation
import CoreGraphics

var tests = 0
func expect(_ result: Bool, _ message: String) {
    tests += 1
    if !result { fatalError(message) }
}

let screens = [CGRect(x: 0, y: 0, width: 1920, height: 1080),
               CGRect(x: -1600, y: -200, width: 1600, height: 900)]
let icon = CGPoint(x: 780, y: 1040)
func candidate(_ p: CGPoint = icon, _ flags: CGEventFlags = []) -> DockClick? {
    DockClick(pid: 75, point: p, flags: flags, time: 10, screens: screens)
}
for p in [icon, CGPoint(x: 42, y: 530), CGPoint(x: 1840, y: 654),
          CGPoint(x: -1540, y: -160), CGPoint(x: -800, y: 645)] {
    expect(candidate(p) != nil, "dock candidate on either screen")
}
for p in [CGPoint(x: 840, y: 50), CGPoint(x: 540, y: 420), CGPoint(x: 2000, y: 200)] {
    expect(candidate(p) == nil, "reject non-dock location")
}
let down = candidate()!
for flag: CGEventFlags in [.maskControl, .maskShift, .maskAlternate, .maskCommand, .maskSecondaryFn] {
    expect(candidate(icon, flag) == nil, "modified down")
    expect(!down.matches(icon, flags: flag, at: 10.1), "modified up")
}
expect(down.matches(icon, flags: .maskAlphaShift, at: 10.05), "Caps Lock does not interfere")
expect(down.matches(CGPoint(x:783,y:1044), flags: [], at: 10.1), "minor shake")
expect(!down.matches(CGPoint(x:784,y:1044), flags: [], at: 10.1), "drag")
expect(!down.matches(icon, flags: [], at: 10.5), "long hold")
expect(!down.matches(icon, flags: [], at: 9), "out of order")
let original = URL(fileURLWithPath: "/Applications/One.app/")
expect(DockClick.sameIcon(original, URL(fileURLWithPath: "/Applications/./One.app")), "path normalization")
expect(!DockClick.sameIcon(original, URL(fileURLWithPath: "/Applications/Other.app")), "another app")
expect(!DockClick.sameIcon(original, URL(fileURLWithPath: "/Other/One.app")), "identical localized name")
expect(!DockClick.sameIcon(original, URL(string: "https://example.invalid/One.app")!), "non-file URL")

// 用模拟目标检查点击时序, 不访问实际窗口或发送系统输入.
let signal = DispatchSemaphore(value: 0)
let monitor = ClickMonitor<Int>(capture: { _ in 42 }, apply: { id, valid in
    if valid() && id == 42 { signal.signal() }
})
func release(_ front: pid_t? = 75) { monitor.end(icon, flags: [], at: 10.1, front: front) }
func received(within ms: Int = 185) -> Bool { signal.wait(timeout: .now() + .milliseconds(ms)) == .success }
monitor.begin(down)
release()
release()
expect(received(), "single click completes promptly")
expect(!received(), "only once")
monitor.begin(down)
release(32)
expect(!received(), "front app changed")
monitor.begin(down)
monitor.move(CGPoint(x: 800, y: 1010), flags: [], at: 10.04)
release()
expect(!received(), "drag returning to origin")
monitor.begin(down)
release()
monitor.cancel()
expect(!received(), "pause or sleep")
monitor.begin(down)
release()
monitor.begin(nil)
expect(!received(), "new click cancels previous")
monitor.begin(down)
release()
monitor.begin(down)
release()
expect(received() && !received(), "superseded work is discarded")
let empty = ClickMonitor<Int>(capture: { _ in nil }, apply: { _, _ in signal.signal() })
empty.begin(down)
empty.end(icon, flags: [], at: 10.1, front: 75)
expect(!received(), "no focused window")
let started = DispatchSemaphore(value: 0)
let proceed = DispatchSemaphore(value: 0)
let late = ClickMonitor<Int>(capture: { _ in 1 }, apply: { _, valid in
    started.signal()
    _ = proceed.wait(timeout: .now() + 1)
    if valid() { signal.signal() }
})
late.begin(down)
late.end(icon, flags: [], at: 10.1, front: 75)
expect(started.wait(timeout: .now() + 1) == .success, "lookup started")
late.cancel()
proceed.signal()
expect(!received(), "cancel during window check")


typealias List = WindowList<Int>
typealias Cycle = WindowCycle<Int>

struct SimulatedApp {
    var shown: [Int]
    var minimized: [Int] = []
    var cycle = Cycle()
    var state: List { List(shown: shown, minimized: minimized, focused: shown.first) }
    var direction: Direction { cycle.direction(for: state) }

    mutating func step() {
        let current = state
        let mode = direction
        guard let id = cycle.target(direction: mode, before: current, current: current) else { return }
        cycle.record(mode, current: current, changed: id)
        if mode == .fold {
            shown.removeAll { $0 == id }
            minimized.append(id)
        } else {
            minimized.removeAll { $0 == id }
            shown.insert(id, at: 0)
        }
    }

    mutating func nativeRestore() {
        if let id = minimized.popLast() { shown.insert(id, at: 0) }
    }
}

// VS Code 重新激活时由系统恢复首个窗口, 下一次单击应恢复另一个窗口.
var code = SimulatedApp(shown: [1,2])
code.step()
expect(code.shown == [2] && code.direction == .fold, "first single folds only focus")
code.step()
expect(code.shown.isEmpty && code.direction == .restore, "last fold changes direction")
code.nativeRestore()
expect(code.shown == [2] && code.direction == .restore, "native restoration while inactive")
code.step()
expect(code.shown == [1,2] && code.direction == .fold, "both windows restored before folding again")
code.step()
expect(code.shown == [2] && code.direction == .fold, "start folding again")
var upgraded = SimulatedApp(shown: [2], minimized: [1])
upgraded.step()
expect(upgraded.shown == [1,2], "recover a partial group left over from earlier version")

for count in [1,2,3,5,12] {
    let ids = Array(0..<count)
    var app = SimulatedApp(shown: ids)
    for remaining in (1...count).reversed() {
        expect(app.direction == .fold, "keep folding")
        app.step()
        expect(app.shown.count == remaining-1 && app.minimized.count == count-remaining+1, "exactly one folded")
    }
    for restored in 1...count {
        expect(app.direction == .restore, "keep restoring")
        app.step()
        expect(app.shown.count == restored && app.minimized.count == count-restored, "exactly one restored")
    }
    expect(app.shown == ids && app.direction == .fold, "restore original order and direction")
}

// 两次间隔很短但已分别完成的点击只能逐个处理窗口.
var quickApp = SimulatedApp(shown: [1,2,3,4])
let quick = ClickMonitor<Int>(capture: { _ in quickApp.shown.count }, apply: { count, valid in
    guard valid(), count == quickApp.shown.count else { return }
    quickApp.step()
    signal.signal()
})
for (index, expected) in [3,2].enumerated() {
    let time = 20.0 + Double(index) * 0.15
    quick.begin(DockClick(pid: 75, point: icon, flags: [], time: time, screens: screens))
    quick.end(icon, flags: [], at: time + 0.03, front: 75)
    expect(received() && quickApp.shown.count == expected, "each completed click changes only one window")
}
expect(!received(), "no delayed action")
let rejected = ClickMonitor<Int>(capture: { _ in 1 }, accepts: { _, _ in false },
                                 apply: { _, _ in signal.signal() })
rejected.begin(down)
rejected.end(CGPoint(x: 781, y: 1040), flags: [], at: 10.1, front: 75)
expect(!received(), "released over a different icon")

let old = List(shown: [1,2], minimized: [3], focused: 1)
let live = List(shown: [2,4], minimized: [3,5], focused: 2)
expect(Cycle().target(direction: .fold, before: old, current: live) == nil, "focus changed")
expect(Cycle().target(direction: .restore, before: old, current: live) == 3, "exclude new minimized window")
let closed = List(shown: [1,2], minimized: [5], focused: 1)
expect(Cycle().target(direction: .restore, before: old, current: closed) == nil, "closed before release")
let beforeNative = List(shown: [1], minimized: [2,3], focused: 1)
for mode in [Direction.fold, .restore] {
    expect(Cycle().target(direction: mode, before: beforeNative, current: old) == nil,
           "native restore already handled this click")
}

// 相同的最小化结果重复上报时, 窗口只应保留一份.
var animated = Cycle()
let twoOpen = List(shown: [1,2], minimized: [], focused: 1)
let afterNative = List(shown: [2], minimized: [1], focused: 2)
animated.record(.fold, current: twoOpen, changed: 1)
animated.record(.fold, current: twoOpen, changed: 1)
animated.record(.fold, current: afterNative, changed: 2)
expect(animated.stack == [1,2], "asynchronous minimize without duplicates")
expect(animated.direction(for: afterNative) == .restore, "restore after native activation")
animated.record(.restore, current: afterNative, changed: 1)
expect(animated.stack.isEmpty, "released window references")
var other = Cycle()
other.record(.fold, current: twoOpen, changed: 1)
expect(other.direction(for: afterNative) == .fold, "unrelated app keeps folding")
let allHidden = List(shown: [], minimized: [1,2], focused: nil)
other.record(.restore, current: allHidden)
expect(other.direction(for: afterNative) == .restore, "all hidden resets direction")
print("Dock \(tests)/\(tests) checks passed")
