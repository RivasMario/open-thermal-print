# Store Release Checklist — Open Thermal Print

Practical release checklist for shipping **Open Thermal Print** (`io.github.rivasmario.open_thermal_print`) to **Google Play**, **Apple App Store**, and **F-Droid / IzzyOnDroid**.

> **Clean-room rule (critical):** Never publish an APK, AAB, or IPA built while `app/assets/local/challenge.json` exists in the working tree. Always build public store artifacts from a clean checkout or via `.github/workflows/release.yml`.

---

## Pre-Release Verification (All Stores)

1. Bump `version:` in `app/pubspec.yaml` (`MAJOR.MINOR.PATCH+BUILD_NUMBER`, e.g. `1.0.0+1`).
2. Add release notes in `fastlane/metadata/android/en-US/changelogs/<BUILD_NUMBER>.txt` (<= 500 characters for Google Play).
3. Confirm `app/assets/local/challenge.json` does **not** exist (`git status --ignored`).
4. Run full local checks:
   ```bash
   cd tools && uv run --with pytest --with pillow pytest -v
   cd ../app && flutter analyze --no-fatal-infos && flutter test
   ```
5. Publish `PRIVACY_POLICY.md` at a stable public URL (for example:
   `https://github.com/RivasMario/open-thermal-print/blob/main/PRIVACY_POLICY.md`).

---

## 1. Google Play

### 1.1 Generate an Upload Keystore (one-time)

Store the keystore **outside** this repository and back it up securely (losing it prevents in-place updates unless you reset the upload key in Play Console):

```bash
keytool -genkeypair -v \
  -keystore ~/keys/open-thermal-print-upload.jks \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -alias upload
```

Create git-ignored `app/android/key.properties`:

```properties
storeFile=/absolute/path/to/open-thermal-print-upload.jks
storePassword=YOUR_STORE_PASSWORD
keyAlias=upload
keyPassword=YOUR_KEY_PASSWORD
```

### 1.2 Build the Signed Release AAB

```bash
cd app
flutter pub get
flutter build appbundle --release
# Output: app/build/app/outputs/bundle/release/app-release.aab
```

Optional CI release signing: tag `v1.0.0` after adding GitHub Actions secrets `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, and `KEY_PASSWORD`.

### 1.3 Play Console Declarations

- **Privacy Policy URL:** Link to `PRIVACY_POLICY.md` in this repo.
- **Data Safety Form:**
  - Does your app collect or share any of the required user data types? -> **No**.
  - All data handling is strictly local; the Android manifest does **not** declare `android.permission.INTERNET`.
- **Permissions Declaration:**
  - `BLUETOOTH_SCAN` (`android:usesPermissionFlags="neverForLocation"` on Android 12+): discovering nearby BLE mini thermal printers.
  - `BLUETOOTH_CONNECT`: connecting to and sending print rows to the selected BLE printer.
  - `ACCESS_FINE_LOCATION` (`maxSdkVersion="30"`): legacy Android 11 and below BLE scan requirement only; location is never read or stored.
  - No background location, no camera/storage runtime bloat (uses system photo picker), no `INTERNET`.
- **App Content:**
  - Ads: **No**.
  - Content rating: **Everyone / PEGI 3** (utility / productivity tool).
  - Target audience: General audience (not directed primarily at children).
- **Closed Testing Requirement (New Personal Accounts):**
  - Personal Play Developer accounts created after November 2023 must run a **Closed Test** with at least **12 opted-in testers continuously for 14 days** before applying for Production access.
- **App Review Notes (No Hardware Needed for UI Review):**
  > Open Thermal Print communicates over Bluetooth LE with 58 mm thermal mini printers (51 78 and 22 21 protocols). Reviewers without a physical printer can inspect every feature offline: open the app, pick any content mode (Text, Photo, Checklist, QR, Banner, Note, Sticker, Doodle, Collage, Label), adjust dithering/density/margin-trim/gap-squeeze, and view the live 1-bit monochrome thermal preview and print queue.

---

## 2. Apple App Store

### 2.1 Developer Setup & Xcode Configuration

1. Enroll in the **Apple Developer Program** ($99/year).
2. Register the App ID / Bundle Identifier in Apple Developer Portal (e.g. `io.github.rivasmario.openThermalPrint`) and set matching `PRODUCT_BUNDLE_IDENTIFIER` + Team in Xcode (`app/ios/Runner.xcworkspace`).
3. Verify `app/ios/Runner/Info.plist` usage descriptions:
   - `NSBluetoothAlwaysUsageDescription` (already set)
   - `NSPhotoLibraryUsageDescription` (already set)
   - `NSCameraUsageDescription` (already set)
   - Add `<key>ITSAppUsesNonExemptEncryption</key><false/>` so TestFlight and App Store builds skip manual export-compliance prompts (the app uses no non-exempt encryption).

### 2.2 Build & Upload to TestFlight

On macOS with Xcode installed:

```bash
cd app
flutter pub get
flutter build ipa --release
```

Upload `app/build/ios/ipa/*.ipa` via **Xcode Organizer** or **Transporter**, then verify on a physical iPhone/iPad through **TestFlight**.

### 2.3 App Store Connect Metadata

- **Privacy Policy URL:** Link to `PRIVACY_POLICY.md`.
- **App Privacy ("Nutrition Label"):** Select **Data Not Collected**.
- **Export Compliance:** No non-exempt encryption (`ITSAppUsesNonExemptEncryption = false`).
- **App Review Notes:**
  - Explain that physical BLE thermal printer hardware is optional to evaluate the composition, dithering, preview, and queue features.
  - Attach a short screen-recording + hardware demo video (30–60 s) showing scanning, connecting to a 58 mm BLE thermal printer, and printing a receipt/photo — Apple reviewers frequently request a hardware demo video for Bluetooth accessory apps.
  - **Honest hardware compatibility note (MXW01 `B3` challenge):** State clearly in the description and review notes that public builds support standard `51 78` ("cat printer") and unchallenged `22 21` printers out of the box; some MXW01 firmware units enforce a proprietary `B3` challenge whose vendor constants are intentionally excluded from public clean-room builds.

---

## 3. F-Droid & IzzyOnDroid

### 3.1 Metadata & FOSS Readiness

- Fastlane metadata is already structured at `fastlane/metadata/android/en-US/`:
  - `title.txt` (<= 30 chars)
  - `short_description.txt` (<= 80 chars)
  - `full_description.txt`
  - `changelogs/<versionCode>.txt`
- Verify all `app/pubspec.yaml` dependencies are FOSS-licensed and free of proprietary Google Play Services / analytics SDKs.
- Keep `app/assets/local/challenge.json` absent so F-Droid's clean build matches public GitHub Releases.
- For **IzzyOnDroid** (fast track): publish signed APKs on GitHub Releases via `.github/workflows/release.yml` and open a submission issue on the IzzyOnDroid repo referencing the repo + Fastlane metadata.

### 3.2 Example F-Droid Recipe (`metadata/io.github.rivasmario.open_thermal_print.yml`)

```yaml
Categories:
  - System
  - Graphics
License: MIT
AuthorName: Mario Rivas
SourceCode: https://github.com/RivasMario/open-thermal-print
IssueTracker: https://github.com/RivasMario/open-thermal-print/issues
Changelog: https://github.com/RivasMario/open-thermal-print/releases

AutoName: Open Thermal Print

RepoType: git
Repo: https://github.com/RivasMario/open-thermal-print.git

Builds:
  - versionName: 1.0.0
    versionCode: 1
    commit: v1.0.0
    subdir: app
    output: build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
    srclibs:
      - flutter@stable
    rm:
      - app/assets/local/challenge.json
    build:
      - $$flutter$$/bin/flutter config --no-analytics
      - $$flutter$$/bin/flutter pub get
      - $$flutter$$/bin/flutter build apk --release --split-per-abi

AutoUpdateMode: Version
UpdateCheckMode: Tags
CurrentVersion: 1.0.0
CurrentVersionCode: 1
```
