# Privacy Policy — Open Thermal Print

**Effective Date:** December 10, 2026  
**Application:** Open Thermal Print (`io.github.rivasmario.open_thermal_print`)  
**Repository:** https://github.com/RivasMario/open-thermal-print

## Summary

**Open Thermal Print collects, stores, and transmits zero personal data.**  
The app works 100% offline. It contains no advertisements, no analytics, no crash-reporting SDKs, no user accounts, and no server connections.

## Network Access

- On Android, Open Thermal Print does **not** request the `INTERNET` permission. The operating system prevents the app from opening network sockets.
- On iOS and the desktop CLI (`otp`), the software makes no network requests of any kind.

## Permissions and How They Are Used

| Permission | Platform | Purpose |
|---|---|---|
| Bluetooth (`BLUETOOTH_SCAN` with `neverForLocation`, `BLUETOOTH_CONNECT`, `NSBluetoothAlwaysUsageDescription`) | Android / iOS | Discover and connect directly to nearby Bluetooth Low Energy (BLE) mini thermal printers and send 1-bit print bitmaps. |
| Location (`ACCESS_FINE_LOCATION`, `maxSdkVersion="30"`) | Android 11 and older only | Required solely by older versions of Android to perform BLE device scanning. Location data is never read, stored, or transmitted. On Android 12+, `neverForLocation` is declared and location permission is not requested. |
| Photos / Media (`NSPhotoLibraryUsageDescription` / system photo picker) | Android / iOS | Optional. Used only when you choose an image from your device to resize, dither, and print. |
| Camera (`NSCameraUsageDescription`) | Android / iOS | Optional. Used only when you choose to take a photo to print immediately. |

## On-Device Processing & Storage

- All image resizing, dithering, text layout, QR code generation, and paper-saving operations happen strictly on your device.
- Photos and text you print are converted to 1-bit monochrome rows and sent only over local Bluetooth LE to the printer you select.
- App preferences (such as print density, dithering mode, last paired printer name, and optional local print history) are stored exclusively in local device storage and can be cleared at any time by clearing app data or uninstalling the app.

## Third-Party Services

Open Thermal Print does **not** integrate any third-party analytics, advertising, cloud storage, or authentication services. Unlike some vendor printer apps, it does not contact any vendor server to check or authorize your printer.

## Children's Privacy

Because Open Thermal Print collects no data from any user, it does not knowingly collect personal information from children.

## Changes to This Policy

If this policy is updated in a future release, the updated version will be published in this repository with a new effective date.

## Contact

Open Thermal Print is open-source software licensed under the MIT License. For privacy questions or security reports, please open an issue at:  
https://github.com/RivasMario/open-thermal-print/issues
