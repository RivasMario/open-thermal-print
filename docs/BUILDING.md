# Building the app

Requirements: Flutter (stable), Android SDK with platform 37, JDK 21.

```
cd app
flutter pub get
flutter build apk --release --target-platform android-arm64
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

## Printer challenge parameters

Some printers (MXW01 family) send a `B3` challenge and expect a signed answer. The app's
`lib/challenge.dart` implements the answer, but the device-specific constants are not
published in this repository. If you own such a printer, place them in
`app/assets/local/challenge.json` (git-ignored):

```json
{ "mask": [/* 10 ints, -1 and -2 are time placeholders */], "keyTemplate": "...{i}...{a}..." }
```

Without the file the app still prints on printers that don't send a challenge, and logs
any challenge it can't answer.

## Release signing

Release builds use `app/android/key.properties` when it exists, and the debug key otherwise. The file is git-ignored:

```
storeFile=/absolute/path/to/release.jks
storePassword=...
keyAlias=release
keyPassword=...
```

Keep the keystore backed up. Losing it means the app cannot be updated in place on any store.

**Do not publish an APK built with `assets/local/challenge.json` present.** The file gets bundled into the APK. Build public releases from a clean checkout, as CI does.

## iOS

`flutter build ios --release --no-codesign` runs in CI on macOS. Bluetooth, camera and photo permission strings are in `ios/Runner/Info.plist`. Sharing images into the app is Android-only for now.
