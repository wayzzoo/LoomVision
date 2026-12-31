# XK ONE PRO with CyanBridge on iOS

Test notes, 2026-12-31. Based on owner observations, a diagnostic report,
media samples and review of CyanBridge v2.7.0. No account identifiers,
serial numbers, API keys or conversation transcripts are included.

## Setup

- iPhone 14 Pro, iOS 27.2.1, App Store CyanBridge 2.7.0 (48).
- TuneBuds / AB Mate, 565C-E1746 (E1746), firmware 0.1.0.4,
  camera 1.0.1.1.4.2608262158.135, BLE service FDB3.
- Owner reports that stock TuneBuds can start a question from the glasses
  after extended screen lock. Its recording implementation is unknown.

## Voice

Pairing, battery level, media counts and reconnect after relaunch worked.
The AI button started working after relinking in TuneBuds with both apps
running. Causality and independence from TuneBuds remain unverified.

The glasses repeatedly requested AI chat mode 2 (Opus). CyanBridge received
the wake event in the background. iOS refused recording session activation
with `!int` (560557684), while playback still worked. A photo question
continued to the remote provider after recording failed. In a separate
foreground test the first question used the glasses over HFP; a follow-up
used the phone microphone and was rejected by the speaker check.

The [iOS adapter](https://github.com/FerSaiyan/Alternative-HeyCyan-App-and-SDK/blob/v2.7.0/android/CyanBridge/shared/src/iosMain/kotlin/com/fersaiyan/cyanbridge/shared/ble/IosTuneBudsSession.kt#L72-L74)
logs the mode and calls a parameterless wake handler. Before changing the
assistant, verify receipt and decoding of BLE 0xB2 packets on this hardware.
Mode 2 alone does not demonstrate audio transfer. Test cold background
activation separately from continuing a foreground call after locking.

## AI

- Russian speech and visual descriptions worked in some trials.
  OpenRouter free routing, Particle and Nemotron returned answers.
- Free CyanBridge Live used `gemini-4-live` in the captured session,
  HFP input and output, mono 16 kHz capture and half-duplex operation.
  The owner preferred its voice. Sustained locked-screen use is unverified.
  Google AI Studio Playground was tested separately with Gemini Live 1.
- Local CPU benchmark: Gemma 4 E2B IT 23.29 tokens/s, first token 2.421 s;
  Qwen3.5-0.8B-VL_int8 25.48 tokens/s, first token 3.107 s. Both GPU
  attempts exited the app. No root cause established.

## Camera and media

- The CyanBridge firmware screen identifies the camera/Wi-Fi chip as
  Taixin and the model code as 565C. The exact SoC and image sensor are
  unknown. The displayed AB Mate Bluetooth update excludes camera firmware.
- Wi-Fi media import worked. Live preview failed at hotspot startup
  (`WIFI_FAILED`, state 4, battery 93%), before RTSP could be evaluated.
- A normal JPEG measured 1600 × 1200. One chat export measured 192 × 144.
  A successful AI photo transfer logged 4170 bytes. The original dimensions
  of that transfer are unknown. During Live another transfer stopped at
  4524 bytes and retries returned BUSY. No opening photo reached that call.
- Sample video: H.264, 848 × 624, 4477 frames over 178.3 s, variable
  intervals, average 25.11 fps. AAC 44.1 kHz, identical decoded channels.
  Desktop filtering and bicubic 2× enlargement were tested on still frames.
  Motion blur and unreadable text remain. No full-video enhancement tested.

## Installation checkpoint

[Experimental CI archive](https://github.com/FerSaiyan/Alternative-HeyCyan-App-and-SDK/actions/runs/52459401114)
matched the GitHub SHA-256 digest. The unsigned arm64 iPhone app has the
same bundle identifier as the App Store build and includes a widget.
The owner reported a successful Sideloadly installation, launch and glasses
connection under `com.wayzzoo.loomvision` on Windows with an iPhone 14 Pro.
Wi-Fi entitlements, renewal and the App Store copy were not independently
verified. This was the upstream binary with a new display name and ID.

## Passive BLE probe

`patches/001-tunebuds-probe.patch` passed `git apply --check` against the
three corresponding files from `e60109f599d46d7a4d52ff8ec4d866c89767af03`.
Apply from the upstream root with `git apply <path-to-patch>`.
The Kotlin test and iOS build have not run. No probe is in the installed IPA.

With the patched build, press the AI button once with the phone locked,
wait five seconds, then inspect device info. The probe displays the latest
wake mode and first non-empty 0xB2 notification size within five seconds
of mode 2. A new chat notification ends the window. No audio is stored by
the probe. A dash means no qualifying packet observed; the firmware may
require an explicit session acknowledgement. A byte count alone does not
prove Opus decoding or successful background voice interaction.
