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
```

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
