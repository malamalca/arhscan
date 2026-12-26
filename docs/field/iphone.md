# Scan on iPhone

You need an iPhone Pro or Pro Max with a rear LiDAR scanner (iPhone 12 Pro or later) and iOS 15 or later.

- [Record your first scan](#record-your-first-scan)
- [Read the coverage colors](#read-the-coverage-colors)
- [Scan rooms with glass](#scan-rooms-with-glass)
- [Use markers to join rooms](#use-markers-to-join-rooms)
- [View and measure](#view-and-measure)
- [Export and share](#export-and-share)
- [Limits](#limits)
- [If something goes wrong](#if-something-goes-wrong)

## Record your first scan

Pick a well-lit room with matte surfaces and plan for 30–60 seconds.

1. Tap **New Scan** and allow camera access.
2. Leave **Compact** selected.
3. Point at a wall or corner 1–3 m away until **Start scan** becomes available, then tap it.
4. Move slowly. Step sideways as you go, and keep part of the previous view in frame.
5. Return to where you started and look at the same corner again.
6. Tap **Finish**. The scan is saved to **Saved Scans**.

**Pause** stops recording while the camera keeps tracking. Stay in the same area until you resume. If you switch to another app, the current scan ends and is saved.

### Compact or Lossless?

| Mode | Choose it for |
| --- | --- |
| **Compact** (default) | Everyday room scans. Removes repeated points to keep files small. |
| **Lossless** | Scans you want to [join on Windows](alignment.md) or reprocess later. Keeps every depth and color sample, so files are larger. |

## Read the coverage colors

Colors on the camera view show what has been recorded.

| Color | Meaning | What to do |
| --- | --- | --- |
| Red stripes | No usable depth | Change your distance or angle |
| Amber | Seen once | Keep it in view as you move |
| Blue | Seen again from a similar angle | Step sideways and aim at the same spot |
| Green | Seen from clearly different angles | Move on |

Aim for mostly green. The percentage on screen counts only surfaces you have already recorded, so it cannot tell you about parts of the room you missed.

Follow the prompt above the buttons if you move too fast or lose overlap. If you see **Possible drift**, return to a corner you already scanned and later check it for doubled edges.

The small **map** shows your path (amber line), your position and direction (mint arrow) and the scanned surfaces. Tap it to switch between **3D** and **Top**.

## Scan rooms with glass

LiDAR can see through windows and record what is outside. Turn on **Stop at glass** before you start to leave those points out. Covered glass appears purple.

**Automatic:** The app looks for windows by itself. Show it the whole frame from several angles. It can miss some glass, especially frameless or very clear panes.

**Manual:** While recording, mark any window, mirror or glass wall yourself.

1. Aim the crosshair at a solid corner of the frame and tap **Mark glass**.
2. Aim at the diagonally opposite corner and tap **Set opposite**.
3. Check the purple area from another position. Tap the undo arrow to remove the last pane.

If automatic detection marks the wrong surface, tap **Auto** to turn it off and use only your own marks. **Manual only** means this iPhone does not support automatic detection.

The filter applies to the whole scan, including parts recorded before you marked the glass. It affects the preview and the E57, LAS and PLY exports. **The original `.arhscan` file still contains the points behind the glass**, so share an E57 or LAS file if that matters.

## Use markers to join rooms

Printed markers help the Windows app join separate scans. Skip this section if you scan one room at a time.

1. Print the [marker sheets](markers.html) on A4 and keep the white margins.
2. Fix two sheets with different numbers near the doorway, well apart, where both scans can see them. Do not move them between scans.
3. While recording, face each sheet from 0.6–1 m and hold still for two seconds.
4. Wait until its outline turns **mint**. **Yellow** means it needs one more look.
5. Do the same with the same sheets when you scan the next room. **Shared IDs** lists the markers found in both scans. It compares with the previous scan only, and only until you close the app.

If the outline is **orange**, follow the message:

| Message | What to do |
| --- | --- |
| **Check depth** | Face the sheet squarely and move closer |
| **Check position** | Make sure the sheet has not moved |
| **Duplicate ID** | Remove the second sheet with the same number |

Next step: [join the scans on Windows](alignment.md).

## View and measure

Open **Saved Scans** and tap a file.

| Action | How |
| --- | --- |
| Rotate | Drag with one finger |
| Zoom | Pinch |
| Pan | Slide two fingers |
| Recenter | Tap **Fit** |
| View from above | Tap **Top** |
| Color by height | Tap **Height** |
| Measure | Tap **Measure**, then two points |

The viewer shows a sample of up to 80,000 points. Exports contain all usable points.

Measurements are approximate. Check important dimensions with a tape or laser measure.

To delete a scan, tap the trash icon and confirm. This cannot be undone. Copies you have shared are not affected.

## Export and share

Tap the export icon beside a scan or in the 3D viewer, then choose a format.

| Format | Use it for |
| --- | --- |
| **E57** | CAD, BIM and point cloud software |
| **LAS** | Software that does not read E57. Files are often much larger. |
| **ARHSCAN** | The original recording, for the Windows app or as a backup |

E57 and LAS files contain colored points in meters with Z pointing up. Leave **Compress E57** on for smaller files with coordinates rounded to 1 mm.

You can also find the original recordings in **Files → On My iPhone → LidarScan**. Deleting the app deletes them, so export anything you want to keep.

## Limits

- **Range:** 0.25–5 m. Tall façades and roofs are usually out of reach.
- **Difficult surfaces:** glass, mirrors and shiny or very dark materials can leave gaps.
- **Scan length:** a scan stops at 1 GB or when it has covered a very large area. The time shown while recording is an estimate and names the limit you will reach first.
- **Storage:** starting a scan needs at least 200 MB of free space. Recording stops and saves below 100 MB.
- **Heat:** finish soon if the app shows a heat warning. Recording stops and saves after about 20 seconds of critical heat.
- **Position:** each scan has its own origin and is not georeferenced.

## If something goes wrong

| Problem | Try this |
| --- | --- |
| The camera does not open | Tap **Open Settings** and allow camera access |
| **Start scan** stays disabled | Move slowly and point at a textured, well-lit surface 1–3 m away |
| Walls appear doubled | Scan again more slowly with more overlap, or use [Check loops](alignment.md#check-a-single-scan) on Windows |
| Holes in the scan | Record the area again from another angle |
| A warning about damaged or incomplete frames | The rest of the scan is still usable. If the file was copied, compare its size with the original. |

Still stuck? Email [lidarscan@arhim.si](mailto:lidarscan@arhim.si) with your iPhone model, iOS version and what you were doing.
