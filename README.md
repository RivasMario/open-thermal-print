<p align="center">
  <img src="docs/logo.png" alt="Open Thermal Print logo" width="128" />
</p>

<h1 align="center">Open Thermal Print</h1>

<p align="center">
  <strong>A clean, offline, open-source replacement for Fun Print &amp; iPrint.</strong><br />
  One tracker-free Bluetooth app for cheap mini thermal "cat" printers (MXW01, MXW010, SC03h, V5G, X5, X6, P-series, BQ-series, and more).
</p>

<p align="center">
  <a href="https://github.com/RivasMario/open-thermal-print/releases/latest"><strong>Download Latest Android APK</strong></a>
  &nbsp;&middot;&nbsp;
  <a href="docs/PRIVACY_AUDIT.md">Privacy Audit of Fun Print &amp; iPrint</a>
  &nbsp;&middot;&nbsp;
  <a href="PRIVACY_POLICY.md">Privacy Policy</a>
</p>

---

## Download & Install (Android)

<table>
  <tr>
    <td align="center" width="190">
      <a href="https://github.com/RivasMario/open-thermal-print/releases/latest">
        <img src="docs/download-qr.png" alt="Scan to download Open Thermal Print APK" width="150" />
      </a>
      <br />
      <sub><strong>Scan on your phone</strong><br />Latest GitHub Release</sub>
    </td>
    <td>
      <ol>
        <li>Scan the QR code or open <a href="https://github.com/RivasMario/open-thermal-print/releases/latest"><strong>Releases</strong></a> and download <code>open-thermal-print-*-arm64.apk</code>.</li>
        <li>Tap the APK to install (enable <em>Install unknown apps</em> for your browser if prompted).</li>
        <li>Open the app, tap <strong>Printer &rarr; Scan</strong>, connect to your printer, and print.</li>
      </ol>
      <p>
        <sub><strong>Play Protect note:</strong> Until the app is listed on Google Play or F-Droid, Android Play Protect warns about any APK signed with a new developer key ("Unrecognized developer / Unsafe app blocked"). Tap <strong>More details &rarr; Install anyway</strong> and verify the hash against <code>SHA256SUMS.txt</code> on the release page.</sub>
      </p>
    </td>
  </tr>
</table>

---

## Why Switch From Fun Print or iPrint?

Cheap Bluetooth pocket printers are great hardware, but their stock vendor apps (**Fun Print** / `com.fun.mxw` and **iPrint** / `com.frogtosea.iprint`) bundle ad networks, analytics, push SDKs, and intrusive permissions a printer does not need — see our full static analysis in [docs/PRIVACY_AUDIT.md](docs/PRIVACY_AUDIT.md).

| Feature | Fun Print / iPrint (Stock) | **Open Thermal Print** |
|---|---|---|
| **Internet permission** | Yes (phones home &amp; ad servers) | **None** — OS blocks all network sockets |
| **Ads, trackers, &amp; analytics** | ByteDance/Pangle, Getui, DCloud, Firebase, Alibaba OSS | **Zero** |
| **Server lockout check** | Fun Print checks printer serial with its server before printing | **Never** — works 100% offline |
| **Permissions requested** | Location, Microphone, Phone State, Ad ID, Camera | **Bluetooth only** |
| **Printer support** | Split across separate vendor apps | **Both dialects in one app** (`22 21` + `51 78`) |
| **Source code** | Closed | **MIT open source** |

---

## Supported Printers

Hardware that looks the same on the outside speaks one of two Bluetooth LE protocols. On connect, the app runs a **live 2-way dialect auto-probe** (`22 21` and `51 78` status handshakes) and automatically locks onto whichever protocol responds (with a manual switcher in the Printer tab):

- **`22 21` dialect (verified on hardware):** MXW01, MXW009, MXW010, V5X series (advertises service `AF30` / `AE30`).
- **`51 78` dialect (verified on hardware — SC03h):** SC03h, GB01, GB02, GB03, GT01, MX06, MX08, X5, X6, V5G, P-series, BQ-series, and compatible 203 DPI 58 mm "cat" printers (including `51 78` printers that advertise `AF30`).

> **Hardware notes:** Both **MXW01 (`22 21`)** and **SC03h (`51 78` classic)** are verified printing cleanly on real hardware with the public release APK (live battery % and temperature decoded on MXW01). Some MXW01 firmware variants demand a vendor `B3` challenge signature; device-specific keys are intentionally kept out of this clean-room repo (see [docs/BUILDING.md](docs/BUILDING.md)).

---

## Features

- **Create anything:** Photos (Atkinson, Floyd-Steinberg, or Threshold dithering, brightness/contrast, explicit **Left/Right 90° rotation**, and quick **Change / Clear photo** buttons above the preview), Text, Notes (sticky, gift tag, name badge, dated, receipt), Labels, Stickers, Doodle canvas, Collage, QR Codes, Checklists, and Banners.
- **Save paper:** Automatic blank-margin trimming, vertical gap squeezing, print queue, 40 mm tear-off calibration ruler, **per-printer tear-off feed** (`12 mm` default for MXW01 / `5 mm` default for Classic `51 78`), and live `mm` paper-saved preview.
- **Live 2-way dialect auto-probe:** Automatically detects `22 21` vs `51 78` on connect (even when classic printers like `SC03h` advertise `AF30`) plus a manual protocol switcher in the Printer tab.
- **Share to print:** Share any photo from your gallery straight into Thermal Print (Android).
- **Desktop CLI (`otp`):** Print images and text from Linux, macOS, or Windows via Python in [`tools/`](tools/).
- **Built-in BLE log:** View, copy, or share raw BLE hex frames from the **Log** tab for troubleshooting new printer models — still with zero internet permission.

---

## Project Status

- [x] Verified on real **MXW01** hardware (`22 21` dialect, live battery &amp; temp readout) and **SC03h** hardware (`51 78` classic dialect)
- [x] Live 2-way dialect auto-probe on connect + manual Classic (`51 78`) / MXW (`22 21`) switcher
- [x] Material 3 light/dark stationery UI, serrated receipt preview, Left/Right 90° rotation, quick Change/Clear photo buttons, per-printer tear-off feed (`12 mm` MXW01 / `5 mm` Classic), Atkinson dithering, print history
- [x] Desktop Python CLI (`otp scan`, `print-image`, `print-text`, `feed`, `status`) + 28 unit tests
- [x] Signed GitHub Releases (APK + Play Store AAB + `SHA256SUMS.txt`) &amp; iOS CI build
- [ ] Hardware test on a die-cut label printer with an optical gap sensor
- [ ] 4-bit grayscale photo mode &amp; remaining undocumented opcodes (`B7`–`BC`, `D0`–`D6`, `F0`–`F6`)
- [ ] F-Droid / Google Play / App Store listings (see [docs/STORE_RELEASE.md](docs/STORE_RELEASE.md))

---

## Repository Layout

| Path | Contents |
|---|---|
| `app/` | Flutter Android &amp; iOS app (Bluetooth-only, zero `INTERNET` permission) |
| `tools/otp/` | Python reference implementation &amp; `otp` desktop CLI |
| [`docs/PROTOCOL.md`](docs/PROTOCOL.md) | Clean-room BLE protocol documentation (`51 78` and `22 21`) |
| [`docs/PRIVACY_AUDIT.md`](docs/PRIVACY_AUDIT.md) | Static privacy audit of Fun Print and iPrint |
| [`docs/BUILDING.md`](docs/BUILDING.md) | Build instructions, signing, and local `challenge.json` notes |
| [`docs/STORE_RELEASE.md`](docs/STORE_RELEASE.md) | Google Play, Apple App Store, and F-Droid publishing guide |
| [`PRIVACY_POLICY.md`](PRIVACY_POLICY.md) | Plain-English zero-data privacy policy |
| `fastlane/metadata/` | Play Store &amp; F-Droid listing text, icons, and changelogs |

## Clean-Room Policy &amp; Credits

This repository contains **no vendor code, APKs, decompiled sources, or vendor assets**. All protocol facts are documented in our own words and all code is written from scratch for interoperability with printers you own.

Open projects that helped confirm or cross-check protocol bytes: [NaitLee/Cat-Printer](https://github.com/NaitLee/Cat-Printer), [rbaron/catprinter](https://github.com/rbaron/catprinter), and [dave9123/MXW01-catprinter](https://github.com/dave9123/MXW01-catprinter).

## Related Spyware-Free Hardware Replacements

- **[open-jl-dashcam](https://github.com/RivasMario/open-jl-dashcam)** — Zero-internet replacement for the FVision (`com.fvision.camera`) USB dashcam app on ATOTO / FYT / Joying Android car head units, plus an ATOTO spyware audit &amp; debloat tool.

## License

MIT — see [LICENSE](LICENSE).
