## LoomVision 0.1.0-alpha.1 — XK ONE PRO diagnostics

Unofficial diagnostic patch for [CyanBridge e60109f5](https://github.com/FerSaiyan/Alternative-HeyCyan-App-and-SDK/tree/e60109f599d46d7a4d52ff8ec4d866c89767af03).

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
