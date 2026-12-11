<p align="center">
  <img src="docs/logo.png" alt="Open Thermal Print logo" width="128" />
</p>

<h1 align="center">open-thermal-print</h1>

<p align="center">
  One open-source, tracker-free app for cheap Bluetooth LE mini thermal printers (the "cat printer" family: MXW01, MXW010, V5G, X5, X6, P-series, BQ-series and many more).
</p>

<p align="center">
  <a href="https://github.com/RivasMario/open-thermal-print/releases/latest"><strong>Download latest Android APK (GitHub Releases)</strong></a>
</p>

> **Android sideload note:** Until the app is listed on Google Play or F-Droid, Android's Play Protect shows an *"Unrecognized developer / Unsafe app blocked"* prompt for any APK signed with a new personal key. Tap **More details → Install anyway** to install, and verify the APK hash against `SHA256SUMS.txt` on the release page.

These printers are usually sold with vendor apps such as **Fun Print** and **iPrint**. Each app only supports some models, and they ship with ad, push and analytics SDKs plus permissions a printer doesn't need. Hardware that looks the same on the outside speaks the same protocol, so one app can drive all of them.

## Status

Early. Protocol mapping in progress.

- [x] BLE services and framing identified (`51 78 … FF`, CRC-8/0x07)
- [x] Privacy audit of the vendor apps ([docs/PRIVACY_AUDIT.md](docs/PRIVACY_AUDIT.md))
- [x] Print path for both dialects (`51 78` classic cat printers, `22 21` MXW01 family)
- [ ] Label gap paper: implemented, needs a hardware test
- [x] Notes (sticky, gift tag, name badge, dated, receipt), stickers, doodle, collage, print history
- [x] Paper savers: trim, squeeze gaps, print queue, tear-off ruler, live mm paper-saved preview
- [x] Tactile Material 3 stationery UI (light/dark/system theme, serrated thermal-receipt preview, Atkinson / Floyd-Steinberg / Threshold dithering, adaptive icon, About & Privacy sheet)
- [ ] Gray (4-bit) photo mode: pixel layout not decoded yet
- [x] CI & release workflows: Python tools, Android APK + AAB, iOS unsigned build, tag-based GitHub Releases
- [ ] Decode the remaining commands (`B7`–`BC`, `D0`–`D6`, `F0`–`F6`)
- [x] Desktop CLI: `otp` (`scan`, `print-image`, `print-text`, `feed`, `status`, dry-run previews) in `tools/`
- [x] Verified on hardware: MXW01 prints (2026-12-10)
- [x] Android app: text, photo, QR, checklist, banner; trims blank paper; Bluetooth-only permissions
- [x] Store release kit: [PRIVACY_POLICY.md](PRIVACY_POLICY.md), Fastlane metadata, and [docs/STORE_RELEASE.md](docs/STORE_RELEASE.md) (Google Play, Apple App Store, F-Droid)
- [ ] Store submission (F-Droid, Play Store, App Store)

## Repository layout

| Path | Contents |
|---|---|
| `docs/PROTOCOL.md` | The BLE protocol, written up from our own analysis and captures |
| `docs/PRIVACY_AUDIT.md` | What the vendor apps collect and where they send it |
| `docs/STORE_RELEASE.md` | Play Store, Apple App Store, and F-Droid publishing checklist |
| `PRIVACY_POLICY.md` | Plain-English zero-data privacy policy for store listings |
| `fastlane/metadata/` | Play Store & F-Droid store descriptions and changelogs |
| `tools/otp/` | Python reference implementation & `otp` desktop CLI (frame builder, CRC, imaging, BLE transport) |

## Clean-room policy

This repo contains **no vendor code, APKs, decompiled sources, images or other vendor assets**. Protocol facts (UUIDs, byte layouts, checksums) are documented in our own words, and all code here is written from scratch. Please keep it that way in pull requests.

This project exists for interoperability with printers you own. It is not affiliated with any printer maker or app vendor.

## Related projects

These open projects confirmed or corrected parts of the protocol: [NaitLee/Cat-Printer](https://github.com/NaitLee/Cat-Printer) (GPL-3.0 / CC0), [rbaron/catprinter](https://github.com/rbaron/catprinter) (MIT), [dave9123/MXW01-catprinter](https://github.com/dave9123/MXW01-catprinter) (MIT). No code was copied; byte values are cross-checked in tests.

## License

MIT, see [LICENSE](LICENSE).
