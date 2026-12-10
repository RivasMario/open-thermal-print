# Privacy audit of vendor apps

Static analysis (package contents, manifest, string references) of the Android apps as installed from the Play Store on 2026-12-10. Lists are what the app package contains and requests; a bundled SDK is not proof that it runs on every launch.

## Fun Print (`com.fun.mxw`, v8.12.01)

**Bundled third-party SDKs**

- ByteDance / Pangle ad SDK (`com.bytedance.sdk.openadsdk`, 15+ ad activities in the manifest) and ByteDance APM performance monitoring (native `libapminsight*`)
- Google Mobile Ads with the advertising-ID module
- Firebase Analytics (measurement) and Firebase Cloud Messaging
- Getui push (`com.igexin`)
- DCloud uni-app runtime with its statistics endpoint (`tongji.dcloud.io`)
- AMap (Gaode) web API

Not trackers, despite the package names: `com.facebook` is only Fresco (an image library), `com.taobao` is the Weex runtime, `com.alibaba` is fastjson.

**Permissions a printer app doesn't need**

`ACCESS_ADSERVICES_AD_ID`, `ACCESS_FINE_LOCATION`, `READ_PHONE_STATE`, `RECORD_AUDIO`, `CAMERA`, `READ_MEDIA_AUDIO`

(BLE scanning on older Android versions requires location permission; on Android 12+ it does not.)

**Servers referenced**

`ocrmath.com` (several subdomains), `yintb.com`, `yintibao.com`, `zuoyebang.cc`, `baidu.com`, `amap.com`, `dcloud.io`, `bspapp.com`, `doubleclick.net`

## iPrint (`com.frogtosea.iprint`, v1.3.88)

**Bundled third-party SDKs**

- Firebase Crashlytics
- Google Play services location
- Google Play Billing
- Uploads to an Alibaba Cloud OSS bucket in Hangzhou (`xwch-user-data`), referenced by URL

Not a tracker: `com.alibaba` is fastjson.

**Permissions a printer app doesn't need**

`ACCESS_FINE_LOCATION`, `READ_PHONE_STATE`, `CAMERA` (camera is used for scanning, but is optional)

**Servers referenced**

`aliyuncs.com` (OSS, Hangzhou), `afanti100.com`, `100tal.com`, `bcebos.com`, `cdnjtzy.com`

## Goal for open-thermal-print

Bluetooth permissions only. No internet permission, no analytics, no ads.
