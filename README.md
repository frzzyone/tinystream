<img src="app/Assets.xcassets/AppIcon.appiconset/mac-256.png" width="96" alt="">

# Tinystream

A small, native Ace Stream player for Mac, iPhone and iPad, for people who already have an
`acestream://` link and just want to watch it.

- **Nothing else to install.** The streaming engine is built into the app: no Docker, no server,
  no separate player.
- **Opens links directly.** Click an `acestream://` link, or paste one. Magnet links to Ace Stream
  broadcasts work too. A clicked link never plays without asking first.
- **Keeps to itself.** Other programs on your device can't use the engine inside the app.
- **Remembers what you watched.** Recent streams are one click away, and you can rename them.
- **Smooth TV picture.** Interlaced broadcasts are deinterlaced on the graphics chip.
- **Uploading is off** unless you turn it on.

Tinystream comes with no channels, links or search. It isn't affiliated with Ace Stream. Only watch
streams you have the right to watch.

## What you need

- A Mac with Apple silicon and macOS 15 or later. Intel Macs aren't supported.
- Or an iPhone or iPad with iOS 18 or later. It has been used on an iPhone, but not yet tried on an iPad.

## Get it

**Mac:** download
[Tinystream.zip](https://github.com/frzzyone/tinystream/releases/latest/download/Tinystream.zip),
open it and move Tinystream to Applications. The app is signed and has been checked by Apple.

**iPhone and iPad:** there is no App Store version or public TestFlight yet, so you have to build it
yourself, as described below.

## Good to know

- **Other viewers can see your IP address**, as with any peer-to-peer app, even with uploading off.
- **Video must be H.264, with AAC, AC-3 or E-AC-3 sound.** Streams with only MP2 or MP3 sound play
  silently, because Apple's player rejects those formats. HEVC and MPEG-2 video don't play.
- Encrypted streams don't play.
- Ordinary torrents don't play: a magnet link has to point to an Ace Stream broadcast.
- No AirPlay. Picture in picture works, but without deinterlacing.
- Live video uses a lot of data. The app asks before it plays over mobile data or an iPhone's hotspot, and if you
  switch to one while watching. In picture in picture or in the background, you see that question when you
  return to the app.

## Build it

You need Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and [Rust](https://rustup.rs).
Get the engine's source and apply our changes to it:

    git clone https://github.com/frzzyone/tinystream.git && cd tinystream
    git clone --branch v1.6.0 https://github.com/outpace-stream/outpace-engine.git outpace
    git -C outpace apply ../engine/outpace.patch
    rustup toolchain install 1.100.1 --target aarch64-apple-darwin,aarch64-apple-ios,aarch64-apple-ios-sim

Mac:

    cd app && xcodegen
    xcodebuild -scheme Tinystream -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath build

The app is then in `app/build/Build/Products/Release/`. Move it to Applications.

iPhone or iPad: change `com.frzzy.tinystream` in `app/project.yml` to an identifier of your own, run
`xcodegen` in `app`, open `Tinystream.xcodeproj` in Xcode, pick your team under Signing, and run.

If `xcodebuild` can't find Xcode, first run
`export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

### TestFlight

Raise `CURRENT_PROJECT_VERSION` in `app/project.yml`, then, in `app`:

    xcodegen
    xcodebuild -scheme Tinystream -configuration Release -destination generic/platform=iOS \
      -archivePath build/Tinystream.xcarchive DEVELOPMENT_TEAM=<team ID> archive
    xcodebuild -exportArchive -archivePath build/Tinystream.xcarchive -exportOptionsPlist testflight.plist -exportPath build/upload \
      -authenticationKeyPath <AuthKey_….p8> -authenticationKeyID <key ID> -authenticationKeyIssuerID <issuer ID>

It signs with an Apple Distribution certificate and a provisioning profile named "TinyStream App Store".

### Mac download

`scripts/release.sh` makes a signed and notarised `Tinystream.zip`. It publishes nothing;
its first lines say what it needs.
After changing the engine's dependencies, run `engine/notices.py` to refresh `THIRD-PARTY-NOTICES.txt`.

### What's where

- `app/`: the SwiftUI app. `project.yml` describes the Xcode project.
- `engine/`: puts the engine inside the app. `outpace.patch` holds our changes to it.
- `test/feed.py`: makes a synthetic TV feed and pushes it to a running engine.

Tests: `xcodebuild -scheme Tinystream -destination 'platform=macOS,arch=arm64' test` in `app`,
`cargo test` in `engine`, and `cargo test -p ace-media` in `outpace`.

## Licence and credits

The engine is [Outpace](https://github.com/outpace-stream/outpace-engine) 1.6.0, an independent
open-source Ace Stream engine, with our changes to make it work inside an app and with Apple's player.

Tinystream is licensed under the [GNU AGPL, version 3 or later](LICENSE), like Outpace.
The engine's other components are listed in [THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt). If you give
the app to anyone, you must also offer them its source code.
