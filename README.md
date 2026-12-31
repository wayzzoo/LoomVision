# LoomVision

Unofficial iPhone experiments for XK ONE PRO (E1746). The first diagnostic
shows the requested voice mode and the first BLE audio notification size.
It does not decode speech or change how the microphone starts.

## Source

The local `CyanBridge/` checkout is excluded from Git. Recreate it from
[CyanBridge](https://github.com/FerSaiyan/Alternative-HeyCyan-App-and-SDK)
with the same revision as the tested unsigned IPA:

```sh
git init CyanBridge
git -C CyanBridge remote add origin https://github.com/FerSaiyan/Alternative-HeyCyan-App-and-SDK.git
git -C CyanBridge fetch --depth 1 origin e60109f599d46d7a4d52ff8ec4d866c89767af03
git -C CyanBridge switch -c loomvision FETCH_HEAD
git -C CyanBridge submodule update --init --recursive
git -C CyanBridge apply ../patches/001-tunebuds-probe.patch
git -C CyanBridge apply ../patches/002-iphone-media.patch
cp enhancement/LoomRenderer.swift CyanBridge/ios/CyanBridgeKMPHost/
```

## Offline iPhone export (experimental)

Import originals from the glasses, open the synced media gallery in Recordings
and long-press a JPEG, MP4 or MOV. Open «Цвет и свет», pick a frame,
compare the original and the adjusted preview and select a preset or
adjust the nine controls. Choose full-frame video or stabilization
(translation correction with a 4.5% crop per edge). Grant add-only Photos
access and keep the app open. The iPhone uses spatial denoising, Lanczos
scaling and multiscale sharpening. Video blends up to two aligned preceding
frames in low-motion regions. The preview excludes temporal processing and
stabilization. Output is a separate JPEG or HEVC MP4 (H.264 fallback) in Photos.
1600×1200 photos and optional large videos become 3200×2400; the normal
video mode retains 1600×1200 and scales 848×624 to 1468×1080. This interpolates
pixels and cannot recover clipped highlights or lost detail. Video uses
original presentation timestamps, copies standard AAC and converts other
supported audio to AAC. Allow up to about 190 MB per minute plus space
for the Photos copy in large mode. Timing, metadata,
file size and detail can change. Keep the originals. No camera firmware,
capture settings, cloud service or connected computer is involved in export.
The editor requires alpha.3. Alpha.2 has fixed presets for export.

See [CyanBridge licensing](upstream/NOTICE) and [third-party notices](upstream/THIRD_PARTY_NOTICES.md).
The patch modifies the shared TuneBuds session, its tests and the iOS
device information display. Keep recordings, credentials and logs local.

## Device build

Run **LoomVision iPhone diagnostic** manually. It runs the shared session tests, then
builds an unsigned debug IPA on macOS. No Apple ID or API keys are needed
in Actions. Sign locally with the same account and `com.wayzzoo.loomvision`
in Sideloadly; preserve the App Store copy. Debug builds may log transcripts.
Only a manual run on a version tag uploads the IPA and SHA-256 checksum
to its existing GitHub prerelease. Verify the checksum before signing.

See [device observations and test procedure](docs/CYANBRIDGE_XK_ONE_PRO_TEST.md).
