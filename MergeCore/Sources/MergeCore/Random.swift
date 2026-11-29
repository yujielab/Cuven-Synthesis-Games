// Deterministic random numbers and the 10-piece drop bag.

/// SplitMix64: tiny, fast, deterministic on every platform.
public struct SplitMix64: Equatable, Codable, Sendable {
    public var state: UInt64

    public init(seed: UInt64) { state = seed }

    // Encoded as a decimal string: JSON numbers above 2^53 lose precision in JavaScript.
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self), let v = UInt64(s) {
            state = v
        } else {
            state = try c.decode(UInt64.self)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(String(state))
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform integer in 0..<bound.
    public mutating func nextInt(_ bound: Int) -> Int {
        precondition(bound > 0)
        return Int(next() % UInt64(bound))
    }

    /// Uniform double in [0, 1).
    public mutating func nextDouble() -> Double {
        Double(next() >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }
}

/// Deals drop tiers from shuffled bags of 10: tier 1 x3, 2 x3, 3 x2, 4 x1, 5 x1.
/// Every `bubbleEveryBags`-th bag swaps its smallest piece for a rainbow bubble (tier 0).
/// With `escalate`, later bags lean towards bigger pieces so the jar fills up.
public struct Bag: Equatable, Codable, Sendable {
    public static let template: [Int] = [1, 1, 1, 2, 2, 2, 3, 3, 4, 5]
    public static let escalation: [[Int]] = [
        [1, 1, 1, 2, 2, 2, 3, 3, 4, 5],
        [1, 1, 2, 2, 2, 3, 3, 4, 4, 5],
        [1, 2, 2, 3, 3, 3, 4, 4, 5, 5],
    ]

    public var rng: SplitMix64
    public var pending: [Int]
    public var bagsDealt: Int
    public var bubbleEveryBags: Int
    public var escalate: Bool = false
    /// The piece being aimed and the one after it (both visible).
    public private(set) var current: Int
    public private(set) var next: Int

    public init(seed: UInt64, bubbleEveryBags: Int = 0, escalate: Bool = false) {
        rng = SplitMix64(seed: seed)
        pending = []
        bagsDealt = 0
        self.bubbleEveryBags = bubbleEveryBags
        self.escalate = escalate
        current = 1
        next = 1
        current = draw()
        next = draw()
    }

    private mutating func refill() {
        var b = escalate ? Bag.escalation[min(bagsDealt, Bag.escalation.count - 1)] : Bag.template
        bagsDealt += 1
        if bubbleEveryBags > 0 && bagsDealt % bubbleEveryBags == 0 {
            b[0] = 0
        }
        // Fisher-Yates
        for i in stride(from: b.count - 1, to: 0, by: -1) {
            let j = rng.nextInt(i + 1)
            b.swapAt(i, j)
        }
        // Never open a match with a bubble in hand.
        if bagsDealt == 1, let k = b.lastIndex(of: 0), k >= b.count - 2 {
            b.swapAt(k, 0)
        }
        pending = b
    }

    private mutating func draw() -> Int {
        if pending.isEmpty { refill() }
        return pending.removeLast()
    }

    /// Swap the two visible pieces (players may drop either one).
    public mutating func swapCurrentAndNext() {
        swap(&current, &next)
    }

    /// Consumes the current piece and returns it.
    @discardableResult
    public mutating func take() -> Int {
        let t = current
        current = next
        next = draw()
        return t
    }
}
