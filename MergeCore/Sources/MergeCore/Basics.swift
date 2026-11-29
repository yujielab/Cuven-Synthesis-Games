// Basic math, tier table and jar configuration shared by every mode.

public struct Vec2: Equatable, Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Vec2(0, 0)

    @inline(__always) public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    @inline(__always) public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    @inline(__always) public static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    @inline(__always) public static func += (a: inout Vec2, b: Vec2) { a.x += b.x; a.y += b.y }
    @inline(__always) public static func -= (a: inout Vec2, b: Vec2) { a.x -= b.x; a.y -= b.y }
    @inline(__always) public func dot(_ b: Vec2) -> Double { x * b.x + y * b.y }
    @inline(__always) public var lengthSquared: Double { x * x + y * y }
    @inline(__always) public var length: Double { lengthSquared.squareRoot() }
}

/// Tier data. Tiers are 1-based (1...12).
public enum Tier {
    public static let count = 12
    public static let maxDropTier = 5
    /// Body-circle diameters in jar units (x1.17 per tier, tier 12 is 56% of the jar width).
    public static let diameters: [Double] = [36, 42, 49, 58, 67, 79, 92, 108, 126, 148, 173, 202]

    @inline(__always) public static func radius(_ tier: Int) -> Double { diameters[tier - 1] * 0.5 }

    /// Score value: doubles every tier, so merging two of your own keeps the total,
    /// and merging an opponent's piece moves its value to you.
    @inline(__always) public static func value(_ tier: Int) -> Int { 1 << (tier - 1) }

    @inline(__always) public static func mass(_ tier: Int) -> Double {
        let r = radius(tier)
        return r * r
    }
}

/// Fixed logical jar shared by every device; views only scale it.
public struct JarConfig: Equatable, Codable, Sendable {
    public var width: Double = 360
    public var height: Double = 600
    /// Body circles whose top is above this line are in danger / overflow.
    public var dangerLineY: Double = 540
    /// Centre height of the piece being aimed.
    public var spawnY: Double = 566
    public var gravity: Double = 1500
    public var restitution: Double = 0.12
    public var friction: Double = 0.45
    public var substeps: Int = 3
    public var velocityIterations: Int = 6
    public var positionIterations: Int = 3
    /// Scales every character size relative to the jar. Versus uses bigger
    /// characters so the shared jar actually fills up within a match.
    public var sizeScale: Double = 1

    public init() {}

    public init(sizeScale: Double) {
        self.sizeScale = sizeScale
    }

    /// Body-circle radius of a tier in this jar (tier 0 = rainbow bubble).
    @inline(__always) public func radius(_ tier: Int) -> Double {
        (tier == 0 ? 20 : Tier.radius(tier)) * sizeScale
    }

    public static let standard = JarConfig()

    /// Cheaper settings used by the AI for look-ahead.
    public static var fast: JarConfig {
        var c = JarConfig()
        c.substeps = 2
        c.velocityIterations = 4
        c.positionIterations = 2
        return c
    }

    public func clampDropX(_ x: Double, tier: Int) -> Double {
        let r = radius(tier)
        return min(max(x, r + 1), width - r - 1)
    }
}

/// Owner ids. Solo play always uses seat 0.
public enum Seat {
    public static func other(_ seat: Int) -> Int { 1 - seat }
}
