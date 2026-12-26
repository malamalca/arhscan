# Build the iPhone app

The iPhone app is built on a Mac. You do not need Python for it. The Windows app has its own [setup guide](../field/windows.md#set-up).

## What you need

- A Mac with the full Xcode app and the iOS SDK
- [Flutter](https://docs.flutter.dev/platform-integration/ios/setup) stable. CI uses 3.44.7.
- An Apple developer account for signing
- An iPhone with rear LiDAR and iOS 15 or later. The simulator cannot record depth.

## 1. Get the code and check your setup

```bash
git clone https://github.com/malamalca/arhscan.git
cd arhscan
bash prepare-mac.sh
```

The script checks Xcode and Flutter, runs the tests, makes an unsigned build and opens the project in Xcode. It stops at the first problem.

## 2. Set up signing

1. Connect the iPhone, unlock it and trust the Mac. Turn on Developer Mode if asked.
2. In Xcode, open **Settings → Accounts** and add your Apple account.
3. Select **Runner → TARGETS → Runner → Signing & Capabilities** and turn on automatic signing.
4. Choose your team:
   - **ARHIM developers:** select ARHIM d.o.o. and keep the bundle ID `si.arhim.lidarscan`.
   - **Everyone else:** select your own team and enter your own bundle ID.

Do not commit personal signing settings, certificates or scans. Check `git diff -- ios/Runner.xcodeproj/project.pbxproj` before each commit.

## 3. Install on the iPhone

```bash
flutter devices
flutter run --release -d DEVICE_ID
```

Replace `DEVICE_ID` with the ID from the first command. Install new versions over the old one, since deleting the app also deletes its scans.

## Day-to-day work

| Task | Command |
| --- | --- |
| Develop with hot reload | `flutter run -d DEVICE_ID` |
| Measure speed and memory | `flutter run --profile -d DEVICE_ID`, then use Xcode Instruments |
| Install for use without the Mac | `flutter run --release -d DEVICE_ID` |
| Run the Swift tests | **⌘U** in Xcode |

Press `r` for hot reload or `R` to restart. Finish any recording first. Changes to Swift files or `Info.plist` need a full rebuild.

## Troubleshooting

| Problem | Try this |
| --- | --- |
| The app closes as soon as you open it from the Home Screen | A debug build is installed. Install a release build. |
| Xcode or the iPhone SDK is not found | Open Xcode once to finish its installation, then check `xcode-select -p` |
| `Generated.xcconfig` or a Flutter package is missing | Run `flutter pub get` and open `ios/Runner.xcworkspace`, not the `.xcodeproj` |
| The unsigned build works but installing fails | Check the team, bundle ID, device trust and Developer Mode |
| The camera preview is black | Look at the first error in the Xcode console, then do a full rebuild |

Next: [run the tests and the iPhone checklist](testing.md).
