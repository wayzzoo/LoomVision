# LoomVision

Private iPhone experiments for XK ONE PRO (E1746). The first diagnostic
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

The upstream Apache 2.0 license and third-party notices remain in that
checkout. Keep recordings, credentials and diagnostic logs local.

## Device build

Check the account's remaining Actions allowance before manually running
**LoomVision iPhone diagnostic**. It runs the shared session tests, then
builds an unsigned debug IPA on macOS. No Apple ID or API keys are needed
in Actions. Sign locally with the same account and `com.wayzzoo.loomvision`
in Sideloadly; preserve the App Store copy. Debug builds may log transcripts.

See [device observations and test procedure](docs/CYANBRIDGE_XK_ONE_PRO_TEST.md).
