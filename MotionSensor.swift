import Foundation
import IOKit
import IOKit.hid

enum SensorState: Equatable, Sendable {
    case starting
    case running
    case paused
    case notFound
    case failed(String)

    var text: String {
        switch self {
        case .starting: return "Connecting to the motion sensor…"
        case .running: return "Motion sensor working"
        case .paused: return "Paused"
        case .notFound: return "No motion sensor found in this Mac"
        case .failed(let reason): return reason
        }
    }
}

private let reportCallback: IOHIDReportCallback = { context, _, _, _, _, report, length in
    guard let context = context else { return }
    let sensor = Unmanaged<MotionSensor>.fromOpaque(context).takeUnretainedValue()
    sensor.handle(report, length: length)
}

/// Reads the accelerometer built into Apple silicon MacBooks.
/// Apple does not document this sensor, so a macOS update could change it.
/// Lives for as long as the app does, which the C callback relies on.
final class MotionSensor: @unchecked Sendable {
    /// x, y, z in g, then the time on the system uptime clock. Called on the sensor thread.
    var onSample: (@Sendable (Double, Double, Double, Double) -> Void)?
    /// Called on the sensor thread.
    var onState: (@Sendable (SensorState) -> Void)?

    private static let bufferSize = 4096
    private static let vendorUsagePage = 0xFF00
    private static let accelerometerUsage = 3
    private static let unitsPerG = 65536.0

    private let lock = NSLock()
    private var listening = true

    // Only touched on the sensor thread.
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: MotionSensor.bufferSize)
    private var lastSampleTime = 0.0
    private var samplesThisSession = 0
    private var reportedState: SensorState?

    func start() {
        let thread = Thread { [self] in
            self.threadMain()
        }
        thread.name = "KnockOpen motion sensor"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    func setListening(_ on: Bool) {
        lock.lock()
        listening = on
        lock.unlock()
    }

    private var isListening: Bool {
        lock.lock()
        defer { lock.unlock() }
        return listening
    }

    private static var now: Double {
        return ProcessInfo.processInfo.systemUptime
    }

    private func threadMain() {
        while true {
            autoreleasepool {
                if isListening {
                    runSession()
                } else {
                    report(.paused)
                    Thread.sleep(forTimeInterval: 0.25)
                }
            }
        }
    }

    /// Reads the sensor until listening is switched off or the readings stop.
    private func runSession() {
        guard let service = findAccelerometer() else {
            report(.notFound)
            Thread.sleep(forTimeInterval: 10)
            return
        }
        defer { IOObjectRelease(service) }

        guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service) else {
            report(.failed("macOS would not connect to the motion sensor."))
            Thread.sleep(forTimeInterval: 5)
            return
        }

        wakeSensor(service)
        let openResult = IOHIDDeviceOpen(device, 0)
        if openResult != 0 {
            report(.failed(Self.explain(openResult)))
            Thread.sleep(forTimeInterval: 5)
            return
        }
        defer { IOHIDDeviceClose(device, 0) }

        let mode: CFRunLoopMode = CFRunLoopMode.defaultMode
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, Self.bufferSize, reportCallback, context)
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), mode.rawValue)
        defer { IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), mode.rawValue) }
        wakeSensor(service)

        samplesThisSession = 0
        lastSampleTime = Self.now
        var wokeEverything = false

        while isListening {
            let result = CFRunLoopRunInMode(mode, 0.25, false)
            if result == .finished {
                Thread.sleep(forTimeInterval: 0.25)
            }
            let silence = Self.now - lastSampleTime
            if samplesThisSession > 0 && silence < 1.0 {
                report(.running)
            }
            if silence > 1.5 && !wokeEverything {
                wokeEverything = true
                wakeEverySensor()
            }
            if silence > 4.0 {
                report(.failed("The motion sensor is not sending readings. Retrying…"))
                return
            }
        }
    }

    fileprivate func handle(_ report: UnsafeMutablePointer<UInt8>, length: Int) {
        // 22-byte report: three little-endian Int32 values at bytes 6, 10 and 14.
        guard length >= 18 else { return }
        let x = Self.axis(report, at: 6)
        let y = Self.axis(report, at: 10)
        let z = Self.axis(report, at: 14)
        let time = Self.now
        samplesThisSession += 1
        lastSampleTime = time
        onSample?(x, y, z, time)
    }

    private static func axis(_ report: UnsafeMutablePointer<UInt8>, at offset: Int) -> Double {
        var bits: UInt32 = 0
        for i in 0..<4 {
            let byte = UInt32(report[offset + i])
            bits |= byte << UInt32(8 * i)
        }
        return Double(Int32(bitPattern: bits)) / unitsPerG
    }

    private func report(_ state: SensorState) {
        if state == reportedState { return }
        reportedState = state
        onState?(state)
    }

    // MARK: Finding and waking the sensor

    /// The caller releases the returned service.
    private func findAccelerometer() -> io_service_t? {
        var found: io_service_t?
        forEachService("AppleSPUHIDDevice") { service in
            if found != nil { return }
            let page = Self.number(service, "PrimaryUsagePage")
            let usage = Self.number(service, "PrimaryUsage")
            if page == Self.vendorUsagePage && usage == Self.accelerometerUsage {
                IOObjectRetain(service)
                found = service
            }
        }
        return found
    }

    /// The sensor sleeps until its driver is told to report.
    private func wakeSensor(_ device: io_service_t) {
        var current = device
        IOObjectRetain(current)
        for _ in 0..<4 {
            if IOObjectConformsTo(current, "AppleSPUHIDDriver") != 0 {
                Self.turnOn(current)
                IOObjectRelease(current)
                return
            }
            var parent: io_registry_entry_t = 0
            let result = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            if result != 0 {
                wakeEverySensor()
                return
            }
            current = parent
        }
        IOObjectRelease(current)
        wakeEverySensor()
    }

    private func wakeEverySensor() {
        forEachService("AppleSPUHIDDriver") { service in
            Self.turnOn(service)
        }
    }

    private static func turnOn(_ driver: io_service_t) {
        let properties: [(String, Int32)] = [
            ("SensorPropertyReportingState", 1),
            ("SensorPropertyPowerState", 1),
            ("ReportInterval", 1000),
        ]
        for (key, value) in properties {
            _ = IORegistryEntrySetCFProperty(driver, key as CFString, NSNumber(value: value))
        }
    }

    private func forEachService(_ className: String, _ body: (io_service_t) -> Void) {
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator)
        guard result == 0 else { return }
        defer { IOObjectRelease(iterator) }
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { return }
            body(service)
            IOObjectRelease(service)
        }
    }

    private static func number(_ service: io_service_t, _ key: String) -> Int? {
        guard let property = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0) else {
            return nil
        }
        return (property.takeRetainedValue() as? NSNumber)?.intValue
    }

    private static func explain(_ result: IOReturn) -> String {
        let code = UInt32(bitPattern: result)
        switch code {
        case 0xE000_02E2:
            return "macOS blocked the motion sensor. Turn on KnockOpen in System Settings > Privacy & Security > Input Monitoring, then reopen it."
        case 0xE000_02C1:
            return "macOS only lets an administrator read the motion sensor (error e00002c1)."
        case 0xE000_02C5:
            return "Another app is using the motion sensor. Quit it and KnockOpen will retry."
        default:
            return "Could not open the motion sensor (error \(String(code, radix: 16)))."
        }
    }
}
