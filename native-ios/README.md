# AciDruid (native iOS, SwiftUI)

Scaffold ported from the Expo app in `../ritm-707-app`. Open `AciDruid.xcodeproj`, pick a team under
Signing & Capabilities, and run on a device or simulator (iOS 17+).

## What is ported
| Swift | From (Expo app) |
|---|---|
| `Resources/step-sequencer.spec.json` | `spec/step-sequencer.spec.json` (genres, patterns, random rules; decoded in `Model/Spec.swift`) |
| `Model/Patterns.swift`, `Model/Randomize.swift` | `src/audio/patterns.ts`, `randomize.ts` (genre rules plus the extra variations) |
| `Audio/SynthCore.swift` | `src/audio/engine.ts`: ORIGINAL and R-70 drum kits, clap voice, TB-303 bass with the fitted 3-pole filter, SAW/SQUARE, cutoff and resonance LFOs, drum filter, reverb and delay buses with sends, mixer, independent bass clock |
| `Audio/DSP.swift` | Web-Audio-compatible biquad, noise, PolyBLEP oscillators, Freeverb, tempo-synced delay |
| `Audio/SequencerEngine.swift` | engine state, AVAudioEngine wiring, save/restore (UserDefaults) |
| `UI/Controls.swift` | `Knob.tsx`, `Fader.tsx`, buttons |
| `UI/SequencerView.swift` | `App.tsx`: pattern menu, pads, grid, STEP / SOUND / FX / MIX pages, transport |
| `UI/Theme.swift` | `theme.ts`, `skin.ts`, textures, swamp background, Pirata One |

## Checks (no device needed)
- `Tools/RenderTest/run.sh [dir]` renders the synth offline in 12 configurations, checks for NaN and level, and writes `full.wav`.
- `Tools/FilterTest/run.sh [dir]` prints the bass filter's slope per octave (matches the Chrome measurements from the web app) and calibrates the reverb level.

## Known differences from the web app
- Reverb is an algorithmic (Freeverb) stand-in for the web app's noise-impulse convolver, so its tail sounds different.
- Launch arguments `-ui.page FX -ui.inst BASS` open a given screen (used for screenshots).
- Not yet done: haptics on knobs, landscape layout, listening comparison against the web app.
