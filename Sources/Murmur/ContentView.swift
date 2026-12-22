import MurmurCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var naming = Local(false)

    var body: some View {
        VStack(spacing: 0) {
            header
            masterRow
            MixBar(naming: naming)
                .padding(.bottom, 8)
            VStack(spacing: 1) {
                ForEach(Array(Sound.allCases.enumerated()), id: \.element) { index, sound in
                    if sound == .white { Color.clear.frame(height: 6) }
                    SoundRow(sound: sound, key: (index + 1) % 10)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)

            if let message = model.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider().opacity(0.6)
            footer
        }
        .frame(width: 320)
        .background(shortcuts)
    }

    // MARK: Header

    private var subtitle: String {
        if model.timerEnd != nil { return "Sleep timer · \(model.remainingText)" }
        guard model.hasActiveSounds else { return "Pick a sound to begin" }
        let count = model.activeCount
        let name = model.currentMix?.name ?? "Custom mix"
        return model.isPlaying
            ? "\(name) · \(count) \(count == 1 ? "sound" : "sounds")"
            : "Paused · \(name)"
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button(action: model.togglePlayback) {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.accentColor))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(PressableStyle())
            .help(model.isPlaying ? "Pause (Space)" : "Play (Space)")
            .accessibilityLabel(model.isPlaying ? "Pause" : "Play")

            VStack(alignment: .leading, spacing: 1) {
                Text("Murmur")
                    .font(.system(size: 15, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 0)
            moreMenu
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var moreMenu: some View {
        Menu {
            Toggle("Launch at Login", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            ))
            Button("Reset Mix") { model.resetMix() }
            Divider()
            Text("Play / pause anywhere: ⌃⌥Space")
            Text("Murmur \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
            Divider()
            Button("Quit Murmur") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More")
    }

    private var masterRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            LevelSlider(
                value: Binding(get: { model.volume }, set: { model.setVolume($0) }),
                label: "Master volume")
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 18)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .help("Master volume (↑ ↓)")
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Menu {
                if model.timerEnd != nil {
                    Button("Cancel Timer", role: .destructive) { model.cancelTimer() }
                    Divider()
                }
                ForEach(AppModel.timerOptions, id: \.minutes) { option in
                    Button(option.label) { model.startTimer(minutes: option.minutes) }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: model.timerEnd != nil ? "moon.zzz.fill" : "moon.zzz")
                    Text(model.timerEnd != nil ? model.remainingText : "Sleep timer")
                        .monospacedDigit()
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(model.timerEnd != nil ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Text("Tone")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                LevelSlider(
                    value: Binding(get: { (model.tone + 1) / 2 }, set: { model.setTone($0 * 2 - 1) }),
                    label: "Tone",
                    valueText: model.tone < -0.05 ? "bright" : model.tone > 0.05 ? "warm" : "neutral",
                    detent: 0.5)
                    .frame(width: 84)
            }
            .help("Tone: bright on the left, warm on the right")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: Keyboard

    /// Invisible buttons that carry the keyboard shortcuts.
    private var shortcuts: some View {
        Group {
            Button("") { model.togglePlayback() }.keyboardShortcut(.space, modifiers: [])
            Button("") { model.stepVolume(0.05) }.keyboardShortcut(.upArrow, modifiers: [])
            Button("") { model.stepVolume(-0.05) }.keyboardShortcut(.downArrow, modifiers: [])
            ForEach(Array(Sound.allCases.enumerated()), id: \.element) { index, sound in
                Button("") { model.toggle(sound) }
                    .keyboardShortcut(KeyEquivalent(Character(String((index + 1) % 10))), modifiers: [])
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .disabled(naming.value)
    }
}

// MARK: - Mixes

private struct MixBar: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var naming: Local<Bool>
    @StateObject private var draft = Local("")
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.allMixes) { mix in
                    Chip(title: mix.name, selected: model.currentMix?.id == mix.id) {
                        model.apply(mix.levels)
                    }
                    .contextMenu {
                        if mix.isCustom {
                            Button("Delete “\(mix.name)”", role: .destructive) { model.deleteMix(mix) }
                        }
                    }
                }
                addControl
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 28)
    }

    @ViewBuilder private var addControl: some View {
        if naming.value {
            TextField("Name", text: $draft.value)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .focused($focused)
                .frame(width: 96)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().strokeBorder(Color.accentColor, lineWidth: 1.5))
                .onSubmit { commit() }
                .onExitCommand { naming.value = false }
                .onAppear { focused = true }
        } else {
            Button {
                draft.value = model.nextMixName
                naming.value = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 24)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(PressableStyle())
            .disabled(!model.hasActiveSounds)
            .help("Save the current sounds as a mix")
            .accessibilityLabel("Save current mix")
        }
    }

    private func commit() {
        model.saveCurrentMix(named: draft.value)
        naming.value = false
    }
}

private struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @StateObject private var hovering = Local(false)

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(selected ? Color.accentColor : Color.primary.opacity(hovering.value ? 0.12 : 0.06))
                )
                .fixedSize()
        }
        .buttonStyle(PressableStyle())
        .onHover { hovering.value = $0 }
        .animation(.easeOut(duration: 0.15), value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Sounds

private struct SoundRow: View {
    @EnvironmentObject private var model: AppModel
    let sound: Sound
    let key: Int
    @StateObject private var hovering = Local(false)

    var body: some View {
        let value = model.level(sound)
        let active = value > 0.001
        HStack(spacing: 8) {
            Button { model.toggle(sound) } label: {
                Image(systemName: sound.symbol)
                    .symbolVariant(active ? .fill : .none)
                    .font(.system(size: 13))
                    .foregroundStyle(active ? Color.accentColor : Color.secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(active ? Color.accentColor.opacity(0.15) : Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .help("\(active ? "Mute" : "Play") \(sound.name) (\(key))")
            .accessibilityLabel("\(sound.name), \(active ? "on" : "off")")

            Text(sound.name)
                .font(.system(size: 13))
                .foregroundStyle(active ? Color.primary : Color.secondary)
                .frame(width: 84, alignment: .leading)
                .lineLimit(1)

            LevelSlider(
                value: Binding(get: { value }, set: { model.setLevel(sound, $0) }),
                label: "\(sound.name) volume")

            Text(active ? "\(Int((value * 100).rounded()))" : "")
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
                .frame(width: 22, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(hovering.value ? 0.05 : 0))
        )
        .onHover { hovering.value = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering.value)
        .animation(.easeOut(duration: 0.15), value: active)
        .contextMenu {
            Button("Only \(sound.name)") { model.solo(sound) }
            Button(active ? "Mute" : "Play") { model.toggle(sound) }
            Divider()
            ForEach([25, 50, 75, 100], id: \.self) { pct in
                Button("Set to \(pct)%") { model.setLevel(sound, Double(pct) / 100) }
            }
        }
    }
}
