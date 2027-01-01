import CoreMotion
import Observation
import os

@MainActor @Observable
final class MotionModel {
    var trace = MotionTrace()
    private(set) var errorMessage: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var rateSamples = 0
    @ObservationIgnored private var rateStart: TimeInterval = 0


    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "filterSettings"),
           let settings = try? JSONDecoder().decode(MotionFilter.Settings.self, from: data) {
            trace.settings = settings
        }
        trace.horizontalOnly = defaults.bool(forKey: "horizontalOnly")
    }

    /// The gravity lock is left out on purpose: it is only valid until the phone is moved.
    func saveSettings() {
        defaults.set(try? JSONEncoder().encode(trace.settings), forKey: "filterSettings")
        defaults.set(trace.horizontalOnly, forKey: "horizontalOnly")
    }

    func start() {
        #if targetEnvironment(simulator)
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.trace.add(SimulatedRide.sample(at: ProcessInfo.processInfo.systemUptime))
            }
        }
        #else
        guard manager.isDeviceMotionAvailable else {
            errorMessage = "This device has no motion sensors."
            return
        }
        guard !manager.isDeviceMotionActive else { return }
        // Shorter than any iPhone supports: iOS then uses the shortest interval it can.
        manager.deviceMotionUpdateInterval = 0.001
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, error in
            MainActor.assumeIsolated {
                if let motion {
                    self?.trace.add(MotionSample(motion))
                    self?.logSampleRate(motion.timestamp)
                    if self?.errorMessage != nil { self?.errorMessage = nil }
                } else if let error {
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
        #endif
    }

    /// Logs the rate that iOS really delivers, once, to the Xcode console.
    private func logSampleRate(_ time: TimeInterval) {
        rateSamples += 1
        if rateSamples == 1 {
            rateStart = time
        } else if rateSamples == 501 {
            let rate = 500 / (time - rateStart)
            Logger().notice("Motion sample rate: \(rate, format: .fixed(precision: 1)) Hz")
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        manager.stopDeviceMotionUpdates()
    }
}

extension MotionSample {
    init(_ m: CMDeviceMotion) {
        time = m.timestamp
        gravity = Self.standardGravity * SIMD3(m.gravity.x, m.gravity.y, m.gravity.z)
        acceleration = Self.standardGravity
            * SIMD3(m.userAcceleration.x, m.userAcceleration.y, m.userAcceleration.z)
    }
}

#if targetEnvironment(simulator)
/// A made-up, repeating 20 s ride, since the Simulator has no motion sensors.
private enum SimulatedRide {
    static func sample(at time: TimeInterval) -> MotionSample {
        let t = time.truncatingRemainder(dividingBy: 20)
        func pulse(_ start: Double, _ length: Double, _ ramp: Double, _ peak: Double) -> Double {
            peak * max(0, min(1, (t - start) / ramp, (start + length - t) / ramp))
        }
        let forward = pulse(1, 4, 1.5, 0.12) - pulse(12, 2.5, 0.4, 0.45)
        let side = pulse(6, 4, 1.5, 0.18)
        let noise = { Double.random(in: -0.05...0.05) }
        // Upright phone: x is sideways, y is up, z points at the driver.
        return MotionSample(time: time,
                            gravity: SIMD3(0, -MotionSample.standardGravity, 0),
                            acceleration: MotionSample.standardGravity
                                * SIMD3(side + noise(), noise(), -forward + noise()))
    }
}
#endif
