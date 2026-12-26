# Join several scans

Every scan has its own starting point. The Windows app can move separate scans into one shared position, or correct drift inside a single scan.

> [!NOTE]
> Alignment is experimental. Always compare the result with dimensions you measured yourself.

## Before you scan

For the most reliable result, use printed markers.

1. Print the [marker sheets](markers.html) on A4 and keep the white margins.
2. Mount two sheets with different numbers near each doorway. Place them flat, well apart and visible from both rooms.
3. Use each number in one place only, and leave the sheets there until every room is scanned.
4. Measure a doorway and one long distance with a tape or laser. You will need them to check the result.

## Record the rooms

- Choose **Lossless**. Compact also works, but markers are harder to detect.
- Record one short scan per room.
- Face each marker from 0.6–1 m and hold still for two seconds. See [marker colors](iphone.md#use-markers-to-join-rooms).
- Include corners and some floor, and finish where you started.
- For several floors, include the same landing in both scans.

**Without markers:** start each scan where the previous one ended, holding the phone in nearly the same position and direction. Show several surfaces, since a blank wall is not enough. Similar rooms can be matched incorrectly.

## Join the rooms on Windows

[Set up the Windows app](windows.md#set-up) first.

1. Click **Align scans**, then **Add recordings**.
2. Use the up arrow to put the main room first. It sets the origin for the building. Without markers, list the scans in walking order.
3. If you used markers, select **Require shared markers between scans**.
4. Click **Align building**.
5. Check the result as described below, then export it as [E57 or PLY](windows.md#export).

Two rooms do not have to see each other if a third room connects them.

## Check a single scan

If you returned to your starting point during a scan, the app can use that to reduce drift.

1. Click **Align scans** and add one recording.
2. Click **Check loops**.
3. Read the report. **No verified return pass** means nothing was corrected. It does not mean the scan is free of drift.

## Check the result

1. Turn on **Color by scan** and look at the joins. Watch for doubled walls, uneven floors or rooms facing the wrong way.
2. Use **Measure distance** to compare the doorway and the long distance with your own measurements.
3. Open **Alignment report** to see how the scans were connected.

| In the report | Meaning |
| --- | --- |
| **RMS** | How closely the matched surfaces or markers fit. Lower is better, but a good fit can still be in the wrong place. |
| **Overlap** | How much of the compared area matched |
| **Offset** | How far the camera position had drifted on returning |

**Save report** stores the details as a JSON file. It contains file names and your walking path, so treat it as project data.

## If something goes wrong

| Problem | Try this |
| --- | --- |
| The scans cannot be connected | Record the doorway again with two shared markers, each held in view for two seconds |
| Markers are not found | Use **Lossless**, move closer and keep the white margin in view |
| Walls are doubled at a join | Check that no marker was moved or used twice |
| Too many points | Increase **Voxel spacing** or join fewer rooms |

A failed alignment leaves the previous point cloud open and never changes your recordings. To run alignment from a script, see the [processor commands](../development/testing.md#processor-commands).
