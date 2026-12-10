import Foundation

/// Feeds sensor readings to the detector and passes on what it finds.
/// The callbacks run on the sensor thread and must be set before start().
final class KnockEngine: @unchecked Sendable {
    var onKnock: (@Sendable (Double) -> Void)?
    var onSequence: (@Sendable (KnockSequence) -> Void)?
    var onState: (@Sendable (SensorState) -> Void)?

    private let lock = NSLock()
    private let detector = KnockDetector()
    private let sensor = MotionSensor()
    private var strongest = 0.0

    func start() {
        sensor.onState = { [weak self] state in
            self?.onState?(state)
        }
        sensor.onSample = { [weak self] x, y, z, time in
            self?.receive(x, y, z, time)
        }
        sensor.start()
    }

    func setListening(_ on: Bool) {
        sensor.setListening(on)
    }

    func configure(threshold: Double, maxGap: Double) {
        lock.lock()
        detector.threshold = threshold
        detector.maxGap = maxGap
        lock.unlock()
    }

    /// The strongest vibration since the last call, in g.
    func takeStrongest() -> Double {
        lock.lock()
        defer { lock.unlock() }
        let value = strongest
        strongest = 0
        return value
    }

    private func receive(_ x: Double, _ y: Double, _ z: Double, _ time: Double) {
        lock.lock()
        let output = detector.process(x: x, y: y, z: z, time: time)
        strongest = max(strongest, detector.level)
        lock.unlock()

        if let peak = output.knockPeak {
            onKnock?(peak)
        }
        if let sequence = output.sequence {
            onSequence?(sequence)
        }
    }
}
