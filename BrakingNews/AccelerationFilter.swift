import Foundation
import simd

/// One motion reading, in the phone's own axes.
struct MotionSample {
    static let standardGravity = 9.80665  // m/s² per g

    var time: TimeInterval
    var gravity: SIMD3<Double>       // m/s², as estimated by iOS
    var acceleration: SIMD3<Double>  // m/s², gravity removed

    /// The same reading, but with another gravity removed from the raw acceleration.
    func replacingGravity(with other: SIMD3<Double>) -> MotionSample {
        MotionSample(time: time, gravity: other, acceleration: gravity + acceleration - other)
    }

    var horizontalAcceleration: SIMD3<Double> {
        let down = simd_normalize(gravity)
        return acceleration - simd_dot(acceleration, down) * down
    }
}

/// 1st order section (bilinear transform), applied to each component.
/// Gives both the low-pass output and its derivative.
struct FirstOrderSection {
    private var state: SIMD3<Double>

    /// Starts settled at `initial`.
    init(initial: SIMD3<Double>) {
        state = initial
    }

    /// `corner` is the section's -3 dB frequency, from `warpedCorner`.
    ///
    /// - lowPass: 1 / (1 + s/ω)
    /// - derivative: s / (1 + s/ω), the differentiator and the low-pass in one step
    mutating func process(_ x: SIMD3<Double>, corner g: Double, dt: Double)
        -> (lowPass: SIMD3<Double>, derivative: SIMD3<Double>) {
        let v = (x - state) * (g / (1 + g))
        let y = state + v
        state = y + v
        // s/(1 + s/ω) = ω·(1 - lowPass), where ω = 2g/dt after the bilinear transform.
        return (y, (x - y) * (2 * g / dt))
    }

    /// Prewarped, so that the digital filter's corner is exactly at `frequency`.
    static func warpedCorner(_ frequency: Double, dt: Double) -> Double {
        // Stay below the Nyquist frequency if samples arrive late.
        tan(.pi * min(frequency * dt, 0.45))
    }
}

enum FilterOrder: String, Codable {
    case first
    /// Critically damped: two equal 1st order sections in series.
    case second
}

/// The low-pass for the acceleration, then the differentiator with its own 1st order low-pass.
struct MotionFilter {
    struct Settings: Equatable, Codable {
        var order = FilterOrder.second
        // All cutoffs are the -3 dB frequency of the whole filter, in Hz.
        var firstOrderCutoff = 2.0
        var secondOrderCutoff = 2.0
        var joltCutoff = 2.0

        /// The cutoff of the filter in use.
        var activeCutoff: Double {
            get { order == .first ? firstOrderCutoff : secondOrderCutoff }
            set {
                if order == .first { firstOrderCutoff = newValue } else { secondOrderCutoff = newValue }
            }
        }
    }

    private var section1: FirstOrderSection
    private var section2: FirstOrderSection
    private var joltSection: FirstOrderSection

    init(initial: SIMD3<Double>) {
        section1 = FirstOrderSection(initial: initial)
        section2 = section1
        joltSection = section1
    }

    mutating func process(_ x: SIMD3<Double>, dt: Double, settings: Settings)
        -> (acceleration: SIMD3<Double>, jolt: SIMD3<Double>) {
        var g = FirstOrderSection.warpedCorner(settings.activeCutoff, dt: dt)
        var filtered: SIMD3<Double>
        switch settings.order {
        case .first:
            filtered = section1.process(x, corner: g, dt: dt).lowPass
        case .second:
            // Each section is only -1.5 dB at the cutoff, so its own corner is higher.
            g /= (2.0.squareRoot() - 1).squareRoot()
            filtered = section1.process(x, corner: g, dt: dt).lowPass
            filtered = section2.process(filtered, corner: g, dt: dt).lowPass
        }
        let joltCorner = FirstOrderSection.warpedCorner(settings.joltCutoff, dt: dt)
        return (filtered, joltSection.process(filtered, corner: joltCorner, dt: dt).derivative)
    }
}

/// The last seconds of motion, and the absolute acceleration and jolt computed from them.
struct MotionTrace {
    struct Point: Equatable {
        var time: TimeInterval
        var acceleration: Double  // m/s²
        var jolt: Double          // m/s³
    }

    static let span = 30.0
    /// Longer gaps restart the filter.
    private static let maximumGap = 0.1

    var settings = MotionFilter.Settings() {
        didSet { if settings != oldValue { recompute() } }
    }
    var horizontalOnly = false {
        didSet { if horizontalOnly != oldValue { recompute() } }
    }

    /// While set, this is subtracted from the raw acceleration instead of iOS's estimate.
    private(set) var lockedGravity: SIMD3<Double>?

    /// Locking stores the current gravity, in the phone's axes.
    var isGravityLocked: Bool {
        get { lockedGravity != nil }
        set {
            guard newValue != isGravityLocked else { return }
            lockedGravity = newValue ? samples.last?.gravity : nil
            recompute()
        }
    }

    private(set) var points: [Point] = []
    private var samples: [MotionSample] = []
    private var filter: MotionFilter?

    mutating func add(_ sample: MotionSample) {
        if let last = samples.last, sample.time <= last.time { return }
        points.append(compute(sample, after: samples.last))
        samples.append(sample)
        // Trim once per second rather than on every sample.
        if sample.time - samples[0].time > Self.span + 1 {
            let expired = samples.prefix { sample.time - $0.time > Self.span }.count
            samples.removeFirst(expired)
            points.removeFirst(expired)
        }
    }

    /// Applies changed settings to the whole graph, not only to new samples.
    private mutating func recompute() {
        filter = nil
        points.removeAll(keepingCapacity: true)
        for i in samples.indices {
            points.append(compute(samples[i], after: i > 0 ? samples[i - 1] : nil))
        }
    }

    private mutating func compute(_ measured: MotionSample, after previous: MotionSample?) -> Point {
        let sample = lockedGravity.map(measured.replacingGravity) ?? measured
        let input = horizontalOnly ? sample.horizontalAcceleration : sample.acceleration
        var output = (acceleration: input, jolt: SIMD3<Double>.zero)
        if let previous, sample.time - previous.time <= Self.maximumGap, filter != nil {
            output = filter!.process(input, dt: sample.time - previous.time, settings: settings)
        } else {
            filter = MotionFilter(initial: input)
        }
        return Point(time: sample.time,
                     acceleration: simd_length(output.acceleration),
                     jolt: simd_length(output.jolt))
    }
}
