# Murmur

A tiny, native macOS menu bar app for ambient sound. Mix rain, thunder, wind, waves, campfire, forest, coffee shop and white / pink / brown noise to focus, relax or sleep.

Every sound is **synthesized live** by a small DSP engine, so there are no audio files, loops never repeat or click, the app is under 1 MB, and it idles at ~0% CPU.

## Features
- 10 true-stereo sounds, synthesised live (no samples): rain, wind, waves, fire, thunder, forest, café, white / pink / brown noise
- Per-sound sliders, master volume, and a Tone control (warm to bright)
- Loudness-matched sounds with a peak limiter, so mixes never clip
- Built-in mixes (Focus, Sleep, Storm, Beach, Forest, Fireside, Coffee Shop) plus your own saved mixes
- Sleep timer (15 min to 4 h) with a gentle fade-out
- Keyboard: Space play/pause, up/down volume, 1-9 and 0 toggle sounds; global hotkey Control-Option-Space
- Launch at login, light and dark mode, VoiceOver labels
- Native SwiftUI, Apple Silicon, no dependencies, no network, no permissions

## Install
Download `Murmur.dmg` from Releases, drag Murmur to Applications, then right-click and Open the first time (the build is ad-hoc signed, not notarized).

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
