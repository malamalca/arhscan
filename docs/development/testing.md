# Development and testing

LidarScan has three parts:

- **iPhone app:** Flutter screens with native Swift code for ARKit capture
- **Windows app:** Flutter screens that call the Python processor
- **Processor:** Python scripts that turn recordings into point clouds

## Run the tests

From the repository root in PowerShell:

```powershell
flutter analyze
```

```powershell
flutter test
```

```powershell
.\.venv\Scripts\python.exe -m unittest discover -s processor -v
```

**Setup Windows.cmd** creates the `.venv` folder. Start the desktop app during development with `flutter run -d windows`.

[GitHub Actions](../../.github/workflows/ci.yml) runs these tests, the Swift tests and both builds for every pull request and every push to `main`. It cannot test LiDAR capture, so use the [iPhone checklist](#iphone-checklist) for that.

## Where to find things

| Area | Files |
| --- | --- |
| Camera, tracking and recording | `ios/Runner/Scanner.swift` |
| Glass detection | `ios/Runner/Glass.swift` |
| Marker detection | `ios/Runner/MarkerDetector.c`, `LiveMarkers.swift` |
| Capture screen | `lib/capture.dart`, `capture_resources.dart`, `scan_minimap.dart` |
| Home and saved scans | `lib/scan_home.dart`, `saved_scans.dart` |
| iPhone viewer | `lib/scan_viewer.dart`, `scan_preview.dart` |
| iPhone export | `lib/export_screen.dart`, `scan_export.dart` |
| Reading recordings in Dart | `lib/scan_reader.dart` |
| 3D point renderer (both platforms) | `lib/cloud.dart` |
| Windows app | `lib/studio.dart`, `alignment.dart`, `clip_panel.dart` |
| Processing and export on Windows | `processor/scan.py` |
| Joining scans on Windows | `processor/align.py` |

## Rules to keep when changing the code

- **Old recordings must still open.** Keep the readers for all three [format versions](recording-format.md) in both Dart and Python.
- **Draw the camera image and its overlay from the same frame.** Otherwise the overlay lags and jumps.
- **Keep camera frames in Swift.** Flutter only polls the status.
- **Do not rotate stored depth or color.** Only the preview is rotated to portrait.
- **Keep the privacy texts in step.** `lib/about.dart` and `docs/privacy.html` must match, and a test checks this.
- **Marker detection exists twice.** After changing it, compare both versions with `tool/check_markers.py`.

## Processor commands

Create a sample room, process it and export it:

```powershell
.\.venv\Scripts\python.exe processor\scan.py demo demo.arhscan
```

```powershell
.\.venv\Scripts\python.exe processor\scan.py process demo.arhscan --folder scratch\demo --mm 20 --range 4 --confidence 1
```

```powershell
.\.venv\Scripts\python.exe processor\scan.py export scratch\demo.e57 --folder scratch\demo
```

Join two recordings, then export the folder in the same way:

```powershell
.\.venv\Scripts\python.exe processor\align.py roomA.arhscan roomB.arhscan --folder scratch\building --require-markers
```

| Option | Meaning |
| --- | --- |
| `--folder` | Working folder. Use a new one for each job. |
| `--mm` | Voxel spacing in millimeters (default 20) |
| `--range` | Maximum depth in meters (default 4) |
| `--confidence` | `1` for medium and high, `2` for high only |
| `--color` | `balanced` (default) or `original` |
| `--clip=xmin,xmax,ymin,ymax,zmin,zmax` | Export only this box, in meters |
| `--require-markers` | Join scans only through shared markers |

Use a `.ply` filename to export PLY. Check that each command succeeded before running the next, because a failed job can leave older results in the folder.

## iPhone checklist

Run this on a real LiDAR iPhone with a **release** build before publishing a version. Use a room with a door, a window and a distance you have measured.

**Capture**

- [ ] The camera starts only after tapping **New Scan**.
- [ ] With camera access denied, **Open Settings** opens the right page.
- [ ] The image is upright, and the overlay stays on surfaces while you move.
- [ ] Holding still turns amber areas blue. Stepping sideways turns them green.
- [ ] Moving too fast shows a warning, and it clears when you slow down.
- [ ] After **Pause** and **Resume**, the scan continues without a drift warning.
- [ ] The map arrow follows your turns.
- [ ] The screen stays awake while scanning.

**Glass and markers**

- [ ] With **Stop at glass** on, points behind a marked window are missing from the preview, the exports and Windows.
- [ ] Objects in front of the glass and points beside it remain.
- [ ] Two markers turn mint, and a second scan lists both under **Shared IDs**.
- [ ] Showing two copies of one marker gives a **Duplicate ID** warning.

**View and export**

- [ ] Compact and Lossless scans both open with correct colors and orientation.
- [ ] The measured distance is close to your own measurement. Note the difference.
- [ ] E57 and LAS open in other software with the right scale, colors and vertical axis.
- [ ] The ARHSCAN export opens on Windows without a damaged frame warning.
- [ ] Deleting one scan removes only that scan.

**Long scans**

- [ ] Record for five minutes. Check heat, file size and that the scan saves.
- [ ] Simulate critical heat in Xcode. Recording stops and saves after about 20 seconds.
