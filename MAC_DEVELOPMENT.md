# LidarScan · Mac development guide

**First goal** — Capture a real corner on an iPhone, transfer the recording to Windows, then check scale, orientation and RGB in a point cloud viewer. Until that works, keep scans short and retain the original files.

The Mac builds the iOS app. The Windows application processes recordings and exports E57 and PLY. There is no macOS desktop target. You can develop the iPhone app without setting up Python on your Mac.

## 1. Get the code

**Local update for the start screen, standalone launch and compressed scans.** This version is supplied as `arhscan.bundle`. GitHub may still hold the previous version. To update a clean existing checkout with the file in Downloads, run these commands from the repository root. Check `git status` first and save any local work, especially Xcode signing changes.

```bash
git status -sb
git fetch ~/Downloads/arhscan.bundle main
git merge --ff-only FETCH_HEAD
bash prepare-mac.sh
```

If Git reports diverging commits, keep your changes and inspect `git log --oneline --left-right HEAD...FETCH_HEAD`. A separate clone with `git clone ~/Downloads/arhscan.bundle arhscan-compact` lets you try the update independently. Run the new Runner from Xcode on the phone. Check that the **Compact** and **Lossless** selector appears before starting a scan.

For a new checkout from GitHub, run these commands in the directory where you keep projects.

```bash
git clone https://github.com/malamalca/arhscan.git
cd arhscan
```

For an existing checkout, run `git status -sb` first. With a clean working tree on `main`, use `git pull --ff-only origin main`. Keep any local signing or code changes you need before updating.

For an offline checkout, put the transfer file in a directory of your choice. From that directory run `git clone ./arhscan.bundle arhscan` and then `cd arhscan`. The bundle contains the history at the time of export. To connect that clone to GitHub later, first check `git remote -v`. If origin points to the bundle, run the following.

```bash
git remote set-url origin https://github.com/malamalca/arhscan.git
git fetch origin
git status -sb
```

A bundle can contain commits that have not reached GitHub. Inspect differences with `git log --oneline --left-right origin/main...HEAD` before merging or pushing.

## 2. Prepare the Mac

- Install the full Xcode app and finish its initial setup, including the iOS SDK. Use an Xcode release compatible with the iOS version on your phone.
- Install Flutter stable. The Windows baseline used Flutter 3.44.7 with Dart 3.12.2. The package requires Dart 3.12 or later within the 3.x series. Starting with the same Flutter release helps keep dependency changes separate from porting issues.
- Use an iPhone with a rear LiDAR scanner in portrait. The app requires iOS 15 or later. A simulator can help with UI work but cannot verify depth capture.
- Check [Flutter's iOS setup guide](https://docs.flutter.dev/platform-integration/ios/setup) for Xcode components, trust, and device setup.

From the directory containing `pubspec.yaml`, run the checks below. Focus on the Flutter and iOS sections of the doctor report.

```bash
git status -sb
git log -1 --oneline
flutter --version
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-path
flutter doctor -v
bash prepare-mac.sh
```

The [setup script](prepare-mac.sh) checks Xcode, resolves Flutter packages, runs analysis and widget tests, builds an unsigned release app, and opens `ios/Runner.xcworkspace`. It stops on the first failure. The first run may download SDK artifacts. The unsigned build checks compilation. Installing on a phone requires signing.

If a step fails, run the matching command below from the repository root to isolate it. Keep the first compiler error and its file and line number.

```bash
flutter pub get
flutter analyze --no-pub
flutter test --no-pub -r expanded
flutter build ios --release --no-codesign --no-pub
open ios/Runner.xcworkspace
```

## 3. Sign, install and test

1. Connect the unlocked iPhone to the Mac and trust the computer. Enable Developer Mode if prompted. Check that `flutter devices` lists the phone.
2. In Xcode add your Apple account. Select the blue **Runner** project, then **TARGETS → Runner → Signing & Capabilities**. Enable automatic signing and select the ARHIM d.o.o. team. Keep the bundle ID `si.arhim.lidarscan`. If Xcode reports signing errors on RunnerTests, use the same team and a distinct test bundle ID.
3. Keep the signing team and bundle ID when updating an existing installation. Earlier test builds named Arhscan had another bundle ID, so export their scans before deleting them. Avoid uninstalling the app, which can remove recordings. Select the **Runner** scheme and physical phone. Confirm **Product → Scheme → Edit Scheme → Run → Info → Build Configuration** is **Release**. Press **⌘R**. Close the app, disconnect the cable and reopen it from the Home Screen. Check that the centered menu appears and camera access is requested only after tapping **New Scan**. If Xcode still installs Debug, use `flutter run --release -d DEVICE_ID` after signing.
4. Run **Product → Test** or **⌘U** on the Runner scheme. The [native tests](ios/RunnerTests/RunnerTests.swift) check the 96-byte header, compression round trip, checksum and repeat filter. These tests run without exercising LiDAR.
5. Check `git diff -- ios/Runner.xcodeproj/project.pbxproj` after configuring signing. Review changes before committing. Keep personal development team settings, signing certificates, provisioning profiles and recordings out of shared commits.

For more detail see [Flutter's iOS deployment guide](https://docs.flutter.dev/deployment/ios).

## 4. Day-to-day development

For development with hot reload, use the commands below. A Debug installation on a physical iPhone needs an attached debugger. Before using it away from your Mac, reinstall with `flutter run --release -d "$DEVICE_ID"`. Replace the sample value on the second line.

```bash
flutter devices
DEVICE_ID='replace-with-the-iPhone-device-id'
flutter run -d "$DEVICE_ID"
```

Use `r` for Dart hot reload and `R` for a Dart restart. Finish any active recording before restarting. For changes to Swift, Info.plist or native registration, stop the app and build it again. [Flutter's hot reload guide](https://docs.flutter.dev/tools/hot-reload) explains the distinction.

For frame rate, heat and memory checks, stop the debug session and run `flutter run --profile -d "$DEVICE_ID"` in the same terminal. Use Xcode Instruments for memory and CPU profiling. Start with one minute of scanning, then try five minutes. Track recorded frame count, file size and any interruption or thermal warning.

### Where to change things

| File | Responsibility |
| --- | --- |
| [lib/main.dart](lib/main.dart) | Selects the capture UI on iOS and the studio on Windows. |
| [lib/scan_home.dart](lib/scan_home.dart) | Centered home screen. Only New Scan mounts the camera view. |
| [lib/saved_scans.dart](lib/saved_scans.dart) | File browser, sharing and delete confirmation. |
| [lib/scan_viewer.dart](lib/scan_viewer.dart) and [lib/scan_preview.dart](lib/scan_preview.dart) | iPhone viewer and preview sampling. |
| [lib/scan_reader.dart](lib/scan_reader.dart) | Background frame decoding and projection for both preview and export. |
| [lib/export_screen.dart](lib/export_screen.dart) and [lib/scan_export.dart](lib/scan_export.dart) | iPhone format selection, local E57 and LAS conversion and sharing of original recordings. |
| [lib/recent_scans.dart](lib/recent_scans.dart) | Local Windows history and file selection. |
| [lib/capture.dart](lib/capture.dart) | Camera platform view, controls, status polling and messages. |
| [ios/Runner/AppDelegate.swift](ios/Runner/AppDelegate.swift) | Registers the platform view and handles the saved scan library, sharing and deletion. |
| [ios/Runner/Scanner.swift](ios/Runner/Scanner.swift) | ARKit session, rendering, tracking gate, recording and overlay. |
| [ios/Runner/Glass.swift](ios/Runner/Glass.swift) | Window classification, manual frame corners and ray intersections. See the [v3 format](README.md#arhscan3-format) for glass-enabled files. |
| [MarkerDetector.c](ios/Runner/MarkerDetector.c) and [LiveMarkers.swift](ios/Runner/LiveMarkers.swift) | Detect 4×4 ArUco codes, check depth and repeated observations, retain the marker region and draw the camera outline. |
| [lib/scan_minimap.dart](lib/scan_minimap.dart) | Projects sampled surfaces, camera heading and recorded path in 3D or top view. |
| [lib/capture_resources.dart](lib/capture_resources.dart) | Estimates time to each recording limit and displays battery, disk space and thermal warnings. |
| [ios/Runner/Info.plist](ios/Runner/Info.plist) | Camera usage description, portrait orientation and Files visibility. |
| [processor/scan.py](processor/scan.py) | Reads frames, projects them into 3D, selects points per voxel and writes E57/PLY. |
| [lib/studio.dart](lib/studio.dart) and [lib/cloud.dart](lib/cloud.dart) | Windows processor launcher and filters, shared 3D renderer and touch controls. |
| [test/capture_test.dart](test/capture_test.dart) | Simulates the native camera channel and exercises capture controls. |
| [processor/test_scan.py](processor/test_scan.py) | Synthetic round trip, confidence filtering, coordinate axes, damaged and truncated files. |

### Capture behavior to preserve

- The Flutter platform view type is `arhscan/camera`. Each view has a method channel named `arhscan/camera/<viewId>`. Status is polled every 350 ms. Frames stay on the native side.
- Battery monitoring is enabled for the camera session. The recorder samples free space on its volume every five seconds and subtracts newly written bytes between samples. Device readings and estimates stay on the phone and out of recorded files. The disk space display uses privacy manifest reason `85F4.1`. The checks before recording and exporting use `E174.1`.
- The normal command sequence is `ready → start → recording → pause → paused → resume → recording → stop → saved → close`. **Finish** closes the session and returns to the menu. Stopping while paused is valid. **Saved Scans** uses `arhscan/library` methods `list`, `previewPath`, `share` and `delete` independently of the camera. Preview, export and deletion require a matching filename, byte count and modification time in the current list. For E57 and LAS, `share` also receives a temporary `exportPath` and replies when sharing finishes so Flutter can remove the file.
- Starting and resuming require recent normal tracking and a depth confidence map. Limited tracking skips frames. A pause keeps the session alive. Backgrounding or interruption can finalize the recording. A zero-frame recording is discarded.
- A serial worker processes one retained frame at a time. The preview target is up to 20 Hz, or 12 Hz when the phone is hot. Always show the camera image and its overlay from the same frame. Updating them separately makes the overlay lag and jump. Recording accepts frames at least 0.24 s apart. The current elapsed counter sums accepted intervals with a cap, so use a separate timer for performance measurements.
- The [coverage overlay](README.md#scanning-quality-assistant) uses a 5 cm grid. Red stripes flag unusable depth. A first observation is amber. A repeat is blue until a later view is at least 10 cm and 6° from the first with high confidence in either view. Only then does the cell turn green. The map uses depth before Compact filtering and updates only on recording keyframes.
- The initial warning thresholds are 0.65 m/s translation, 50°/s rotation, under 15% usable depth or under 25% overlap with previous coverage. Routine warnings require two consecutive keyframes. ARKit relocalization, a gap of at least one second or a jump over 0.5 m at more than 2.5 m/s flags possible drift for about four seconds. Resume resets motion history. Validate these heuristics on the phone before tuning them.
- The minimap uses up to 4,096 sample points and 1,024 path vertices. The camera payload contains position and forward direction. Each entry is four Float32 values in ARKit axes. A path vertex with a fourth value of one starts a new segment. The map is transient and leaves the recording format unchanged.
- The marker detector reads the camera Y plane at depth resolution. It checks all four rotations of DICT_4X4_50 with exact payload bits. The phone requires at least 40 usable samples in the central patch and 75% within 4 cm of its median depth. Counted centers must remain within 5 cm of the first accepted position. The desktop performs its own stricter registration checks. Run the native Runner tests and use [the detector comparison script](tool/check_markers.py) for synthetic OpenCV checks.
- Preview orientation and storage orientation differ. The app rotates both the camera and mask for portrait display. The on-disk depth and sampled RGB stay in sensor orientation. Avoid rotating them a second time during projection.
- The [v2 recording specification](README.md#arhscan2-format) covers frame compression and repeat filtering. The [v1 specification](README.md#arhscan1-format) defines pixel layout and coordinate transforms. Both versions use the same file extension. The start command for lossless mode is `startLossless`. Compare both modes on the same path and verify that the updated Windows reader opens both files. Preserve existing readers when changing the format.

## 5. First real-device acceptance run

Use a bright, matte room with a door, a colored item on one side and at least one independently measured distance. Record the distance between identifiable endpoints before scanning.

| Check | Expected observation |
| --- | --- |
| Launch twice from the Home Screen and choose Saved Scans | Tap a filename to open the 3D viewer without starting the camera. Check that the export icon opens the same format picker from the viewer and the list. |
| Export all three formats | Cancel the share sheet and choose a different format. Save E57 and LAS to Files and compare point counts, scale and RGB in CloudCompare. Check that ARHSCAN matches the original byte for byte. |
| Preview Compact and Lossless recordings | Check orientation and colors. Drag to orbit, pinch to zoom and pan with two fingers. Try Fit, Top, Height and Measure. Back out while loading a long scan and open a different one. |
| Tap the trash icon for a disposable recording | Cancel keeps the recording. Confirming Delete removes only that recording from Saved Scans and Files. Return to the menu and tap New Scan to open the camera. |
| Hold a corner in view for 10 seconds, then move sideways 0.5 m at a range of 2 m | Amber turns blue when stationary. The sideways pass should turn high confidence areas green. Inspect the multi-angle percentage. |
| Leave the phone untouched longer than its Auto-Lock interval during camera preview, recording and pause | The screen stays awake in all three modes. Finish or close the camera and verify that normal idle dimming returns on the home menu. Repeat after backgrounding the app and returning. |
| Check the battery and free space, record for 15 seconds, pause and connect power | The estimate replaces Estimating after five recorded seconds. Pausing stops recording progress. Connecting power changes the battery icon and resets the discharge estimate. |
| Simulate serious and critical thermal states in Xcode | Check that the warning remains visible alongside tracking guidance and that Finish still works. Return to nominal and verify the heat warning clears. |
| Keep the critical thermal state for 25 seconds while recording | The recording stops after about 20 seconds and appears in Saved Scans. |
| Compare the camera view with the room, then move quickly | The image is upright, fills the screen and is not mirrored. The overlay stays on the same surfaces while the phone moves. |
| Export a long recording without touching the phone | The screen stays awake until the share sheet opens. Cancel Save to Files, then choose another destination in the same sheet. |
| Deny camera access, then tap New Scan | **Open Settings** opens the LidarScan page in Settings. |
| Walk an L shape and tap the minimap twice | Check that the arrow follows turns, the path starts at the white ring, and the same surfaces appear in top and 3D views. Pause and move slightly. Only the camera marker should move. |
| Record sheets 1 and 2 in Compact, then start a Lossless recording at the same doorway | Check label placement and rotation. Each sheet should go from yellow to mint. Pause should freeze counts. The second recording should list both shared IDs after two accepted views each. Verify both IDs in the Windows report. |
| Show two copies of one ID together | Both should show an orange duplicate warning. Neither should increment the saved count. |
| Lose tracking briefly, then return to a familiar corner | The minimap shows the last known position. No line should bridge the missing interval. Check for a drift warning after relocalization. |
| Turn quickly, then return to the same corner | Watch for motion or tracking warnings, followed by recovery. A one second gap in saved frames should prompt a drift check when depth returns. |
| Pause for five seconds and move slightly | The image continues updating. Frame count, file size and multi-angle percentage stay fixed. Resume should not report drift from the pause. |
| Resume, sweep through a doorway and return | Recording continues when tracking is normal. Inspect the first wall for double edges later. Finish after about 30–60 seconds. |
| Finish, share and start a new scan | The finished file remains in **Files → On My iPhone → LidarScan**. A new recording has a separate filename. |
| Enable [Stop at glass](README.md#stop-at-glass) and scan a framed window with a chair in front and a visible target behind it within 5 m | Check Auto count and purple coverage. The chair should keep its usual color. Move sideways and inspect the frame edges and adjacent open space. The frame should survive when seen from the side. Look away and back. The Auto count should not drop unless ARKit identifies the surface as something else. Repeat with Auto off, pause, mark opposite solid corners, undo and mark again. |
| Finish with the manual pane enabled after recording the target through glass earlier | Confirm the target is absent in the saved preview, phone LAS/E57 and Windows cloud. Confirm the chair and points beside the window remain. Repeat in both capture modes. Check that a direct observation from the other side survives. |
| Transfer the completed file to Windows | **Open scan** loads the recording. Check the displayed filename, frame count and bounds. No partial-frame warning is expected for a normal stop. |
| Export E57 and reopen independently | Check Z up, meter scale, color alignment, left/right placement, and a known dimension in CloudCompare or Archicad. Measure the error and retain the original file. |

On the existing Windows machine, launch **Start LidarScan.cmd** from the project root. For a fresh Windows clone run **Setup Windows.cmd** first. Start with **20 mm**, **4 m**, **Medium + high**. The Windows preview draws a sample and overlapping points may show through. Export uses the full filtered cloud. The local origin is the initial AR session camera position, which may precede the recording. A negative floor elevation is normal.

A segment stops at around 1 GB or 600,000 observed coverage cells. The processor limits output to six million voxels. Increase spacing on large recordings. Voxel size describes point selection, not the measurement error.

### Record a test result

Copy this template into your development notes. Use an anonymous scan label and keep the raw recording outside the repository.

```text
Commit / Flutter / Xcode
Phone model / iOS / debug or profile
Scene / duration / keyframes / MB
Tracking interruptions / pauses
Depth range / confidence / voxel spacing
Processed points / partial-frame warning
Measured distance / E57 distance / signed difference in mm
Return wall separation in mm / color alignment / axis orientation
Viewer and version / pass or follow-up / first reproducible error
```

## 6. Troubleshooting

| Symptom | Next check |
| --- | --- |
| Tapping the icon immediately returns to the Home Screen | Replace the Debug install with a signed Release build using the same bundle ID. If this also fails, inspect the latest Runner crash log in Xcode's Devices and Simulators window. Record the exception type and first failing stack frame. |
| Xcode or the iPhone SDK cannot be found | Inspect `xcode-select -p` and Xcode's command line tools selection. Start full Xcode and finish platform installation. Rerun the SDK check. |
| Missing Generated.xcconfig, Flutter framework or generated package | Run `flutter pub get` and the unsigned build from the repository root. Open the workspace. Do not copy generated Windows build directories to the Mac. |
| Unsigned build succeeds but installation fails | Check team, bundle ID, device support, trust and Developer Mode. Resolve the specific signing message in Xcode. |
| Camera access was denied | Allow camera access for LidarScan in iOS Settings and relaunch the app. |
| Start stays disabled | Read the hint, verify rear LiDAR capability, move slowly toward a textured wall and check tracking plus `sceneDepth?.confidenceMap`. |
| Black preview or missing native method | Check the first Xcode console error, platform view registration and channel ID. Perform a full rebuild after native edits. |
| Preview is correct but export is mirrored or shifted | Check intrinsics scaling, column-major camera pose and sensor orientation in the writer and reader. Compare the native header test with the Python fixture. |
| Windows says damaged or incomplete frames were skipped | Compare transferred byte counts and recopy the finished file. The remaining frames can be read and aligned. Preserve the original before investigating. |
| Doubled walls on return | Compare short and long passes. Use **Align scans → Check loops** on Windows. Inspect the offset and compare against independent measurements. See the [alignment field test](ALIGNMENT.md). |

## 7. Next development work

1. **Verify the phone pipeline.** Resolve any Xcode errors first. Run the native test and the short capture above. Record the first real measurement results. Windows tests cover synthetic data and mocked controls.
2. **Check alignment and reliability.** Repeat the same route three times. Compare independent distances and return-wall offsets. Profile frame processing, memory and storage before increasing scan duration.
3. **Validate whole houses.** Keep original frames. Capture overlapping segments with shared [ArUco targets](markers.html). Check the Windows multi-scan alignment against held-out distances before trusting a merged building.
4. **Support upper façades.** The current depth-resolution RGB records lack the detail needed for distant photogrammetry. Plan calibrated high-resolution photo capture and independent scale checks. Keep photo coverage visually distinct from measured LiDAR coverage.

For the next developer or Codex session, start from this file and the current Git status. A useful first task is “Build the iOS Runner on this Mac, run RunnerTests, and diagnose the first real-device capture. Keep ARHSCAN1 readable by the Windows processor.”
