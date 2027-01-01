import simd
import XCTest
@testable import BrakingNews

final class AccelerationTests: XCTestCase {
    private let dt = 0.01

    /// Amplitudes of the outputs for a sine input of amplitude 1.
    private func gains(at frequency: Double, _ settings: MotionFilter.Settings) -> (acceleration: Double, jolt: Double) {
        var filter = MotionFilter(initial: .zero)
        let period = Int((1 / frequency / dt).rounded())
        var a = SIMD2<Double>.zero, j = SIMD2<Double>.zero
        for i in 0..<(period * 40) {
            let phase = 2 * .pi * frequency * Double(i) * dt
            let out = filter.process(SIMD3(sin(phase), 0, 0), dt: dt, settings: settings)
            // Correlate over whole periods, after settling.
            if i >= period * 20 {
                a += out.acceleration.x * SIMD2(cos(phase), sin(phase))
                j += out.jolt.x * SIMD2(cos(phase), sin(phase))
            }
        }
        let scale = 2 / Double(period * 20)
        return (simd_length(a) * scale, simd_length(j) * scale)
    }

    func testBothOrdersAreMinus3dBAtTheirCutoff() {
        for cutoff in [0.2, 2, 20] {
            var s = MotionFilter.Settings(order: .first, firstOrderCutoff: cutoff, secondOrderCutoff: 5)
            XCTAssertEqual(gains(at: cutoff, s).acceleration, 0.5.squareRoot(), accuracy: 0.001)
            s = MotionFilter.Settings(order: .second, firstOrderCutoff: 5, secondOrderCutoff: cutoff)
            XCTAssertEqual(gains(at: cutoff, s).acceleration, 0.5.squareRoot(), accuracy: 0.001)
        }
    }

    func testRollOffMatchesOrder() {
        // A decade above the cutoff.
        let first = gains(at: 2, .init(order: .first, firstOrderCutoff: 0.2)).acceleration
        let second = gains(at: 2, .init(order: .second, secondOrderCutoff: 0.2)).acceleration
        XCTAssertEqual(first, 1 / 101.0.squareRoot(), accuracy: 0.001)
        XCTAssertEqual(second, 1 / (1 + 100 * (2.0.squareRoot() - 1)), accuracy: 0.001)
    }

    func testJoltIsFilteredAccelerationTimesOmegaAndOwnLowPass() {
        // At 1 Hz: jolt = |filtered| * 2πf, reduced by 3 dB at the jolt cutoff.
        for order in [FilterOrder.first, .second] {
            let g = gains(at: 1, .init(order: order, joltCutoff: 1))
            XCTAssertEqual(g.jolt / g.acceleration, 2 * .pi * 0.5.squareRoot(), accuracy: 0.01)
        }
    }

    func testRampGivesConstantJolt() {
        for order in [FilterOrder.first, .second] {
            var trace = MotionTrace()
            trace.settings.order = order
            for i in 0..<500 {
                trace.add(MotionSample(time: Double(i) * dt, gravity: SIMD3(0, 0, -1),
                                       acceleration: SIMD3(1.8, 0, 2.4) * Double(i) * dt))
            }
            XCTAssertEqual(trace.points.last!.jolt, 3, accuracy: 1e-6)
        }
    }

    func testSecondOrderStepDoesNotOvershoot() {
        var filter = MotionFilter(initial: .zero)
        var last = 0.0
        for _ in 0..<300 {
            let out = filter.process(SIMD3(1, 0, 0), dt: dt, settings: .init()).acceleration.x
            XCTAssertGreaterThanOrEqual(out, last)
            XCTAssertLessThanOrEqual(out, 1 + 1e-12)
            last = out
        }
        XCTAssertEqual(last, 1, accuracy: 1e-6)
    }

    func testEachOrderKeepsItsOwnCutoff() {
        var s = MotionFilter.Settings()
        s.activeCutoff = 7
        s.order = .first
        XCTAssertEqual(s.activeCutoff, 2)
        s.activeCutoff = 0.5
        s.order = .second
        XCTAssertEqual(s.activeCutoff, 7)
        XCTAssertEqual(s.firstOrderCutoff, 0.5)
    }

    func testVerticalRemovalInAnyOrientation() {
        for angle in [0.0, 0.7, 1.6, 3.0] {
            let phone = simd_quatd(angle: angle, axis: simd_normalize(SIMD3(1, 2, -3)))
            var trace = MotionTrace()
            for i in 0..<100 {
                trace.add(MotionSample(time: Double(i) * dt, gravity: phone.act(SIMD3(0, 0, -1)),
                                       acceleration: phone.act(SIMD3(3, 0, 4))))
            }
            XCTAssertEqual(trace.points.last!.acceleration, 5, accuracy: 1e-9)
            trace.horizontalOnly = true
            XCTAssertEqual(trace.points.last!.acceleration, 3, accuracy: 1e-9)
        }
    }

    func testLockedGravityRemovesOvershootAfterBraking() {
        // Imitates an estimate that slowly follows the raw acceleration.
        let gravity = SIMD3(0, 0, -MotionSample.standardGravity)
        var estimate = gravity
        func brake(_ trace: inout MotionTrace, _ range: Range<Int>, _ braking: Double) {
            for i in range {
                let raw = gravity + SIMD3(0, braking, 0)
                estimate += 0.002 * (raw - estimate)
                trace.add(MotionSample(time: Double(i) * dt, gravity: estimate, acceleration: raw - estimate))
            }
        }
        var trace = MotionTrace()
        brake(&trace, 0..<200, 0)
        var locked = trace
        locked.isGravityLocked = true
        let start = estimate
        brake(&trace, 200..<600, 3)
        brake(&trace, 600..<800, 0)
        estimate = start
        brake(&locked, 200..<600, 3)
        XCTAssertEqual(locked.points.last!.acceleration, 3, accuracy: 0.001)
        brake(&locked, 600..<800, 0)

        XCTAssertGreaterThan(trace.points.last!.acceleration, 0.5)
        XCTAssertEqual(locked.points.last!.acceleration, 0, accuracy: 0.001)

        // Unlocking returns to exactly the old behavior.
        locked.isGravityLocked = false
        XCTAssertEqual(locked.points, trace.points)
    }

    func testSettingsApplyToWholeGraph() {
        func sample(_ i: Int) -> MotionSample {
            MotionSample(time: Double(i) * dt, gravity: SIMD3(0, 0, -1),
                         acceleration: SIMD3(sin(Double(i) * 0.3), 0, 0))
        }
        let settings = MotionFilter.Settings(order: .first, firstOrderCutoff: 7, joltCutoff: 4)
        var changed = MotionTrace(), fresh = MotionTrace()
        fresh.settings = settings
        for i in 0..<1000 { changed.add(sample(i)); fresh.add(sample(i)) }
        changed.settings = settings
        XCTAssertEqual(changed.points, fresh.points)
        for i in 1000..<5000 { changed.add(sample(i)) }
        XCTAssertTrue((3000...3101).contains(changed.points.count))
    }

    func testAxisWarp() {
        for warp in [0.0, 1.5, 4] {
            XCTAssertEqual(MotionGraph.height(of: 0, warp: warp), 0)
            XCTAssertEqual(MotionGraph.height(of: 10, warp: warp), 1, accuracy: 1e-12)
            XCTAssertEqual(MotionGraph.height(of: 25, warp: warp), 1, accuracy: 1e-12)
        }
        XCTAssertEqual(MotionGraph.height(of: 5, warp: 0), atan(0.5) / atan(1), accuracy: 1e-12)
        XCTAssertEqual(MotionGraph.height(of: 2, warp: 4), atan(3.2) / atan(16), accuracy: 1e-12)
    }

    func testCutoutColorsMatchTheAxis() {
        for (colorMax, warp) in [(1.0, 0.0), (5, 2), (10, 4)] {
            let stops = MotionGraph.colorStops(colorMax: colorMax, warp: warp)
            XCTAssertEqual(stops.map(\.location), stops.map(\.location).sorted())
            XCTAssertEqual(stops.first!.location, 0)
            // Halfway to the maximum is the middle color, at that value's height.
            XCTAssertEqual(stops[32].location, MotionGraph.height(of: colorMax / 2, warp: warp), accuracy: 1e-12)
            XCTAssertEqual(stops[32].color, Turbo.colors[128])
            XCTAssertEqual(stops.last!.location, MotionGraph.height(of: colorMax, warp: warp), accuracy: 1e-12)
            XCTAssertEqual(stops.last!.color, Turbo.colors[255])
        }
    }

    @MainActor
    func testSettingsAreRestoredExceptGravityLock() throws {
        let suite = "BrakingNewsTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = MotionModel(defaults: defaults)
        XCTAssertEqual(first.trace.settings, MotionFilter.Settings())
        XCTAssertFalse(first.trace.horizontalOnly)
        first.trace.add(MotionSample(time: 0, gravity: SIMD3(0, 0, -9.8), acceleration: .zero))
        first.trace.settings = .init(order: .first, firstOrderCutoff: 0.7, secondOrderCutoff: 9, joltCutoff: 4)
        first.trace.horizontalOnly = true
        first.trace.isGravityLocked = true
        first.saveSettings()

        let second = MotionModel(defaults: defaults)
        XCTAssertEqual(second.trace.settings, first.trace.settings)
        XCTAssertTrue(second.trace.horizontalOnly)
        XCTAssertFalse(second.trace.isGravityLocked)
    }

    func testTurbo() {
        // Reference entries of the published table: first, middle, last.
        for (x, expected) in [(0.0, SIMD3(0.190, 0.072, 0.232)), (0.5, SIMD3(0.573, 0.987, 0.413)),
                              (1.0, SIMD3(0.480, 0.016, 0.011))] {
            XCTAssertLessThan(simd_reduce_max(abs(Turbo.rgb(x) - expected)), 0.15, "\(x)")
        }
        XCTAssertEqual(Turbo.index(3), 255)
        XCTAssertEqual(Turbo.index(0), 0)
    }
}
