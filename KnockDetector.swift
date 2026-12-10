import Foundation

/// A finished group of knocks, such as a double knock.
struct KnockSequence: Sendable {
    let count: Int
    /// When the first knock landed, on the system uptime clock.
    let startTime: Double
}

/// Two one-pole high-pass stages. Removes gravity and slow movement, keeps sharp knocks.
struct HighPassFilter {
    private var primed = false
    private var lastInput = 0.0
    private var first = 0.0
    private var second = 0.0

    mutating func step(_ input: Double, coefficient: Double) -> Double {
        if !primed {
            primed = true
            lastInput = input
            return 0
        }
        let newFirst = coefficient * (first + input - lastInput)
        let newSecond = coefficient * (second + newFirst - first)
        lastInput = input
        first = newFirst
        second = newSecond
        return newSecond
    }
}

/// Turns raw accelerometer readings (in g) into knocks and groups of knocks.
/// Not thread safe: KnockEngine guards it with a lock.
final class KnockDetector {
    struct Output {
        /// Set when one knock has just ended: how hard it was, in g.
        var knockPeak: Double?
        /// Set when a group of knocks has just ended.
        var sequence: KnockSequence?
    }

    /// How hard a knock must be, in g, after gravity and slow movement are removed.
    var threshold = 0.15
    /// The longest pause, in seconds, between two knocks of the same group.
    var maxGap = 0.45
    /// Current vibration strength in g, for the meter.
    private(set) var level = 0.0

    private static let cutoffHz = 15.0
    private static let levelDecaySeconds = 0.02
    private static let minKnockSpacing = 0.09
    private static let longestKnock = 0.4
    private static let cooldown = 1.0
    private static let settleTime = 0.5

    private var sampleRate = 800.0
    private var highPass = 0.0
    private var levelDecay = 0.0
    private var rateWindowStart = 0.0
    private var rateCount = 0

    private var filterX = HighPassFilter()
    private var filterY = HighPassFilter()
    private var filterZ = HighPassFilter()

    private var lastTime = -1.0
    private var ignoreUntil = 0.0
    private var inKnock = false
    private var knockStart = 0.0
    private var knockPeak = 0.0
    private var sequenceStart = 0.0
    private var count = 0
    private var spoiled = false

    init() {
        updateCoefficients()
    }

    func process(x: Double, y: Double, z: Double, time: Double) -> Output {
        var output = Output()
        if lastTime < 0 || time - lastTime > 0.5 {
            restart(at: time)
        }
        lastTime = time
        measureRate(at: time)

        let dx = filterX.step(x, coefficient: highPass)
        let dy = filterY.step(y, coefficient: highPass)
        let dz = filterZ.step(z, coefficient: highPass)
        let strength = (dx * dx + dy * dy + dz * dz).squareRoot()
        level = max(strength, level * levelDecay)

        if time < ignoreUntil {
            return output
        }

        if inKnock {
            knockPeak = max(knockPeak, strength)
            let length = time - knockStart
            if length > Self.longestKnock {
                // A long rumble is the laptop being carried or shaken, not a knock.
                spoiled = true
            }
            if length >= Self.minKnockSpacing && level < threshold * 0.5 {
                inKnock = false
                output.knockPeak = knockPeak
            }
        } else if strength >= threshold {
            inKnock = true
            knockStart = time
            knockPeak = strength
            if count == 0 {
                sequenceStart = time
            }
            count += 1
        }

        if count > 0 && !inKnock && time - knockStart > maxGap {
            if !spoiled {
                output.sequence = KnockSequence(count: count, startTime: sequenceStart)
            }
            if count > 1 {
                ignoreUntil = time + Self.cooldown
            }
            count = 0
            spoiled = false
        }
        return output
    }

    private func restart(at time: Double) {
        filterX = HighPassFilter()
        filterY = HighPassFilter()
        filterZ = HighPassFilter()
        level = 0
        inKnock = false
        count = 0
        spoiled = false
        rateCount = 0
        ignoreUntil = time + Self.settleTime
    }

    /// Keeps the filters right if the sensor runs at a different speed than expected.
    private func measureRate(at time: Double) {
        if rateCount == 0 {
            rateWindowStart = time
        }
        rateCount += 1
        let span = time - rateWindowStart
        if span >= 1.0 {
            let measured = Double(rateCount - 1) / span
            if measured > 20 && abs(measured - sampleRate) > sampleRate * 0.15 {
                sampleRate = measured
                updateCoefficients()
            }
            rateCount = 0
        }
    }

    private func updateCoefficients() {
        let step = 1.0 / sampleRate
        let rc = 1.0 / (2.0 * Double.pi * Self.cutoffHz)
        highPass = rc / (rc + step)
        levelDecay = exp(-step / Self.levelDecaySeconds)
    }
}
