# Release LidarScan on the App Store

Everything in the repository is prepared for version 1.0.0 (build 1). The steps below need your Apple account, a Mac and a LiDAR iPhone. Requirements were checked against Apple's documentation on December 26, 2026.

## What is in the repository

| Item | Location |
| --- | --- |
| App icon, all sizes, no transparency | `ios/Runner/Assets.xcassets/AppIcon.appiconset` |
| Dark launch screen with logo | `ios/Runner/Base.lproj/LaunchScreen.storyboard` |
| Camera text, encryption answer, device requirements | `ios/Runner/Info.plist` |
| Privacy manifest | `ios/Runner/PrivacyInfo.xcprivacy` |
| Privacy policy inside the app | `lib/about.dart` |
| Public support page and privacy policy | `docs/` |
| Store text, categories, copyright, review notes | `appstore/metadata/` |
| Draft screenshots | `appstore/screenshots/draft/` |
| Signed release build | `release-mac.sh`, `ios/ExportOptions.plist` |
| Automatic checks of all of the above | `test/app_store_test.dart` |

The app is iPhone only. The iPad settings would have failed upload validation because the app supports only portrait there. iPad support can be added in a later version, but Apple does not let you remove it once released.

## 1. Before the first upload

- [ ] Use the existing Apple Developer team of ARHIM d.o.o., Team ID `RUTH2P4SPV`. Check at [developer.apple.com/account](https://developer.apple.com/account) that the membership is active and that no agreements are waiting. The Xcode project already selects this team. Your Apple account needs the Account Holder, Admin or App Manager role to create the app.
- [ ] Test installs named Arhscan used another bundle ID. LidarScan installs beside them and cannot see their scans. Export the scans you want to keep before deleting the old app.
- [ ] Confirm the bundle ID. Register `si.arhim.lidarscan` in the ARHIM team. Automatic signing in Xcode does this on the first build. The ID cannot change after the first upload.
- [ ] Check that `lidarscan@arhim.si` receives mail. The app and the support page show this address.
- [x] Upload `docs/index.html` and `docs/privacy.html` to the `lidarscan` folder on ARHIM's website. They need no other files. Both were online and matched these files on December 26, 2026. Apple rejects the app if they do not load. Upload them again whenever they change here.
  - Support: https://www.arhim.si/lidarscan/
  - Privacy: https://www.arhim.si/lidarscan/privacy.html

## 2. Test on a LiDAR iPhone

- [ ] Run **Product → Test** in Xcode.
- [ ] Install a Release build and complete the [real-device acceptance run](MAC_DEVELOPMENT.md#5-first-real-device-acceptance-run).
- [ ] Deny camera access, then tap **New Scan**. A message must appear and the close button must work.
- [ ] Try **New Scan** on an iPhone without LiDAR if you can borrow one. App Review may use such a device.
- [ ] Export a scan to E57 and LAS and open both files in your target software. The store text promises both formats.

## 3. Screenshots and review video

App Store Connect needs at least one screenshot for the medium Dynamic Island size: **1179 × 2556** or **1206 × 2622**. Add **1320 × 2868** for large iPhones. Use PNG or JPEG without transparency, up to ten per size. iPad screenshots are not needed.

Take final screenshots on the iPhone. The most important one shows a scan in progress. Suggested order:

1. Scanning a room with coverage colors
2. Finished room in the 3D viewer
3. Two-point measurement
4. Export to E57 or LAS
5. Saved scans

Do not show private rooms or people without permission. Use real scans in the final images. The files in `draft/` show the real app screens with a computer-generated demo room and a substitute font, so treat them as layout previews. To render them again after a design change:

```bash
flutter test tool/store_screenshots_test.dart --dart-define=SCAN=path/to/scan.arhscan
```

- [ ] Record a screen video of about one minute on the iPhone: New Scan, scanning, Finish, 3D view, export. Attach it to the review information. It lets the reviewer see the app without a LiDAR device.

## 4. Build and upload

Use Xcode 26 or later. From April 2027 Apple requires the iOS 27 SDK.

```bash
bash release-mac.sh
```

The script checks the SDK and signing, runs the tests, builds the `.ipa` and confirms that it contains the privacy manifest. It does not upload anything. Drag the resulting file into Apple's **Transporter** app, or open `build/ios/archive/Runner.xcarchive` in Xcode and choose **Distribute App**.

- [ ] Install the build through TestFlight and repeat one scan and one export.

For each later upload raise the version in `pubspec.yaml`, for example `1.0.1+2`. The number after `+` must grow with every upload.

## 5. App Store Connect

Create the app: iOS, English (U.S.), your bundle ID, any SKU such as `lidarscan-ios`. Copy the text from `appstore/metadata/en-US`.

| Section | Answer |
| --- | --- |
| Name and subtitle | `name.txt`, `subtitle.txt`. The name must be free on the App Store. If LidarScan is taken, use `LidarScan: Point Clouds`. |
| Category | Utilities, secondary Productivity |
| App Privacy | **Data Not Collected**, plus the privacy policy address |
| Age rating | Answer **No** or **None** to every question. The expected result is 4+. |
| Encryption | Already answered by `ITSAppUsesNonExemptEncryption` in the build |
| Content rights | No third-party content |
| Regulated medical device | No |
| License agreement | Apple's standard agreement |
| Price | Your choice. The store text says there is no subscription. |
| Mac and Apple Vision Pro availability | Turn both off. They have no rear LiDAR capture. |
| EU trader status | Required for distribution in the EU. ARHIM may already have declared it for this account, so check first. A company publishing in the course of its business normally counts as a trader. Its address, phone and email then appear on the store page, so choose contact details that can be public. |
| Review information | Your name, phone and email, no sign-in, `review_information/notes.txt`, the video |
| Version release | Manual release gives you control over the date |

- [ ] Choose the uploaded build, save and select **Add for Review**.

## Points a reviewer may raise

| Risk | Preparation |
| --- | --- |
| The app does nothing on a phone without LiDAR | The app explains the requirement. The store text, review notes and video cover it too. |
| Store text does not match the app | Remove E57 or LAS from the subtitle, promotional text, description, review notes and support page if a format is not ready. |
| Measurements presented as exact | App and store text call them approximate. Keep this wording. |
| Privacy answers change | Update the policy, the manifest and App Privacy together if you ever add analytics, crash reporting or uploads. |

## Apple references

- [Screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/)
- [Upcoming requirements](https://developer.apple.com/news/upcoming-requirements/)
- [Submitting apps](https://developer.apple.com/app-store/submitting/)
- [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
