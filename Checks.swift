import CoreGraphics
import Foundation

/// `KnockOpen --selftest` runs made-up vibrations through the detector and checks settings and shortcuts.
enum SelfTest {
    static func run() -> Bool {
        var passed = true
        func check<T: Equatable>(_ name: String, _ actual: T, _ expected: T) {
            let ok = actual == expected
            passed = passed && ok
            print(ok ? "  ok   \(name)" : "  FAIL \(name): got \(actual), expected \(expected)")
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

        let id = "C6BA4D19-BB16-43CC-B596-AA81BDC37285"
        let focus = AppleShortcut(id: id, name: "Focus (work)")
        check("list of shortcuts", ShortcutsTool.parse("Focus (work) (\(id))\nnot a shortcut\n"), [focus])

        let area = KeyCombo(keyCode: 21, flags: [.command, .shift, .capsLock], keyName: "4")
        check("key names", area.text, "⇧⌘4")
        check("key order", KeyPresser.events(for: area).map { keyCode(of: $0) }, [56, 55, 21, 21, 55, 56])
        check("keys held", KeyPresser.events(for: area).map { heldKeys(in: $0) }, [
            [.maskShift], [.maskShift, .maskCommand], [.maskShift, .maskCommand],
            [.maskShift, .maskCommand], [.maskShift], [],
        ])
        let arrow = KeyCombo(keyCode: 126, flags: [.control, .function, .numericPad], keyName: "")
        check("arrow name", arrow.text, "⌃↑")
        check("arrow flags", KeyPresser.events(for: arrow)[1].flags.contains([.maskControl, .maskSecondaryFn, .maskNumericPad]), true)

        var settings = AppSettings()
        settings.threshold = 0.2
        settings.actions = [2: .app(path: "/Applications/A.app"), 3: .keys(area), 4: .shortcut(focus)]
        let saved = (try? JSONEncoder().encode(settings)) ?? Data()
        check("settings saved and loaded", decode(saved), settings)

        var upgraded = AppSettings()
        upgraded.threshold = 0.2
        upgraded.actions = [4: .app(path: "/Applications/A.app")]
        let old = #"{"enabled":true,"threshold":0.2,"maxGap":0.45,"ignoreWhileTyping":true,"playSound":true,"appPaths":{"4":"/Applications/A.app"}}"#
        check("settings from version 1.0", decode(Data(old.utf8)), upgraded)
        return passed
    }

    private static func decode(_ data: Data) -> AppSettings? {
        return try? JSONDecoder().decode(AppSettings.self, from: data)
    }

    private static func keyCode(of event: CGEvent) -> Int64 {
        return event.getIntegerValueField(.keyboardEventKeycode)
    }

    private static func heldKeys(in event: CGEvent) -> CGEventFlags {
        return event.flags.intersection([.maskControl, .maskAlternate, .maskShift, .maskCommand])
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
