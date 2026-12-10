import Foundation

/// `KnockOpen --selftest` runs made-up vibrations through the detector.
enum SelfTest {
    static func run() -> Bool {
        var passed = true
        func check(_ name: String, _ actual: [Int], _ expected: [Int]) {
            let ok = actual == expected
            passed = passed && ok
            print("  \(ok ? "ok  " : "FAIL") \(name): got \(actual), expected \(expected)")
        }

        check("still laptop", groups(seconds: 5, knocks: []), [])
        check("single knock", groups(seconds: 4, knocks: [2.0]), [1])
        check("double knock", groups(seconds: 4, knocks: [2.0, 2.25]), [2])
        check("triple knock", groups(seconds: 4, knocks: [2.0, 2.2, 2.45]), [3])
        check("four knocks", groups(seconds: 4, knocks: [2.0, 2.2, 2.4, 2.6]), [4])
        check("two separate knocks", groups(seconds: 6, knocks: [2.0, 3.5]), [1, 1])
        check("knocks too soft", groups(seconds: 4, knocks: [2.0, 2.25], strength: 0.08), [])
        check("slow movement", groups(seconds: 5, knocks: [], swayG: 0.5, swayHz: 2), [])
        check("long shaking", groups(seconds: 5, knocks: [], swayG: 0.6, swayHz: 30, swayFrom: 2, swayTo: 3.5), [])
        check("slower sensor", groups(seconds: 5, knocks: [3.0, 3.25], rate: 200), [2])
        return passed
    }

    /// Returns the size of each group of knocks the detector reports.
    private static func groups(
        seconds: Double,
        knocks: [Double],
        strength: Double = 0.6,
        rate: Double = 800,
        swayG: Double = 0,
        swayHz: Double = 0,
        swayFrom: Double = 0,
        swayTo: Double = .infinity
    ) -> [Int] {
        let detector = KnockDetector()
        var random: UInt32 = 12345
        var found: [Int] = []

        for i in 0..<Int(seconds * rate) {
            let t = Double(i) / rate
            random = random &* 1664525 &+ 1013904223
            let unit: Double = Double(random >> 16) / 65535.0
            let noise: Double = (unit - 0.5) * 0.006

            var z: Double = noise - 1.0
            for knock in knocks where t >= knock {
                // A 60 Hz ring that dies away, like a knuckle on the case.
                let age: Double = t - knock
                let fade: Double = exp(-age / 0.015)
                let ring: Double = cos(2.0 * Double.pi * 60.0 * age)
                z += strength * fade * ring
            }
            var x: Double = noise
            if t >= swayFrom && t < swayTo {
                let angle: Double = 2.0 * Double.pi * swayHz * t
                x += swayG * sin(angle)
            }

            let output = detector.process(x: x, y: 0, z: z, time: 100 + t)
            if let sequence = output.sequence {
                found.append(sequence.count)
            }
        }
        return found
    }
}

/// `KnockOpen --probe` reads the real sensor for a few seconds.
enum Probe {
    private final class Tally: @unchecked Sendable {
        private let lock = NSLock()
        private var samples = 0
        private var state: SensorState = .starting

        func addSample() {
            lock.lock()
            samples += 1
            lock.unlock()
        }

        func set(_ newState: SensorState) {
            lock.lock()
            state = newState
            lock.unlock()
        }

        func read() -> (samples: Int, state: SensorState) {
            lock.lock()
            defer { lock.unlock() }
            return (samples, state)
        }
    }

    static func run() -> Bool {
        let tally = Tally()
        let sensor = MotionSensor()
        sensor.onSample = { _, _, _, _ in tally.addSample() }
        sensor.onState = { state in tally.set(state) }
        sensor.start()

        let seconds = 5.0
        Thread.sleep(forTimeInterval: seconds)
        let result = tally.read()
        if result.samples > 0 {
            print("  Motion sensor works: about \(Int(Double(result.samples) / seconds)) readings per second.")
            return true
        }
        print("  \(result.state.text)")
        return false
    }
}
