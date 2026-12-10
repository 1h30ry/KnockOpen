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

    var body: some View {
        Form {
            Section {
                Toggle("Listen for knocks", isOn: $model.settings.enabled)
                SensorRow(state: model.sensorState)
                Text(model.lastEvent)
                    .foregroundStyle(.secondary)
            }

            Section("Open an app") {
                ForEach(AppModel.knockCounts, id: \.self) { count in
                    AppRow(model: model, count: count)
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

struct AppRow: View {
    @ObservedObject var model: AppModel
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            Text("\(count) knocks")
                .frame(width: 64, alignment: .leading)
            if let path = model.settings.appPaths[count] {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    .resizable()
                    .frame(width: 20, height: 20)
                Text(AppModel.appName(path))
                    .lineLimit(1)
                Spacer()
                Button("Test") { model.openApp(at: path) }
                Button("Change…") { model.chooseApp(for: count) }
                Button("Remove") { model.removeApp(for: count) }
            } else {
                Text("No app")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Choose App…") { model.chooseApp(for: count) }
            }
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
