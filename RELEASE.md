## LoomVision 0.1.0-alpha.2 — Offline photo and video export

Unofficial build based on [CyanBridge e60109f5](https://github.com/FerSaiyan/Alternative-HeyCyan-App-and-SDK/tree/e60109f599d46d7a4d52ff8ec4d866c89767af03).

Import originals, then open Recordings → synced media gallery. Long-press
a JPEG or video. Allow adding to Photos and keep the app open during export.

- JPEG: noise reduction, up to 2× Lanczos enlargement, mild sharpening.
- MP4/MOV: motion-aware two-frame filtering, spatial denoising, scaling
  (848×624 → 1468×1080), H.264 and AAC output. Full frame or optional
  translation stabilization with 4.5% crop per edge. Progress and cancel.
- The original stays in LoomVision. Allow about 80 MB per minute plus
  space for the Photos copy. Processing is local, after capture. Fast motion
  may produce artifacts. Compare the copy with the original before sharing.
- No change to glasses firmware or capture settings. Alpha.1 diagnostics remain.

Press the AI button with the iPhone locked. Wait five seconds, unlock and
check device information for `Mode 2 · B2 (5 s)`. A byte count means a
non-empty BLE notification arrived. A dash is inconclusive. The probe
stores no audio. It does not fix background recording or decode Opus.

**Experimental, unverified on hardware.** GitHub source archives contain
the patch and build instructions. The unsigned iPhone Debug IPA and
`SHA256SUMS` are attached only after CI passes. Verify before signing.
Use a separate bundle ID such as `com.wayzzoo.loomvision` and the display
name `LoomVision` when signing locally. Debug logs can contain transcripts;
do not post them publicly. No firmware changes are required.
