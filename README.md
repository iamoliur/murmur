# Murmur

A tiny, native macOS menu bar app for ambient sound. Mix rain, thunder, wind, waves, campfire, forest, coffee shop and white / pink / brown noise to focus, relax or sleep.

Every sound is **synthesized live** by a small DSP engine, so there are no audio files, loops never repeat or click, the app is under 1 MB, and it idles at ~0% CPU.

## Features
- 10 sounds: rain, thunder, wind, waves, campfire, forest and coffee shop are looped real recordings (CC0, see CREDITS.md); white / pink / brown noise are generated
- Per-sound sliders, master volume, and a Tone control (warm to bright)
- Loudness-matched sounds with a peak limiter, so mixes never clip
- Built-in mixes (Focus, Sleep, Storm, Beach, Forest, Fireside, Coffee Shop) plus your own saved mixes
- Sleep timer (15 min to 4 h) with a gentle fade-out
- Keyboard: Space play/pause, up/down volume, 1-9 and 0 toggle sounds; global hotkey Control-Option-Space
- Launch at login, light and dark mode, VoiceOver labels
- Native SwiftUI, Apple Silicon, no dependencies, no network, no permissions

## Install
Apple Silicon, macOS 14+. One line (installs to /Applications and opens it):
```bash
curl -fsSL https://raw.githubusercontent.com/iamoliur/murmur/main/install.sh | bash
```
Or download `Murmur.dmg` from [Releases](https://github.com/iamoliur/murmur/releases/latest), drag Murmur to Applications, then right-click it and choose Open the first time (the app is ad-hoc signed, not notarized). If macOS still blocks it: System Settings, Privacy & Security, Open Anyway.

## Build
Requires macOS 14+ and Swift 5.9+ (Command Line Tools are enough).

```sh
./scripts/build_app.sh        # produces dist/Murmur.app and dist/Murmur.dmg
swift run -c release dspcheck # offline DSP check: level, peak, NaNs, CPU cost per sound
```

For distribution, sign and notarize with your own identity: `SIGN_ID="Developer ID Application: …" ./scripts/build_app.sh`.

## Layout
- `Sources/MurmurCore`: DSP primitives, one generator per sound, `AudioMixer` (AVAudioEngine)
- `Sources/Murmur`: SwiftUI menu bar UI and app state
- `Sources/dspcheck`: offline verification tool
- `scripts/`: icon generation and app bundling

## Architecture notes
- Slider levels and fades reach the audio thread through single-Float shared memory, so the audio callback takes no locks and allocates nothing.
- Silent voices output zeros without running their generators; the engine stops entirely when paused.
- The engine rebuilds itself when the output device or sample rate changes.

Inspired by [Hawa](https://github.com/fayazara/hawa). No code or audio from it is used.

## License
MIT
