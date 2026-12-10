# open-thermal-print

One open-source, tracker-free app for cheap Bluetooth LE mini thermal printers (the "cat printer" family: MXW01, MXW010, V5G, X5, X6, P-series, BQ-series and many more).

These printers are usually sold with vendor apps such as **Fun Print** and **iPrint**. Each app only supports some models, and they ship with ad, push and analytics SDKs plus permissions a printer doesn't need. Hardware that looks the same on the outside speaks the same protocol, so one app can drive all of them.

## Status

Early. Protocol mapping in progress.

- [x] BLE services and framing identified (`51 78 … FF`, CRC-8/0x07)
- [x] Privacy audit of the vendor apps ([docs/PRIVACY_AUDIT.md](docs/PRIVACY_AUDIT.md))
- [ ] Decode every command (`A1`, `A3`, `AF`, `BB`–`BE`, `F2`, …)
- [ ] Desktop CLI: print an image / text from Linux, macOS, Windows (`tools/`)
- [x] Verified on hardware: MXW01 prints (2026-12-10)
- [x] Android app: text, photo, QR, checklist, banner; trims blank paper; Bluetooth-only permissions
- [ ] iOS build
- [ ] Store release (F-Droid, Play Store, App Store)

## Repository layout

| Path | Contents |
|---|---|
| `docs/PROTOCOL.md` | The BLE protocol, written up from our own analysis and captures |
| `docs/PRIVACY_AUDIT.md` | What the vendor apps collect and where they send it |
| `tools/otp/` | Python reference implementation (frame builder, CRC, BLE transport) |

## Clean-room policy

This repo contains **no vendor code, APKs, decompiled sources, images or other vendor assets**. Protocol facts (UUIDs, byte layouts, checksums) are documented in our own words, and all code here is written from scratch. Please keep it that way in pull requests.

This project exists for interoperability with printers you own. It is not affiliated with any printer maker or app vendor.

## License

MIT, see [LICENSE](LICENSE).
