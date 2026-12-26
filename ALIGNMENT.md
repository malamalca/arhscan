# Building alignment and repeatability

[Capture and viewer steps](README.md#align-a-building-on-windows) · [Print ArUco sheets](markers.html)

## First field check

Measure a doorway and a longer span independently with a tape or laser. Mark the endpoints so they can be located again. Keep these checks separate from the markers used for registration. Start with two rooms, a distinctive corner and two fixed targets at the transition.

1. Record the same short route three separate times. Walk at least 1.5 m from the start before returning. Hold the original view for a few seconds. Keep the phone's capture mode, filter settings and route consistent. Check for tracking interruptions and time the route separately.
2. On Windows, open each recording individually. Use **Measure distance** to click corresponding points. Orbit to check that both endpoints sit on the expected surfaces. Then choose **Align scans → Check loops**, save the report, and repeat the measurements. If no return was verified, record the result as unavailable. A missing result says nothing about drift.
3. Check the starting wall in a top view or a thin cross section in an independent viewer. Compare separation of the two passes before and after correction. Use the same portion of the wall each time. The report's camera offset is a different measurement.
4. Record the rooms separately. Include the same fixed sheets from both rooms. In **Align scans**, add both files, require shared markers, and align the building. Look for doubled walls, shifted floors and reversed rooms with **Color by scan**. Check the longer span across the join in the combined E57. Keep each scan and its report.
5. For each dimension compute signed error as scan minus reference in millimeters. Compare the largest absolute error and the spread across runs (largest minus smallest). Do this before and after correction. A smaller fit residual alone cannot demonstrate improved accuracy.

| Run | Frames / MB | Return offset (mm) | Wall separation before / after (mm) | Door error before / after (mm) | Span error before / after (mm) |
| --- | --- | --- | --- | --- | --- |
| 1 | | | | | |
| 2 | | | | | |
| 3 | | | | | |

For phone performance, record duration, file growth, missed frames, peak memory and thermal warnings with the same route and Instruments on the Mac. Windows processing times and memory describe only desktop reconstruction. Repeat after changing capture mode.

## What the processor checks

- The first scan defines the origin. Transforms use translation in meters and yaw around Z. Gravity, metric scale and source recordings stay fixed. A failed connection stops the merge. The previous viewer cloud remains available.
- Damaged or incomplete frames are left out and the rest of the scan is aligned. The report marks that scan. If the file was copied, compare its size with the original first, because a shortened copy can be missing whole rooms.
- OpenCV detects DICT_4X4_50 markers in depth-resolution RGB. A local inverse-depth plane gives the 3D corner positions. Keep the whole white margin in view. A single ID can provide a transform, but small angular errors grow with distance. Prefer multiple widely separated IDs. Duplicate or moved sheets can create false joins.
- Each scan is grouped into five-frame windows. A return candidate needs a gap of at least three windows and an intervening excursion beyond 1.25 m. Geometry-only matching also requires similar view directions and camera positions within 1.1 m. The processor tests up to three candidates. Local corrections over 0.5 m or about 10° are skipped. The solver distributes accepted corrections along the track.
- Point-to-plane ICP uses a 40 mm sample grid. For markerless room joins it checks the first window against the previous scan's last and first windows. At least 60% of sampled moving points must have a neighbor within 85 mm and the plane RMS must be at most 20 mm. Flat or poorly constrained fits are rejected. These thresholds guide matching and do not guarantee survey precision.
- Shared targets connect scans in any order. When targets are optional, consecutive endpoint matches can bridge disconnected groups. Redundant links are jointly fitted with the first scan fixed. The processor checks consistency before reconstructing all frames on one voxel grid. The existing six-million-voxel limit applies to the whole result. Increase spacing for larger sites.
- The report lists one-based frame and scan numbers. RMS is the root mean square point-to-plane residual for ICP or corner distance for marker-only joins. Overlap is directional. Return offset estimates the camera displacement at the revisited window. The report includes all corrected camera-to-world poses in ARKit axes as row arrays and each scan's rigid building transform in Z-up axes. It contains filenames and trajectories. Treat it as project data.

## Command line

From the repository root in PowerShell, use a separate output folder per job. Remove the second filename to check one recording. Omit the marker requirement to allow ICP-only joins.

```powershell
.\.venv\Scripts\python.exe processor\align.py roomA.arhscan roomB.arhscan --folder scratch\building --require-markers --mm 20 --range 4 --confidence 1
.\.venv\Scripts\python.exe processor\scan.py export scratch\building.e57 --folder scratch\building
.\.venv\Scripts\python.exe -m unittest discover -s processor -v
```

The folder contains the full point cache, preview, scan IDs for multi-scan previews and an alignment.json report. Check that the alignment command succeeded before exporting. A failed job can leave an earlier result in an existing folder.
