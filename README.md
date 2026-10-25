# cState for macOS

Private development fork of the current Sleep Switch working tree, including local source changes. The application is named **cState**. This is not an App Store release and does not replace the existing Sleep Switch installation.

## Build

Install Xcode and XcodeGen, then run:

```sh
xcodegen generate --spec project.yml
./build.sh
```

The script builds an ad-hoc signed universal direct-download app. The Xcode cState scheme builds the sandboxed Mac target.

## Identity and pairing

- App bundle: `com.uncascade.cstate.macos`.
- Shared CloudKit container: `iCloud.com.uncascade.cstate`.
- Shared app group: `group.com.uncascade.cstate`.
- Source signing team remains the original developer team; new Apple identifiers/profiles must be registered before device/distribution signing or real iCloud pairing.

The copied apps use separate identifiers from Sleep Switch. They do not migrate or read its private CloudKit database. Both cState platform forks must use the same new container and protocol models. Shared source files are copied directly for now; no additional shared-framework repository is required.

## Product boundaries

This repository contains the native Mac app and its existing helpers. The `cstate/cstate` repository remains the independent public/private page generator. MonitorBot is the optional server backend; this fork retains the existing private-iCloud transport and is not yet a MonitorBot-native client.

See `PROVENANCE.json` for source revision and included working-tree file hashes. Original source and copyright notices remain in `LICENSE` and `THIRD_PARTY_NOTICES.md`.
