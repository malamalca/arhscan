# Arhscan 0.1

An offline Flutter prototype for recording short LiDAR segments on iPhone and exporting colored, metric point clouds on Windows. The source includes the iOS capture view and Windows viewer. The Mac is needed for signing, compiling and testing the phone app.

## Try it on Windows

On the original PC, double-click **Start Arhscan.cmd** in the project folder. Keep the executable in its build folder so it can find the Python processor. The app builds a synthetic room at startup. The default 20 mm settings should show 24 frames, 107,970 points and bounds of about 4.00 × 3.70 × 2.90 m.

1. Drag to orbit, right-drag to pan and scroll to zoom. The toolbar also offers top view, height coloring and fit.
2. Select **Open scan** to load an iPhone `.arhscan` file. Changing voxel size, confidence or maximum depth reprocesses the original frames.
3. Use **Export E57** or **Export binary PLY**. The viewer samples up to 80,000 points and quantizes preview colors. Exports contain the full filtered cloud and RGB bytes. If loading fails, the previous cloud stays selected. Check the displayed name before exporting.
4. Open the E57 in Archicad or CloudCompare. Check a known length, the vertical axis and the color orientation. Local origin is the AR session's initial camera position. Set project elevation and building orientation separately.

On a new Windows machine, install 64-bit Python 3.11 with the py launcher, Flutter (tested with 3.44.7), and Visual Studio C++ desktop build tools. Run **Setup Windows.cmd** once, then **Start Arhscan.cmd**. The setup downloads pinned Python wheels into .venv and builds the Windows release. During development use `flutter run -d windows`.

## Build and sign on the Mac

1. Clone the repository on your Mac. For an offline transfer, copy arhscan.bundle to the Mac and run `git clone ./arhscan.bundle arhscan` from the folder containing the bundle. Use the same Flutter release or another compatible stable SDK with Dart 3.12. Install Xcode, finish its first-launch setup, and run `flutter doctor -v`. Follow [Flutter's iOS setup guide](https://docs.flutter.dev/platform-integration/ios/setup) for any missing iOS tooling.
2. In Terminal, change to the repository root that contains pubspec.yaml. Run this command to check the toolchain, fetch dependencies, run the Flutter tests, compile the unsigned iOS app and open Xcode.

```sh
bash prepare-mac.sh
```

3. In Xcode select the **Runner target → Signing & Capabilities**. Set a unique bundle identifier and your Apple development team. Keep automatic signing enabled. Connect and trust the LiDAR iPhone and enable Developer Mode if prompted. Select the phone as the destination.
4. Run the Runner scheme. Grant camera access. The included iOS unit test checks the binary header. Run it with Product → Test. For capture performance use `flutter run --profile -d DEVICE_ID` after signing, using the ID from `flutter devices`.
5. The deployment target is iOS 15. Use a physical phone with rear LiDAR in portrait. The simulator cannot capture a scan.

## First field test

- Start with a matte, well-lit corner, two adjoining rooms and a tape or laser measurement. Place a distinct colored object on the left to check orientation. Leave at least 1 GB of available storage.
- Wait for tracking. Tap **Start scan**. Sweep slowly, approximately 1–3 m from the wall. Amber marks 5 cm cells observed in one saved frame. Green means a repeat observation, even if the phone was stationary. Neither color certifies accuracy. Unpainted patches have no matching usable current depth.
- **Pause** stops writing while tracking continues. Stay in the same area and resume. Move through a doorway, include the adjoining wall and return to the start. Try 30–60 seconds for the first recording.
- Tap **Finish**, then **Share**. Alternatively use Files → On My iPhone → Arhscan. Copy the completed file to Windows using a shared folder or USB file sharing. The app never uploads a scan itself. **New scan** keeps the previous file.
- Process at 20 mm and 4 m. Compare a known wall length and doorway width to external measurements. Check the return wall for doubling. Save the original recording for future corrections. Do not rely on unvalidated scans for construction dimensions.

## Scope and limits

- A single continuous ARKit coordinate system per recording. Multiple files remain separate. No registration, loop closure correction, georeferencing, floor detection or validated building accuracy. An interruption may end the segment. Tracking loss skips frames and can introduce a jump.
- The capture view uses Core Image and a depth-aligned coverage overlay. Target rates are up to 20 preview frames/s and about four stored frames/s. The writer stops at 1 GB or 600,000 coverage cells. At 256 × 192 depth samples, expect roughly 95 MB/min. The desktop has a six-million-voxel limit. Increase spacing for large files.
- This format stores RGB sampled at depth resolution. It does not record full-resolution façade photographs. The 5 m software cutoff is an upper bound. Glass, reflective areas, distant façades and roofs may have large gaps. Photogrammetry is future work.
- The Windows preview is an orthographic point plot without hidden-surface removal. Overlapping surfaces may show through. Verify exports in a full point cloud viewer. Temporary point files live under the system temp folder during processing. A crash can leave these files behind.
- Windows release and synthetic E57 round trip tested. Swift syntax and reference bytes checked on Windows. Xcode compilation, physical LiDAR capture, accuracy, and Archicad interoperability still require testing.

## Development

- `ios/Runner/Scanner.swift` owns the camera, capture and file writer. `lib/capture.dart` provides Flutter controls.
- `lib/studio.dart`, `lib/cloud.dart` and `windows/runner/dialogs.h` implement the desktop viewer and file dialogs.
- `processor/scan.py` projects, filters and thins the data. A voxel retains the earliest highest-confidence sample. No plane smoothing is applied.

```powershell
flutter analyze
flutter test
.\.venv\Scripts\python.exe processor\test_scan.py
.\.venv\Scripts\python.exe processor\scan.py demo demo.arhscan
.\.venv\Scripts\python.exe processor\scan.py process demo.arhscan --folder scratch --mm 20 --range 4 --confidence 1
.\.venv\Scripts\python.exe processor\scan.py export demo.e57 --folder scratch
```

### ARHSCAN1 format

Eight ASCII bytes `ARHSCAN1` followed by independent frames. All scalar values are little-endian. Each header uses Python struct format `<IId4f16f` (96 bytes). Fields are depth width and height, monotonic timestamp in seconds, depth-scaled fx, fy, cx, cy and ARKit camera-to-world matrix in column-major order. Each frame has width × height unpadded pixels in row-major native sensor orientation. Each pixel is Float32 depth in meters, UInt8 confidence (0/1/2), then three UInt8 RGB values. An incomplete final frame is skipped with a warning. Camera coordinates are ((u−cx)d/fx, (cy−v)d/fy, −d). After pose transformation the export maps (x,y,z) to (x,−z,y), a right-handed Z-up frame.
