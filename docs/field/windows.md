# Process scans on Windows

The Windows app opens `.arhscan` recordings from your iPhone. Use it to control point density, cut sections, [join rooms](alignment.md) and export E57 or PLY files.

## Set up

There is no installer yet, so the app is built on your PC. You do this once.

1. Install these tools:
   - [Python 3.11](https://www.python.org/downloads/windows/), 64-bit, with the **py launcher**
   - [Flutter](https://docs.flutter.dev/get-started/install/windows/desktop) (tested with 3.44.7)
   - Visual Studio with the **Desktop development with C++** workload
2. Download or clone this repository.
3. Double-click **Setup Windows.cmd** and wait for `LidarScan is ready`.
4. Double-click **Start LidarScan.cmd**.

The app opens with a sample room. If you see it, everything works.

After downloading a newer version of the code, run **Setup Windows.cmd** again. Leave the built program in its folder, because it needs the files around it.

## Open a scan

1. On the iPhone, export the scan as **ARHSCAN** and copy it to your PC.
2. Click **Open scan** and select the file. **Recent files** lists the last ten.
3. Drag to rotate, right-drag to pan and scroll to zoom.

## Adjust the point cloud

Changing these settings never alters your recording.

| Setting | What it does |
| --- | --- |
| **Preview points** | How many points you see on screen. Does not affect exports. |
| **Point color** | **Balanced** evens out exposure between views. **Original** keeps the recorded colors. |
| **Voxel spacing** | Distance between points. Start with **20 mm**. Use **10 mm** or **5 mm** for more detail. |
| **Maximum depth** | Leaves out points recorded from farther away. Lower it to reduce noise. |
| **Depth confidence** | **High only** removes less certain points but may leave more gaps. |

A point cloud can hold up to six million points. If you reach the limit, increase the voxel spacing or use shorter scans.

## Cut a section

1. Open **Clipping planes** and choose a direction: **Z** for a floor plan, **Y** for a front section or **X** for a side section.
2. Click **100 mm slice**, then drag **Move slice** to position it. You can also drag the range handles or type exact values in meters.
3. Use **Top view**, **Front view** or **Side view** in the toolbar to look straight at the cut.

You can combine all three directions to isolate one room. **Reset all** brings back the whole cloud.

## Export

1. To export only the cut section, select **Export clipped region only**.
2. Click **Export E57** or **Export binary PLY**.
3. Open the file in your CAD or point cloud software. Check one known length and the vertical direction before you start drawing.

Coordinates are in meters with Z pointing up. The origin is where the iPhone started, so the floor usually has a negative height. Set the project elevation and orientation in your own software.

## If something goes wrong

| Problem | Try this |
| --- | --- |
| **Setup stopped** | Run `flutter doctor` and check that Python 3.11 is installed |
| The app asks you to run **Setup Windows.cmd** | Run it again and start the app with **Start LidarScan.cmd** |
| **Damaged or incomplete frames skipped** | Compare the file size with the original on the iPhone and copy it again if they differ |
| Navigation is slow | Lower **Preview points** |
| The preview is empty after a cut | Widen the slice or click **Reset all** |
