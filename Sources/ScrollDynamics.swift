import Foundation

// 按滚轮刻度计算, 避开系统已加速的像素位移.
struct WheelStep: Equatable {
    let amount: Int
    let horizontal: Bool
    let driveTime: Double
    let mode: Smoothness
    var brake = false
}

enum ScrollResult: Equatable {
    case pass
    case zoom(inward: Bool)
    case lines(reverse: Bool, horizontal: Bool)
    case lineStep(amount: Int, horizontal: Bool)
    case pixels(amount: Int, horizontal: Bool)
    case smooth(WheelStep)
}

struct WheelCadence {
    // 以整次快拨为单位取样指数曲线. 到顶后复用末档, 不让自由滚轮逐格倍增.
    private static let gains = [1.0, 1.33, 2.00, 3.38, 6.20, 11.96, 23.73]
    private var last: Double?
    private var positive = false
    private var keys: Modifiers = []
    private var intervals: [Double] = []
    private var start = 0.0
    private var ticks = 0
    private var flicks = 0

    mutating func resolve(_ sample: WheelSample, _ prefs: Preferences, at time: Double) -> ScrollResult {
        guard sample.isWheel else {
            if sample.continuous || sample.phased || sample.horizontal || sample.signedPoints != 0 { reset() }
            return .pass
        }
        let forward = sample.signedLines > 0
        let same = forward == positive && keys == sample.modifiers
        let gap = same ? time - (last ?? -.infinity) : Double.infinity
        let high = prefs.smooth == .soft
        let quick = high ? 1.0 / 12 : 1.0 / 16
        let warmup = high ? 1 : 2
        let wasBoosted = flicks > warmup
        let mean = ticks > 1 ? ((last ?? start) - start) / Double(ticks - 1) : .infinity
        let wasFlick = ticks >= 3 && mean <= quick
        // 手指重新落到滚轮上时可能只停顿约 100ms. 稳定转动的滚轮不会形成这种间隔.
        let lifted = wasFlick && gap >= 0.090 && gap >= 3 * mean
        let boundary = gap > 0.160 || lifted
        if gap <= 0 || boundary || (flicks > 0 && gap > quick) {
            // 连同换指的时间一起判断速度, 避免边读边滚时把相隔较远的短拨串起来.
            let linked = boundary && wasFlick && gap <= (high ? 0.600 : 0.375)
                && time - start <= Double(ticks) * quick
            flicks = linked ? min(flicks + 1, Self.gains.count - 1 + warmup) : 0
            intervals = [0.160]
            start = time
            ticks = 0
        } else {
            intervals.append(max(0.001, gap))
            if intervals.count > 3 { intervals.removeFirst() }
        }
        ticks += 1
        // 第一格保留原始距离, 等第二格确认手指还在快拨, 避免单格微调时跳页.
        let level = ticks == 1 ? 0 : max(0, flicks - warmup)
        let gain = Self.gains[level]
        let brake = (wasBoosted && flicks == 0) || (last != nil && keys != sample.modifiers)
        positive = forward
        keys = sample.modifiers
        last = time
        let average = intervals.reduce(0, +) / Double(intervals.count)
        return ScrollPolicy.resolve(sample, prefs, slow: gap > 0.18 && abs(sample.signedLines) <= 1.1,
                                    interval: average, gain: gain, tickInterval: gap, brake: brake)
    }

    mutating func reset() { self = WheelCadence() }
}

enum ScrollPolicy {
    static func resolve(_ input: WheelSample, _ prefs: Preferences, slow: Bool,
                        interval: Double = 0.16, gain: Double = 1,
                        tickInterval: Double = .infinity, brake: Bool = false, byLine: Bool = false) -> ScrollResult {
        guard input.isWheel else { return .pass }
        let mode = prefs.mode(for: input.modifiers)
        guard input.modifiers.isEmpty || mode != nil else { return .pass }
        if mode == .zoom {
            return .zoom(inward: (input.signedLines > 0) != input.invertedBySystem)
        }

        let horizontal = mode == .horizontal
        let precise = mode == .precision || (mode == nil && prefs.slowPrecision && slow)
        let positive = (input.signedLines > 0) != prefs.reverse
        let sign = positive ? 1 : -1
        // 行式视图可能将每一帧都计为一行. 一次刻度只发一次, 忽略系统已放大的像素数.
        if byLine {
            // 按绑定的动作选择行数, 换键后快速和精准的步长跟随动作.
            let lines: Int
            switch mode {
            case .fast: lines = 10
            case .precision, .horizontal: lines = 1
            default: lines = 5
            }
            return .lineStep(amount: sign * lines, horizontal: horizontal)
        }
        if prefs.smooth == .off || precise {
            let multiplier = prefs.speed.factor * (precise ? 0.25 : mode == .fast ? 3 : 1)
            if multiplier == 1 { return .lines(reverse: prefs.reverse, horizontal: horizontal) }
            let n = max(1, min(4096, abs(input.signedPoints) * multiplier).rounded())
            return .pixels(amount: sign * Int(n), horizontal: horizontal)
        }

        // 常规优先短程控制, 柔和独立调整单格距离及减速时长.
        let high = prefs.smooth == .soft
        let range: ClosedRange<Double>
        switch (high, prefs.speed) {
        case (false, .slow):   range = 30...90
        case (false, .medium): range = 60...120
        case (false, .fast):   range = 120...180
        case (true, .slow):    range = 60...120
        case (true, .medium):  range = 90...180
        case (true, .fast):    range = 150...240
        }
        let gap = min(0.160, max(0.001, interval))
        let rate = 1 / max(0.015, gap)
        let cadence = (rate - 6.25) / (1 / 0.015 - 6.25)
        let span = range.upperBound - range.lowerBound
        let pixels = (range.lowerBound + span * cadence) * gain * (mode == .fast ? 3 : 1)
        // 连拨时放宽速度上限, 用真实间隔限制每格距离, 避免刚换指时高估时间.
        let ceiling = mode == .fast ? min(96_000, 24_000 * gain) : min(60_000, 12_000 * gain)
        let elapsed = gain > 1 ? min(gap, max(0.001, tickInterval)) : gap
        let budget = max(1, min(pixels, elapsed * ceiling))
        let drive = high ? 0.220 : 0.180 - 0.070 * expm1(4 * (0.160 - gap) / 0.159) / expm1(4)
        return .smooth(WheelStep(amount: sign * Int(budget.rounded()), horizontal: horizontal,
                                 driveTime: drive, mode: prefs.smooth, brake: brake))
    }
}

// 先匀速, 再按 dv/dt = -k * v^p 减速. 从停止速度反推, 保证减速恰好消耗剩余位移.
struct ScrollPath {
    let distance: Double
    let start: Double
    let cruise: Double
    let coast: Double
    let speed: Double
    private let coefficient: Double
    private let power: Double
    private static let stop = 30.0

    init(distance: Double, start: Double, driveTime: Double, mode: Smoothness) {
        self.distance = max(0, distance)
        self.start = start
        let high = mode == .soft
        let q = high ? 0.3 : 0.0  // 1 - p
        let r = 1 + q
        // 短程沿用原手感. 远距离缩短推送时间, 并按速度反推减速系数以限制滑行时长.
        let shortest = high ? 0.075 : 0.058
        let drive = self.distance <= 600 ? driveTime : shortest + (driveTime - shortest) * 600 / self.distance
        let desired = self.distance / max(0.001, drive)
        let coastLimit = 0.50 + 0.17 * min(1, 600 / max(1, self.distance))
        let k = high ? max(40, (pow(desired, q) - pow(Self.stop, q)) / (q * coastLimit))
                     : max(23, log(max(1, desired / Self.stop)) / 0.24)
        coefficient = k
        power = q
        let stopTerm = pow(Self.stop, r)
        let maxSpeed = pow(self.distance * k * r + stopTerm, 1 / r)
        speed = min(desired, maxSpeed)
        if speed <= Self.stop {
            cruise = driveTime
            coast = 0
        } else {
            let brakingDistance = (pow(speed, r) - stopTerm) / (k * r)
            cruise = max(0, (self.distance - brakingDistance) / speed)
            coast = q == 0 ? log(speed / Self.stop) / k :
                (pow(speed, q) - pow(Self.stop, q)) / (k * q)
        }
    }

    var duration: Double { cruise + coast }
    func remaining(at time: Double) -> Double {
        let elapsed = time - start
        if elapsed <= 0 { return distance }
        if elapsed >= duration { return 0 }
        if elapsed <= cruise { return max(0, distance - speed * elapsed) }
        let t = elapsed - cruise
        if power == 0 {
            return max(0, (speed * exp(-coefficient * t) - Self.stop) / coefficient)
        }
        let r = 1 + power
        let v = pow(max(0, pow(speed, power) - power * coefficient * t), 1 / power)
        return max(0, (pow(v, r) - pow(Self.stop, r)) / (coefficient * r))
    }
}

// 沿用未取整的连续位置修正目标, 每帧只对累计输出取整一次.
struct ScrollStream {
    private(set) var path: ScrollPath?
    private(set) var goal = 0
    private(set) var sent = 0
    private(set) var sign = 1
    private(set) var horizontal = false
    private(set) var mode = Smoothness.off
    private var lastSample = 0.0
    var complete: Bool { sent == goal }

    func accepts(_ step: WheelStep) -> Bool {
        path == nil || (!step.brake && step.horizontal == horizontal && (step.amount > 0) == (sign > 0) && mode == step.mode)
    }

    mutating func append(_ step: WheelStep, at time: Double) {
        if !accepts(step) { self = ScrollStream() }
        let when = max(time, lastSample)
        let carry = path?.remaining(at: when) ?? 0
        horizontal = step.horizontal
        sign = step.amount > 0 ? 1 : -1
        mode = step.mode
        let amount = abs(step.amount)
        goal += amount
        path = ScrollPath(distance: carry + Double(amount), start: when, driveTime: step.driveTime, mode: step.mode)
    }

    mutating func advance(to time: Double) -> Int {
        guard let path, time >= lastSample else { return 0 }
        lastSample = time
        let next = min(goal, max(sent, Int((Double(goal) - path.remaining(at: time)).rounded())))
        let delta = next - sent
        sent = next
        return delta * sign
    }
}
