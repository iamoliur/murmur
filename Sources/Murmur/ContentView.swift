import MurmurCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            VStack(spacing: 2) {
                ForEach(Sound.allCases) { sound in
                    SoundRow(sound: sound)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            if let message = model.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer
        }
        .frame(width: 300)
    }

    private var header: some View {
        HStack {
            Text("Murmur")
                .font(.system(.headline, design: .rounded))
            Spacer()
            Button(action: model.togglePlayback) {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.circle)
            .keyboardShortcut(.space, modifiers: [])
            .help(model.isPlaying ? "Pause (Space)" : "Play (Space)")
            .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Menu {
                if model.timerEnd != nil {
                    Button("Cancel Timer", role: .destructive) { model.cancelTimer() }
                    Divider()
                }
                ForEach(AppModel.timerOptions, id: \.minutes) { option in
                    Button(option.label) { model.startTimer(minutes: option.minutes) }
                }
            } label: {
                Label(model.timerEnd != nil ? model.remainingText : "Timer", systemImage: "moon.zzz")
                    .monospacedDigit()
            }

            Menu {
                ForEach(AppModel.mixes) { mix in
                    Button(mix.name) { model.apply(mix.levels) }
                }
            } label: {
                Label("Mixes", systemImage: "slider.horizontal.3")
            }

            Spacer()

            Menu {
                Toggle("Launch at Login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                Button("Reset Mix") { model.resetMix() }
                Divider()
                Button("Quit Murmur") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .labelStyle(.titleAndIcon)
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

private struct SoundRow: View {
    @EnvironmentObject private var model: AppModel
    let sound: Sound

    var body: some View {
        let value = model.level(sound)
        let active = value > 0.001
        HStack(spacing: 8) {
            Button { model.toggle(sound) } label: {
                Image(systemName: sound.symbol)
                    .symbolVariant(active ? .fill : .none)
                    .font(.system(size: 14))
                    .frame(width: 24, height: 24)
                    .foregroundStyle(active ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(active ? "Mute \(sound.name)" : "Play \(sound.name)")

            Text(sound.name)
                .font(.callout)
                .foregroundStyle(active ? .primary : .secondary)
                .frame(width: 84, alignment: .leading)

            Slider(value: Binding(get: { value }, set: { model.setLevel(sound, $0) }), in: 0...1)
                .controlSize(.small)
                .accessibilityLabel("\(sound.name) volume")
        }
        .frame(height: 28)
        .padding(.horizontal, 4)
    }
}
