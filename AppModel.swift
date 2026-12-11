import AppKit
import Combine
import Foundation
import ServiceManagement
import UniformTypeIdentifiers

/// Everything the user can configure. Saved in the app's preferences.
struct AppSettings: Codable, Equatable {
    var enabled = true
    var threshold = 0.15
    var maxGap = 0.45
    var ignoreWhileTyping = true
    var playSound = true
    /// Number of knocks -> what to do.
    var actions: [Int: KnockAction] = [:]

    private static let storageKey = "settings"

    static func load() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return saved
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: AppSettings.storageKey)
        }
    }
}

extension AppSettings {
    private enum OldKeys: String, CodingKey {
        case appPaths
    }

    /// Anything missing or unreadable keeps its default, so an update never wipes the rest.
    init(from decoder: Decoder) throws {
        self.init()
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            return (try? saved.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        enabled = read(.enabled, enabled)
        threshold = read(.threshold, threshold)
        maxGap = read(.maxGap, maxGap)
        ignoreWhileTyping = read(.ignoreWhileTyping, ignoreWhileTyping)
        playSound = read(.playSound, playSound)
        actions = read(.actions, actions)

        // Version 1.0 could only open apps.
        if !saved.contains(.actions) {
            let old = try decoder.container(keyedBy: OldKeys.self)
            let paths = (try? old.decodeIfPresent([Int: String].self, forKey: .appPaths)) ?? [:]
            actions = paths.mapValues { KnockAction.app(path: $0) }
        }
    }
}

/// Converts between g and 0...1 positions on a logarithmic scale.
struct LogScale {
    let low: Double
    let high: Double

    /// The range of knock strengths the user can pick from.
    static let threshold = LogScale(low: 0.03, high: 1.0)
    /// The range the meter shows.
    static let meter = LogScale(low: 0.005, high: 2.0)

    func position(of value: Double) -> Double {
        let clamped = min(max(value, low), high)
        return log(clamped / low) / log(high / low)
    }

    func value(at position: Double) -> Double {
        return low * pow(high / low, position)
    }
}

enum CalibrationState: Equatable {
    case idle
    case getReady
    case listening(Int)
    case finished(String)
}

/// Kept apart from AppModel so the moving meter does not redraw the whole window.
@MainActor
final class Meter: ObservableObject {
    @Published var level = 0.0
}

@MainActor
final class AppModel: ObservableObject {
    static let knockCounts = [2, 3, 4]
    static let calibrationKnocks = 5

    @Published var settings: AppSettings {
        didSet {
            if settings != oldValue {
                applySettings()
            }
        }
    }
    @Published private(set) var sensorState: SensorState = .starting
    @Published private(set) var lastEvent = "No knocks yet"
    @Published private(set) var calibration: CalibrationState = .idle
    @Published private(set) var opensAtLogin = false
    @Published private(set) var shortcuts: [AppleShortcut] = []
    @Published private(set) var canPressKeys = KeyPresser.isAllowed
    /// The number of knocks whose keys are being recorded.
    @Published private(set) var recordingCount: Int?

    let meter = Meter()

    private let engine = KnockEngine()
    private let recorder = KeyRecorder()
    private var meterTimer: Timer?
    private var calibrationPeaks: [Double] = []
    private var calibrationRun = 0

    init() {
        settings = AppSettings.load()
        opensAtLogin = SMAppService.mainApp.status == .enabled
        connectEngine()
        applySettings()
        engine.start()
    }

    // MARK: Engine

    private func connectEngine() {
        engine.onState = { [weak self] state in
            DispatchQueue.main.async { [weak self] in
                self?.sensorState = state
            }
        }
        engine.onKnock = { [weak self] peak in
            DispatchQueue.main.async { [weak self] in
                self?.handleKnock(peak)
            }
        }
        engine.onSequence = { [weak self] sequence in
            DispatchQueue.main.async { [weak self] in
                self?.handleSequence(sequence)
            }
        }
    }

    private func applySettings() {
        settings.save()
        var threshold = settings.threshold
        if case .listening = calibration {
            threshold = LogScale.threshold.low
        }
        engine.configure(threshold: threshold, maxGap: settings.maxGap)
        engine.setListening(settings.enabled)
    }

    private func handleSequence(_ sequence: KnockSequence) {
        guard settings.enabled, sequence.count > 1, recordingCount == nil else { return }
        switch calibration {
        case .getReady, .listening: return
        case .idle, .finished: break
        }

        let sinceFirstKnock = ProcessInfo.processInfo.systemUptime - sequence.startTime
        if settings.ignoreWhileTyping && InputActivity.secondsSinceLast() < sinceFirstKnock + 0.3 {
            lastEvent = "Ignored \(sequence.count) knocks because you were typing or clicking"
            return
        }
        guard let action = settings.actions[sequence.count] else {
            lastEvent = "Heard \(sequence.count) knocks, but nothing is set for that"
            return
        }
        lastEvent = "Heard \(sequence.count) knocks, \(describe(action))"
        if settings.playSound {
            NSSound(named: "Pop")?.play()
        }
        perform(action)
    }

    // MARK: Actions

    private func describe(_ action: KnockAction) -> String {
        switch action {
        case .app(let path): return "opening \(AppModel.appName(path))"
        case .keys(let combo): return "pressing \(combo.text)"
        case .shortcut(let shortcut): return "running \(currentName(of: shortcut))"
        }
    }

    private func perform(_ action: KnockAction) {
        switch action {
        case .app(let path): openApp(at: path)
        case .keys(let combo): pressKeys(combo)
        case .shortcut(let shortcut): runShortcut(shortcut)
        }
    }

    func test(_ action: KnockAction) {
        guard case .keys(let combo) = action, KeyPresser.isAllowed else {
            perform(action)
            return
        }
        // The keys go to whichever app is in front, which right now is KnockOpen.
        lastEvent = "Pressing \(combo.text) in 3 seconds. Switch to the app you want to try it in."
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self = self else { return }
            self.lastEvent = "Pressed \(combo.text)"
            self.perform(action)
        }
    }

    func setAction(_ action: KnockAction, for count: Int) {
        settings.actions[count] = action
    }

    func removeAction(for count: Int) {
        settings.actions[count] = nil
    }

    /// Catches up with changes made in System Settings or the Shortcuts app.
    func refresh() {
        canPressKeys = KeyPresser.isAllowed
        ShortcutsTool.list { [weak self] shortcuts in
            DispatchQueue.main.async { [weak self] in
                self?.shortcuts = shortcuts
            }
        }
    }

    // MARK: Keyboard shortcuts

    func startRecording(for count: Int) {
        recordingCount = count
        recorder.start { [weak self] combo in
            guard let self = self else { return }
            self.recordingCount = nil
            if let combo = combo {
                self.setAction(.keys(combo), for: count)
            }
        }
    }

    func stopRecording() {
        recorder.stop()
        if recordingCount != nil {
            recordingCount = nil
        }
    }

    private func pressKeys(_ combo: KeyCombo) {
        canPressKeys = KeyPresser.isAllowed
        guard canPressKeys else {
            lastEvent = "Could not press \(combo.text). Allow KnockOpen in System Settings > Privacy & Security > Accessibility."
            return
        }
        KeyPresser.press(combo)
    }

    // MARK: Apple Shortcuts

    /// The shortcut may have been renamed since it was chosen.
    func currentName(of shortcut: AppleShortcut) -> String {
        return shortcuts.first { $0.id == shortcut.id }?.name ?? shortcut.name
    }

    private func runShortcut(_ shortcut: AppleShortcut) {
        let name = currentName(of: shortcut)
        ShortcutsTool.run(shortcut) { [weak self] problem in
            guard let problem = problem else { return }
            DispatchQueue.main.async { [weak self] in
                self?.lastEvent = "Could not run \(name): \(problem)"
            }
        }
    }

    // MARK: Apps

    static func appName(_ path: String) -> String {
        return URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    func openApp(at path: String) {
        let name = AppModel.appName(path)
        guard FileManager.default.fileExists(atPath: path) else {
            lastEvent = "\(name) is no longer at \(path). Choose it again."
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] _, error in
            guard let reason = error?.localizedDescription else { return }
            DispatchQueue.main.async { [weak self] in
                self?.lastEvent = "Could not open \(name): \(reason)"
            }
        }
    }

    func chooseApp(for count: Int) {
        let panel = NSOpenPanel()
        panel.title = "Choose the app to open"
        panel.prompt = "Choose"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [UTType.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            setAction(.app(path: url.path), for: count)
        }
    }

    // MARK: Calibration

    func startCalibration() {
        calibrationRun += 1
        let run = calibrationRun
        calibrationPeaks = []
        calibration = .getReady

        Task { @MainActor [weak self] in
            // Let the bump from clicking the button die away first.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self = self, self.calibrationRun == run else { return }
            self.calibration = .listening(0)
            self.applySettings()

            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard self.calibrationRun == run, case .listening = self.calibration else { return }
            self.finishCalibration("Only heard \(self.calibrationPeaks.count) knocks in 20 seconds, so nothing changed. Try knocking harder.")
        }
    }

    private func handleKnock(_ peak: Double) {
        guard case .listening = calibration else { return }
        calibrationPeaks.append(peak)
        if calibrationPeaks.count < AppModel.calibrationKnocks {
            calibration = .listening(calibrationPeaks.count)
            return
        }
        // Half the typical knock leaves room for lighter ones.
        let typical = calibrationPeaks.sorted()[calibrationPeaks.count / 2]
        let scale = LogScale.threshold
        calibration = .idle
        settings.threshold = min(max(typical * 0.5, scale.low), scale.high)
        finishCalibration("Done. Sensitivity now matches your knock.")
    }

    private func finishCalibration(_ message: String) {
        calibrationRun += 1
        calibration = .finished(message)
        applySettings()
    }

    // MARK: Meter

    func setMeterRunning(_ on: Bool) {
        meterTimer?.invalidate()
        meterTimer = nil
        guard on else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateMeter()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func updateMeter() {
        let level = max(engine.takeStrongest(), meter.level * 0.85)
        if abs(level - meter.level) > 0.0005 {
            meter.level = level
        }
    }

    // MARK: Login

    func setOpensAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            lastEvent = "Could not change the login setting: \(error.localizedDescription)"
        }
        let status = SMAppService.mainApp.status
        opensAtLogin = status == .enabled
        if status == .requiresApproval {
            lastEvent = "Allow KnockOpen in System Settings > General > Login Items"
        }
    }
}

enum InputActivity {
    /// Seconds since the last key press or click. Needs no permission.
    static func secondsSinceLast() -> Double {
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown]
        var shortest = Double.greatestFiniteMagnitude
        for type in types {
            let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type)
            shortest = min(shortest, seconds)
        }
        return shortest
    }
}
