# LidarScan

An offline Flutter prototype for recording and viewing short LiDAR segments on iPhone and exporting colored, metric point clouds on iPhone and Windows. The Mac is needed for signing, compiling and testing the phone app.

## Continue development on a Mac

Start with the **[Mac development guide](MAC_DEVELOPMENT.md)** for setup, signing, daily development, the code map, troubleshooting and a real-device acceptance test. The compact recording update is local. For a fresh checkout, put the latest Git bundle in your working directory and run the following with Xcode and Flutter installed.

```bash
git clone ./arhscan.bundle arhscan
cd arhscan
bash prepare-mac.sh
```

For an existing clone, follow the bundle update steps in the Mac development guide. Install over the previous app with the same signing team and bundle identifier to keep local recordings. Xcode's shared Runner scheme uses Release for Run. A Debug installation requires Flutter or Xcode attached on a physical iPhone. Use `flutter run --release` to replace it for standalone use.

To publish the iPhone app, follow the **[App Store release guide](APP_STORE.md)**.

## On the iPhone

The centered home menu opens with the camera off. **New Scan** opens the camera and requests permission when needed. Choose a capture size and tap **Start scan** to record. The close button leaves preview without recording. **Finish** saves the recording, closes the camera and returns to the menu. Sending the app to the background ends the current segment.

**Saved Scans** lists recordings newest first. Tap a filename to open its 3D preview without starting the camera. Drag with one finger to orbit, pinch to zoom and slide two fingers to pan. **Fit** recenters the scan. Switch between **Top** and **Orbit**, or tap **Height** to toggle between height coloring and captured RGB. **Measure** shows the 3D distance between two tapped preview points. These measurements are approximate.

The phone reads the file locally, keeps medium and high confidence samples from 0.25–5 m and displays up to 80,000 points. Long scans use up to every fourth frame for the preview, while exports use all of them. Damaged or incomplete frames are skipped with a warning. Go back to stop loading or choose another recording. Tap the trash icon and confirm **Delete** to permanently remove that recording from the phone. Copies you already shared are unaffected.

Tap the **Export** icon beside the filename or in the 3D viewer. Choose **E57** or **LAS** for a colored, Z-up point cloud in meters. Both include all usable samples from complete frames, including repeat observations, with the original RGB colors. Choose **ARHSCAN** to keep the original recording for further processing. Use the iOS share sheet to save the file or send it to another app.

**Compress E57** is on by default. It rounds each coordinate to the nearest millimeter and packs the values into a standard `.e57` file. No unzipping is required. Turn the switch off before tapping **E57** to export floating-point coordinates instead. LAS always uses millimeter precision.

The app estimates the export size first and stops if storage is too low. The screen stays awake during the conversion. LAS can take several times the space of the recording. Files left behind by an interrupted export are removed the next time the app launches.

## Battery and recording time

The camera screen shows battery percentage, charging status and free space on the phone. A dash means the reading is unavailable. Low battery warnings start at 20% when unplugged. A storage warning appears below 500 MB.

After five seconds of recorded data, the estimate shows how much longer the current segment may last and which limit is closest. **File** means the 1 GB recording cap, **cells** means the 600,000 observed cell cap, and **storage** means free space on the phone. The estimate uses up to 30 seconds of recent growth. It can change quickly when moving from a familiar area into a new room.

**Battery** enters the estimate after at least two minutes of uninterrupted, unplugged recording and a drop of at least three percentage points. Pausing, losing tracking or connecting power resets the battery estimate. The remaining time is approximate. A warning appears in the final estimated minute.

**Warm** indicates elevated temperature. If a serious or critical heat warning appears, finish the scan and let the phone cool. These warnings leave the recording controls available. When the phone is hot, the camera view and overlay update less often. After about 20 seconds of critical heat, or with less than 100 MB free, the app stops recording and saves the scan. Recording needs at least 200 MB to start. The app does not stop recording based on an estimate.

## Scanning quality assistant

During recording, follow the prompt above **Pause** and **Finish**. Slow down if you move or turn too fast. If overlap drops, bring a previously scanned surface back into view. If tracking is limited, the recorder skips frames until it recovers. A long gap, sudden camera position jump or ARKit relocalization can trigger **Possible drift**. Revisit a known corner and check for doubled edges. The assistant does not measure or correct drift.

**Depth** is the share of the latest recorded frame with usable depth. **Overlap** is the share of those usable samples that fall in a 5 cm cell seen in an earlier recorded frame. Speed is the distance between camera positions divided by the time between frames. The first frame after starting or resuming has no speed or overlap estimate.

| Overlay | What it means | What to do |
| --- | --- | --- |
| Red stripes | Current depth is missing, outside 0.25–5 m or low confidence. | Change distance or angle. |
| Amber | First recorded view of a cell. | Keep that surface in view as you move. |
| Blue | Repeated view with insufficient separation or confidence for green. | Move sideways while aiming at the same detail. |
| Green | A later view differs from the first by at least 10 cm of camera movement and 6° of viewing angle, with high confidence in at least one of those views. | Continue to the next area. |

The percentage above the camera view counts green cells among all observed cells in this recording. It cannot tell how much of the room remains unseen. A clear area may have usable depth that has not yet been recorded. Pausing freezes the coverage history. These indicators guide capture and do not certify measurement accuracy.

## Stop at glass

Turn on **Stop at glass** before starting a Compact or Lossless scan. The default is off. During recording or pause, **Auto** shows the number of upright windows identified by [ARKit](https://developer.apple.com/documentation/arkit/arplaneanchor/classification-swift.enum). Look at the whole frame from several angles. Purple shows the area covered by a pane. A nearer object keeps its normal coverage color. Automatic detection can be late, change as you move or miss clear glass entirely. A detected window stays until ARKit identifies the same surface as something else, even if ARKit stops reporting it.

1. To add a window, mirror or glass partition, aim the crosshair at a **solid corner of the frame**. Check the displayed depth and tap **Mark glass**. If depth is unavailable, move closer or aim slightly farther onto the frame.
2. Aim at the diagonally opposite frame corner and tap **Set opposite**. The two points define an upright rectangle. Both width and height must be at least 10 cm. Check the purple overlay from another position.
3. Use **×** to cancel a first corner or **Undo** to remove the last manual pane. Tap **Auto** to ignore all automatic windows and use only your marks. Tap **Auto off** to restore automatic detection. Finish saves all completed manual panes and the currently enabled automatic panes, up to 128 total.

Each observation is tested from its own camera position. A point more than 3 cm behind a pane, measured straight out from the glass, is omitted only if the sight line crosses that rectangle. The distance is the same from every viewing angle. You can scan the other side directly. This does not create an artificial glass surface. Check the saved scan for leaks, particularly on frameless, sloping or reflective surfaces. Coverage counts and marker summaries reflect what was seen during capture.

The final boundaries apply to **all frames**, including earlier views, in the phone preview, Windows processing, alignment and point-cloud exports. **The original .arhscan still contains the saved depth and color samples behind glass.** Share a checked E57, LAS or PLY for the filtered cloud. Glass-enabled recordings require the updated readers. With the switch off, the recorder still writes v2.

## Live 3D minimap

The map appears after the first recorded frame. Tap it to switch between **3D** and **Top**. The white ring marks where recording started, the amber line traces your recorded path and the mint arrow shows the phone position and horizontal viewing direction. A dot replaces the arrow when you aim straight up or down. Blue points represent sampled surfaces, with lighter shades for higher points. The map fits the scan automatically and uses the local AR session axes.

During **Pause**, the position follows the phone while the path and scanned areas stay fixed. If tracking fails, **Last known** marks the most recent usable position in amber. The path restarts after a pause, lost tracking or a suspected jump. Empty patches can result from sampling. Use the camera overlay to check coverage before leaving a room.

## Live marker detection

Print the [ArUco sheets](markers.html) and fix two different IDs near a doorway, far enough apart to help alignment. Keep each sheet in one location. Start recording, face the full sheet from about 0.6–1 m away and hold still for two seconds. Detection runs locally on recording keyframes in both modes. Keep the white margin in view.

- **Yellow** marks the first saved observation with usable depth. **Mint** means at least two saved observations agree on the marker center within 5 cm.
- **Orange** means the current observation did not count. For **Check depth**, face the sheet squarely and move closer. For **Check position**, verify that the sheet stayed fixed. If more observations support the new position than the old one, the count switches to it. **Duplicate ID** means the same ID appears twice in view.
- The scrollable summary keeps the counts visible after a marker leaves view. **ID 7 · 2×** means two accepted frames. If the preceding scan had repeated IDs, the next scan shows **No shared ID yet** until it records one of those IDs twice. **Shared IDs** lists the matches. This comparison lasts only for consecutive scans in the current app session.

The phone checks the center of the sheet. Windows independently verifies the depth plane and corners before alignment. Always inspect the alignment report. Pausing freezes the counts, and ending a recording clears the live overlay.

## Capture size

- **Compact** is the default. It keeps two observations per 10 mm cell from different frames, the first upgrade to high confidence, and a sparse grid of valid pixels for color matching. Around detected ArUco sheets it keeps all samples, including the white margin, for desktop recognition. Elsewhere it discards redundant samples and readings outside the accepted confidence and 0.25–5 m range. Reduction happens on the phone before compression. Use this mode for routine room scans.
- **Lossless** compresses all depth, confidence and RGB samples in each stored keyframe. Choose it for maximum flexibility in reprocessing. Neither mode increases camera resolution.
- The file extension stays `.arhscan`. Size depends on overlap, motion and detail. The 10 mm capture grid is separate from the desktop output spacing and the 50 mm live coverage display. Always keep an original recording when converting an existing file.

## Try it on Windows

On the original PC, double-click **Start LidarScan.cmd** in the project folder. Keep the executable in its build folder so it can find the Python processor. The app builds a synthetic room at startup. The default 20 mm settings should show 24 frames, 107,970 points and bounds of about 4.00 × 3.70 × 2.90 m.

1. Drag to orbit, right-drag to pan and scroll to zoom. The toolbar also offers top view, height coloring and fit.
2. Select **Open scan** to load an iPhone `.arhscan` file. **Recent files** remembers the last ten successfully opened recordings, newest first. Paths are saved in `%LOCALAPPDATA%\Arhscan\recent-scans.json`. **Clear history** leaves the recordings intact. Changing voxel size, confidence or maximum depth reprocesses the original frames.
3. **Point color → Balanced** estimates exposure and tint offsets from overlapping surfaces and blends repeated observations in each voxel. The correction takes a second pass over the recording. **Original** keeps the RGB from the selected sample. Switch between them without losing your viewing angle. Both modes use the same positions and leave the recording unchanged.
4. Increase **Preview points** from **80k** to **250k**, **1M** or **All** to inspect more of the reconstructed cloud. The loaded count shows how many points are available for viewing and measuring. Changing this limit keeps the view and clipping planes, clears measurement picks when the sample changes, and leaves exports unchanged. Large previews use more memory and temporarily draw fewer points while you navigate.
5. To retain more points in the reconstruction and exports, reduce **Voxel spacing** from the default **20 mm** to **10 mm** or **5 mm**. The result depends on the captured depth samples. If the cloud exceeds six million voxels, increase the spacing or process shorter scans.
6. Use **Export E57** or **Export binary PLY**. Both formats export the full filtered cloud with the selected point colors by default. To export a section, use the [clipping planes](#clipping-planes-on-windows). Height coloring affects only the preview. Damaged or incomplete frames are skipped with a warning in the sidebar. If loading fails, the previous cloud stays selected. Check the displayed name before exporting.
7. Open the E57 in Archicad or CloudCompare. Check a known length, the vertical axis and the color orientation. Local origin is the AR session's initial camera position. Set project elevation and building orientation separately.

On a new Windows machine, install 64-bit Python 3.11 with the py launcher, Flutter (tested with 3.44.7), and Visual Studio C++ desktop build tools. Run **Setup Windows.cmd** once, then **Start LidarScan.cmd**. The setup downloads pinned Python wheels into .venv and builds the Windows release. During development use `flutter run -d windows`.

## Clipping planes on Windows

1. Open **Clipping planes** in the sidebar. Choose **Z** for a horizontal section, **Y** for a front section or **X** for a side section. Use **Top view**, **Front view** or **Side view** in the toolbar to look straight at the section.
2. Drag the two range handles or enter minimum and maximum scan coordinates in metres and press Enter. The mint outline marks the lower coordinate and amber the upper. Try **100 mm slice**, then drag **Move slice** to shift both planes together.
3. Adjust other axes to isolate a room. A dot marks each restricted axis. Collapse the panel to hide the outlines while retaining the cut. Only visible preview points can be picked for measurements. **Reset X**, **Reset Y** or **Reset Z** restores one axis. **Reset all** restores the whole cloud.
4. For a cropped E57 or PLY, select **Export clipped region only** above the export buttons. The processor tests every reconstructed point against the six inclusive bounds and keeps the original coordinates and colors. A narrow slice may contain full-resolution points even when the preview is empty. The source recording and cache remain unchanged.

The command line accepts the same bounds in X min, X max, Y min, Y max, Z min, Z max order. For example, append `--clip=-2,2,-2,2,0.95,1.05` to an export command.

## Align a building on Windows

Run **Setup Windows.cmd** once when upgrading an existing Windows checkout. It installs OpenCV and SciPy and rebuilds the viewer. The existing iPhone recorder works with this workflow.

1. Open [the 12 ArUco sheets](markers.html) in a browser and print selected pages on A4. Mount them flat with the white margins visible. Use each ID in just one place and leave it fixed. For neighboring rooms, place two different sheets as far apart as practical where both scans can see them. Include the same landing in the recordings of adjoining floors.
2. Record short **Lossless** segments. Face a sheet squarely from about 0.6–1 m and hold for two seconds. Include nearby corners and the floor. Return to the starting area, facing the same features. Compact recordings also open, but discarded RGB samples can prevent marker detection.
3. Choose **Align scans → Add recordings**. One file enables **Check loops**. For several, put the reference recording first with the up arrow. Use **Require shared markers between scans** when possible, then **Align building**. A middle room can link two rooms that do not see each other. Each shared ID needs consistent depth and two or more detections per scan.
4. For markerless ICP, add files in walking order. Begin each recording at the previous recording's end or start, with nearly the same position, height and view for the first five frames. Show several surfaces with different orientations. A blank wall alone gives insufficient constraints. The processor rejects disconnected sets. Similar rooms can still give a false match.
5. Review **Alignment report** for return offsets, room joins and scans with skipped frames. **Save report** writes JSON with settings, file names, marker IDs, transforms and corrected camera poses. Keep the originals. To reprocess, select the same files in the same order. **Open scan** opens a single uncorrected file again.
6. Use **Color by scan** to inspect seams. Each voxel shows the source of its retained point. **Measure distance** picks two nearby preview points in 3D. Zoom in and orbit to check depth. Hidden surfaces and preview sampling can affect the result. Compare independent distances before exporting the combined **E57** or **binary PLY**. Preview colors and measuring marks stay out of exports.

The [alignment notes and field test](ALIGNMENT.md) explain the acceptance checks, limits and command line.

## First field test

- Start with a matte, well-lit corner, two adjoining rooms and a tape or laser measurement. Place a distinct colored object on the left to check orientation. Leave at least 1 GB of available storage.
- Wait for tracking. Tap **Start scan**. Sweep slowly, approximately 1–3 m from the wall. Hold still briefly, then move sideways while keeping the corner in view. Check the [coverage colors and guidance](#scanning-quality-assistant).
- **Pause** stops writing while tracking continues. Stay in the same area and resume. Move through a doorway, include the adjoining wall and return to the start. Try 30–60 seconds for the first recording.
- Tap **Finish**, then **Saved Scans** and tap the filename to inspect the scan. Choose **Export → ARHSCAN** to transfer the recording. Alternatively use Files → On My iPhone → LidarScan. Copy the completed file to Windows using a shared folder or USB file sharing. The app never uploads a scan itself. **New Scan** keeps the previous file.
- Process at 20 mm and 4 m. Compare a known wall length and doorway width to external measurements. Check the return wall for doubling. Save the original recording for future corrections. Do not rely on unvalidated scans for construction dimensions.

## Scope and limits

- Each file has an independent ARKit origin. Windows alignment is experimental and preserves gravity and scale. Tracking loss can introduce jumps that remain after correction. No georeferencing, automatic floor detection or validated building accuracy.
- The capture view uses Core Image and a depth-aligned coverage overlay computed from the same frame. Target rates are up to 20 preview frames/s and about four stored frames/s. The writer stops at 1 GB or 600,000 coverage cells. The desktop has a six-million-voxel limit. Increase spacing for large files.
- This format stores RGB sampled at depth resolution. It does not record full-resolution façade photographs. The 5 m software cutoff is an upper bound. Glass, reflective areas, distant façades and roofs may have large gaps. Photogrammetry is future work.
- The Windows preview sorts points into depth bins and draws distant points first. Gaps may still reveal surfaces behind them. Where frames have little overlap, color correction is limited. Blending can soften edges within a voxel. Temporary point files live under the system temp folder during processing. A crash can leave these files behind.
- Windows release and synthetic E57 round trip tested. Swift syntax and reference bytes checked on Windows. Xcode compilation, physical LiDAR capture, accuracy, and Archicad interoperability still require testing.

## Development

- `ios/Runner/Scanner.swift` owns the camera, capture and file writer. `lib/capture.dart` provides Flutter controls.
- `lib/scan_preview.dart` decodes recordings for `lib/scan_viewer.dart` on iPhone. Both platforms use the interactive point renderer in `lib/cloud.dart`.
- `lib/studio.dart` and `windows/runner/dialogs.h` implement the desktop studio and file dialogs.
- `processor/scan.py` projects, filters and thins the data. A voxel retains the position of the earliest highest-confidence sample. The command line defaults to `--color balanced`. Use `--color original` to reproduce the original colors.

```powershell
flutter analyze
flutter test
.\.venv\Scripts\python.exe -m unittest discover -s processor -v
.\.venv\Scripts\python.exe processor\scan.py demo demo.arhscan
.\.venv\Scripts\python.exe processor\scan.py compress demo.arhscan --out compact.arhscan
.\.venv\Scripts\python.exe processor\scan.py compress demo.arhscan --out lossless.arhscan --lossless
.\.venv\Scripts\python.exe processor\scan.py process demo.arhscan --folder scratch --mm 20 --range 4 --confidence 1
.\.venv\Scripts\python.exe processor\scan.py export demo.e57 --folder scratch
```

GitHub Actions runs the Python and Flutter tests, a Windows build, an unsigned iOS build and the Swift tests on every push to `main` and every pull request. See `.github/workflows/ci.yml`. It has no LiDAR, so capture still needs a real iPhone.

### ARHSCAN3 format

Glass-enabled recordings begin with `ARHSCAN3`, followed by little-endian UInt32 Adler-32 and UInt32 pane count, then 128 slots of six Float32 values each. The checksum covers the count and all slots including zero padding. Each used slot stores the two horizontal endpoints (X₁, Z₁, X₂, Z₂) and minimum and maximum Y in ARKit world meters. The first v2-style frame starts at byte offset 3088. The recorder refreshes the boundaries every 20 keyframes and at finish. Readers reject damaged tables and apply the final boundaries in the original camera poses before alignment.

### ARHSCAN2 format

The eight-byte file signature is `ARHSCAN2`. Each frame uses the v1 calibration and pose header below, then two little-endian UInt32 fields for payload length and Adler-32 of the decoded pixel bytes. The payload is a self-contained raw DEFLATE stream (Apple Compression COMPRESSION_ZLIB or Python zlib with wbits −15). If compression saves no space, payload length equals 8 × width × height and the bytes are uncompressed. The decoder bounds the inflated length and verifies the checksum. An incomplete last frame can be skipped. Both readers skip a damaged complete block and warn. They stop at a header with invalid dimensions or length, since the next frame cannot be located. A recording with no readable frames is an error.

Recordings made before the pixel center correction have a principal point about half a depth pixel too high, which shifts points sideways by roughly 2–3 mm per meter of range. The file has no flag for this, so readers leave those recordings unchanged.

Compact capture sets discarded pixels to eight zero bytes before compression. Its 10 mm history resets every 48 frames or when the previous frame reached 500,000 cells. The color reference grid uses rows and columns divisible by four. Both capture modes have the same decoded layout. V2 stores no separate mode flag.

### ARHSCAN1 format

Eight ASCII bytes `ARHSCAN1` followed by independent frames. All scalar values are little-endian. Each header uses Python struct format `<IId4f16f` (96 bytes). Fields are depth width and height, monotonic timestamp in seconds, depth-scaled fx, fy, cx, cy and ARKit camera-to-world matrix in column-major order. Each frame has width × height unpadded pixels in row-major native sensor orientation. Each pixel is Float32 depth in meters, UInt8 confidence (0/1/2), then three UInt8 RGB values. An incomplete final frame is skipped with a warning. Camera coordinates are ((u−cx)d/fx, (cy−v)d/fy, −d). After pose transformation the export maps (x,y,z) to (x,−z,y), a right-handed Z-up frame.
