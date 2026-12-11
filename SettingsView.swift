import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel

    private var sensitivity: Binding<Double> {
        Binding(
            get: { 1.0 - LogScale.threshold.position(of: model.settings.threshold) },
            set: { model.settings.threshold = LogScale.threshold.value(at: 1.0 - $0) }
        )
    }

    private var opensAtLogin: Binding<Bool> {
        Binding(
            get: { model.opensAtLogin },
            set: { model.setOpensAtLogin($0) }
        )
    }

    private var needsPermission: Bool {
        return !model.canPressKeys && model.settings.actions.values.contains { $0.isKeys }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Listen for knocks", isOn: $model.settings.enabled)
                SensorRow(state: model.sensorState)
                Text(model.lastEvent)
                    .foregroundStyle(.secondary)
            }

            Section("When you knock") {
                ForEach(AppModel.knockCounts, id: \.self) { count in
                    ActionRow(model: model, count: count)
                }
                if needsPermission {
                    PermissionRow()
                }
            }

            Section("Sensitivity") {
                MeterView(meter: model.meter, threshold: model.settings.threshold)
                Text("Knock on the laptop or the desk. A knock counts when the bar passes the red line.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Slider(value: sensitivity, in: 0...1) {
                    Text("Sensitivity")
                } minimumValueLabel: {
                    Text("Hard")
                } maximumValueLabel: {
                    Text("Light")
                }
                CalibrationRow(model: model)
            }

            Section("Behavior") {
                Picker("Time between knocks", selection: $model.settings.maxGap) {
                    Text("Short").tag(0.30)
                    Text("Normal").tag(0.45)
                    Text("Long").tag(0.70)
                }
                Toggle("Ignore knocks while typing or clicking", isOn: $model.settings.ignoreWhileTyping)
                Toggle("Play a sound", isOn: $model.settings.playSound)
                Toggle("Open KnockOpen at login", isOn: opensAtLogin)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 690)
    }
}

struct SensorRow: View {
    let state: SensorState

    private var color: Color {
        switch state {
        case .running: return .green
        case .starting, .paused: return .gray
        case .notFound, .failed: return .red
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
            Text(state.text)
        }
    }
}

struct ActionRow: View {
    @ObservedObject var model: AppModel
    let count: Int

    private var action: KnockAction? {
        return model.settings.actions[count]
    }

    var body: some View {
        HStack(spacing: 8) {
            Text("\(count) knocks")
                .frame(width: 64, alignment: .leading)
            if model.recordingCount == count {
                Text("Press the keys you want…")
                    .foregroundStyle(Color.accentColor)
                Spacer()
                Button("Cancel") { model.stopRecording() }
            } else {
                if let action = action {
                    ActionLabel(model: model, action: action)
                    Spacer()
                    Button("Test") { model.test(action) }
                } else {
                    Text("Nothing yet")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                menu
            }
        }
    }

    private var menu: some View {
        Menu(action == nil ? "Choose" : "Change") {
            Button("Open an App…") { model.chooseApp(for: count) }
            Menu("Press Keys") {
                Button("Record Keys…") { model.startRecording(for: count) }
                Divider()
                ForEach(KeyPreset.all) { preset in
                    Button("\(preset.title)  \(preset.combo.text)") {
                        model.setAction(.keys(preset.combo), for: count)
                    }
                }
            }
            Menu("Run a Shortcut") {
                if model.shortcuts.isEmpty {
                    Text("No shortcuts found")
                }
                ForEach(model.shortcuts) { shortcut in
                    Button(shortcut.name) { model.setAction(.shortcut(shortcut), for: count) }
                }
                Divider()
                Button("Open the Shortcuts App") { model.openApp(at: "/System/Applications/Shortcuts.app") }
            }
            if action != nil {
                Divider()
                Button("Remove") { model.removeAction(for: count) }
            }
        }
        .fixedSize()
    }
}

struct ActionLabel: View {
    @ObservedObject var model: AppModel
    let action: KnockAction

    var body: some View {
        switch action {
        case .app(let path):
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 20, height: 20)
            Text(AppModel.appName(path))
                .lineLimit(1)
        case .keys(let combo):
            Image(systemName: "keyboard")
                .frame(width: 20, height: 20)
            Text(combo.text)
                .lineLimit(1)
        case .shortcut(let shortcut):
            Image(systemName: "square.stack.3d.up.fill")
                .frame(width: 20, height: 20)
            Text(model.currentName(of: shortcut))
                .lineLimit(1)
        }
    }
}

struct PermissionRow: View {
    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("To press keys, KnockOpen must be on under Accessibility. If it's already on, remove it with the – button and add it again.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Allow…") { KeyPresser.askForPermission() }
        }
    }
}

struct CalibrationRow: View {
    @ObservedObject var model: AppModel

    private var message: String {
        switch model.calibration {
        case .idle:
            return "Or knock \(AppModel.calibrationKnocks) times and let KnockOpen set it."
        case .getReady:
            return "Get ready…"
        case .listening(let heard):
            return "Knock now: \(heard) of \(AppModel.calibrationKnocks)"
        case .finished(let result):
            return result
        }
    }

    private var isBusy: Bool {
        switch model.calibration {
        case .getReady, .listening: return true
        case .idle, .finished: return false
        }
    }

    var body: some View {
        HStack {
            Text(message)
            Spacer()
            Button("Calibrate") { model.startCalibration() }
                .disabled(isBusy || model.sensorState != .running)
        }
    }
}

struct MeterView: View {
    @ObservedObject var meter: Meter
    let threshold: Double

    var body: some View {
        GeometryReader { area in
            let levelWidth = area.size.width * CGFloat(LogScale.meter.position(of: meter.level))
            let lineOffset = area.size.width * CGFloat(LogScale.meter.position(of: threshold))
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.secondary.opacity(0.18))
                RoundedRectangle(cornerRadius: 4)
                    .fill(meter.level >= threshold ? Color.green : Color.accentColor)
                    .frame(width: levelWidth)
                Rectangle()
                    .fill(Color.red)
                    .frame(width: 2)
                    .offset(x: lineOffset)
            }
        }
        .frame(height: 16)
        .accessibilityLabel("Vibration strength")
    }
}
