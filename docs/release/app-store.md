# App Store release

A checklist for publishing LidarScan. You need a Mac with Xcode 26 or later, a LiDAR iPhone and access to the ARHIM d.o.o. Apple Developer team as Account Holder, Admin or App Manager.

Apple's requirements were last checked on December 26, 2026. From April 2027 Apple requires the iOS 27 SDK.

## 1. Prepare

- [ ] The [developer account](https://developer.apple.com/account) is active and has no agreements waiting.
- [ ] `lidarscan@arhim.si` receives mail.
- [ ] The [support page](https://www.arhim.si/lidarscan/) and [privacy policy](https://www.arhim.si/lidarscan/privacy.html) load and match `docs/index.html` and `docs/privacy.html`. Upload the files again if they have changed. Apple rejects the app if these pages do not load.
- [ ] The version in `pubspec.yaml` is correct. The first release is `1.0.0+1`. The number after `+` must grow with every upload.

The bundle ID is `si.arhim.lidarscan`. It cannot change after the first upload.

## 2. Test

- [ ] The Swift tests pass (**⌘U** in Xcode).
- [ ] The [iPhone checklist](../development/testing.md#iphone-checklist) is complete.
- [ ] If you can borrow an iPhone without LiDAR: **New Scan** explains that LiDAR is required, and the close button works.

## 3. Take screenshots and a video

Take these on the iPhone with real scans. Do not show private rooms or people without permission.

- [ ] Screenshots for the medium size, **1179 × 2556** or **1206 × 2622** (required)
- [ ] Screenshots for large iPhones, **1320 × 2868** (recommended)
- [ ] A one-minute screen recording: New Scan, scanning, Finish, 3D view, export. It shows the reviewer how the app works without a LiDAR device.

Use PNG or JPEG without transparency, up to ten per size. Suggested order:

1. Scanning a room with coverage colors
2. The finished room in 3D
3. Measuring a distance
4. Exporting to E57 or LAS
5. Saved scans

The images in `appstore/screenshots/draft/` show a computer-generated room. Use them only as layout examples.

## 4. Build and upload

```bash
bash release-mac.sh
```

The script checks the setup, runs the tests and builds a signed `.ipa`. It does not upload anything.

- [ ] Drag the `.ipa` from `build/ios/ipa` into Apple's **Transporter** app.
- [ ] Install the build through TestFlight, then record and export one scan.

## 5. Fill in App Store Connect

Create an iOS app in English (U.S.) with the bundle ID above and any SKU, for example `lidarscan-ios`. The texts are in `appstore/metadata/`.

| Section | Answer |
| --- | --- |
| Name | `LidarScan`. If it is taken, use `LidarScan: Point Clouds`. |
| Category | Utilities, secondary Productivity |
| App Privacy | **Data Not Collected** |
| Age rating | **No** or **None** to every question. Expected result: 4+. |
| Encryption | Already answered in the build |
| Content rights | No third-party content |
| Regulated medical device | No |
| License agreement | Apple's standard agreement |
| Price | Your choice. The store text says there is no subscription. |
| Mac and Apple Vision Pro | Turn both off |
| EU trader status | Required for sale in the EU. Check whether ARHIM has already declared it. The company address, phone and email become public. |
| Review information | Your contact details, no sign-in, the text from `review_information/notes.txt` and the video |
| Version release | Manual, so you choose the date |

- [ ] Select the uploaded build, save and choose **Add for Review**.

## Before you submit

- [ ] Every feature in the store text works in this build, especially E57 and LAS export.
- [ ] Measurements are described as approximate everywhere.
- [ ] The privacy answers are still true. If you add analytics, crash reporting or uploads, update the policy, `PrivacyInfo.xcprivacy` and App Privacy together.

## Apple references

- [Screenshot sizes](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/)
- [Upcoming requirements](https://developer.apple.com/news/upcoming-requirements/)
- [Submitting apps](https://developer.apple.com/app-store/submitting/)
- [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
