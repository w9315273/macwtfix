struct WindowList<ID: Hashable> {
    let shown: [ID]
    let minimized: [ID]
    let focused: ID?

    func restoredSince(_ before: Self) -> Bool {
        !Set(before.minimized).isDisjoint(with: shown)
    }
}

enum Direction { case fold, restore }

struct WindowCycle<ID: Hashable> {
    // 启动时若应用已有部分窗口收起, 优先恢复这些窗口.
    private var next = Direction.restore
    private(set) var stack: [ID] = []

    func direction(for windows: WindowList<ID>) -> Direction {
        if windows.minimized.isEmpty { return .fold }
        if windows.shown.isEmpty { return .restore }
        return next
    }

    func target(direction: Direction, before: WindowList<ID>, current: WindowList<ID>) -> ID? {
        // Dock 已经恢复过一个窗口时, 这次点击就已完成.
        guard !current.restoredSince(before) else { return nil }
        switch direction {
        case .fold:
            guard let id = before.focused, id == current.focused,
                  before.shown.contains(id), current.shown.contains(id) else { return nil }
            return id
        case .restore:
            let hidden = Set(current.minimized).intersection(before.minimized)
            return stack.last(where: hidden.contains) ?? current.minimized.first(where: hidden.contains)
        }
    }

    mutating func record(_ direction: Direction, current: WindowList<ID>, changed: ID? = nil) {
        var hidden = Set(current.minimized)
        // 动画期间窗口状态可能滞后, 每个窗口在恢复顺序中最多出现一次.
        stack.removeAll { !hidden.contains($0) || $0 == changed }
        if let changed {
            if direction == .fold {
                hidden.insert(changed)
                stack.append(changed)
            } else {
                hidden.remove(changed)
            }
        }
        if hidden.isEmpty { next = .fold }
        else if hidden.isSuperset(of: current.shown) { next = .restore }
        else { next = direction }
    }
}
