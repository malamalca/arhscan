# LidarScan development roadmap

The first goal is to help an architect leave a site with enough usable data to draw a floor plan. Start by showing where a scan needs another pass. Then make it easy to reopen the building on Windows, check dimensions and send reviewed linework to Archicad.

## Five priorities for the next releases

| Priority | What the architect can do |
| --- | --- |
| 1   Project management | Name rooms and storeys, reopen aligned scans and add a return visit without losing earlier work. |
| 2   Live marker checks | Confirm that both sides of a doorway share usable ArUco targets before moving to the next room. |
| 3   Plans and sections | Isolate a storey or room and inspect a thin horizontal or vertical slice of the point cloud. |
| 4   Measurements | Snap to corners and planes, save dimensions and compare them with independent site measurements. |
| 5   DXF export | Open reviewed wall outlines in Archicad at the chosen scale, orientation and elevation. |

## Proposed release sequence

| Version | Focus | Proposed scope |
| --- | --- | --- |
| 0.2 | Field capture | Finish the iPhone viewer, add scan guidance, name projects and check shared markers. |
| 0.3 | Measurements | Add snapping, annotations, horizontal and vertical dimensions and reference checks. |
| 0.4 | Plans and sections | Add slicing, clipping, project coordinates and DXF export. |
| 0.5 | Alignment review | Support manual alignment, inspect joins and compare surface deviations. |
| 0.6 | Larger buildings | Stream large clouds, manage storeys and transfer files over a local network. |
| 0.7 | Archicad | Review proposed walls, slabs and openings before creating model elements. |
| 1.0 | Release validation | Test real buildings, document accuracy limits and verify recovery after interruptions. |

## Field capture and project management

LidarScan records short LiDAR segments offline on an iPhone. The main field risk is discovering a missing wall or a weak connection between rooms only after returning to the office.

### Guidance during a scan

Show one action at a time beside the camera view. Give tracking interruptions priority and keep recording controls available. Treat motion, overlap and drift warnings as prompts to check the scene.

| Condition | Suggested response |
| --- | --- |
| Fast motion | Slow down or turn more gently so successive views share more detail. |
| Limited tracking | Hold still, then return to a recognisable corner. Resume only when tracking recovers. |
| Weak depth | Move closer to a matte surface and change the angle to reduce gaps. |
| Low overlap | Bring part of the previous wall or doorway back into view before moving on. |
| Possible drift | After a tracking gap or sudden pose change, revisit a known area and inspect it for doubled edges. |

### Coverage and navigation

The [scanning quality assistant](README.md#scanning-quality-assistant) and [live minimap](README.md#live-3d-minimap) are implemented. The overlay distinguishes depth gaps, first observations, repeats and multiple angles. The map shows scanned surfaces, phone position and the walking path in 3D or top view. Field validation on a LiDAR iPhone is still pending.

[Live marker detection](README.md#live-marker-detection) now shows IDs and repeated observations while recording and compares shared targets with the preceding scan in the current session. Verify recognition on printed sheets and compare accepted IDs with the Windows alignment report.

[Battery and storage monitoring](README.md#battery-and-recording-time) now includes thermal warnings and an estimate of remaining recording time. Validate estimates on an iPhone in both recording modes. Next, offer linked segments before a recording reaches its limit.

### A project that follows the building

Group recordings by project, storey and room. Include the client, address, survey date, thumbnails, notes and high resolution photographs linked to camera positions. Allow batch sharing and local Wi-Fi transfer to Windows.

Save the scan order, alignment settings, transforms, reference measurements and exports in a portable .arhproject file. Let users reconnect missing originals and add a later visit through shared markers.

## Measurements and drawing production

A useful first drawing is a floor plan that the architect can check against the original points. Keep the source recordings intact and make every crop, exclusion and alignment change reversible.

### Measurements that can be checked

The current viewer measures between sampled preview points. On Windows, refine selections against the full point cloud. Show the selected surface and let the user adjust a snapped corner before saving a dimension.

| Tool | Example use |
| --- | --- |
| Horizontal and vertical distance | Measure wall length despite uneven endpoint heights, or check a sill, parapet or ceiling height. |
| Plane and corner snapping | Measure perpendicular room width between wall planes and inspect corners that differ from 90 degrees. |
| Area and volume | Trace a closed room outline, confirm the height and save the assumptions behind the volume. |
| Saved dimensions | Attach labels and notes. Record a laser measurement and show the signed difference in millimetres. |

### From a scan to a floor plan

The [Windows clipping planes](README.md#clipping-planes-on-windows) isolate a room or a thin section along X, Y or Z. View the result from the top, front or side and optionally export the clipped region as E57 or PLY. For a plan, start with a horizontal cut 1.2 m above the floor and adjust its thickness until the walls and openings are legible.

Next, let the user set the ground floor elevation and align a reference wall with a project axis.

Fit lines to wall surfaces and flag possible doors and windows for review. Draw a section line to inspect changes in height. Suggest storey elevations from floors and ceilings, with manual correction where levels differ.

Export approved linework as DXF, a scaled orthographic image for tracing, a CSV measurement schedule or an E57 cloud per storey. Check a known span and the vertical axis after import into Archicad.

### Review before exporting

Show how scans connect, highlight weak joins and allow manual alignment using three corresponding points. Compare the original and corrected results side by side. Add confidence colours, noise filtering and reversible selection tools to exclude furniture or stray points.

## Validation and future capabilities

Use a two room survey to check the full workflow before extending it to a building. The current alignment tools are experimental. A good fit between scans alone cannot establish dimensional accuracy.

### Field acceptance checks

| Check | Evidence to record |
| --- | --- |
| Capture guidance | Hold the phone still, then move sideways. Check that the coverage changes only with a different viewing angle and sufficient confidence. Test pause and resume. |
| Repeatability | Scan the same route three times. Compare a doorway and a longer span with independent tape or laser measurements before and after alignment. |
| Room alignment | Use two fixed targets at a doorway. Inspect a thin wall slice for doubling and record the separation across passes. |
| Drawing exchange | Reopen the project, export a storey and check origin, orientation, elevation and known lengths in Archicad. |
| Device performance | Compare Compact and Lossless on the same route. Log file growth, dropped frames, memory and thermal warnings. |

### Building analysis and Archicad

Stream portions of large point clouds to work beyond the current six million voxel limit. Add wall deviation and floor flatness maps relative to a chosen plane. Support surveyed control points for georeferencing.

Use reviewed planes to suggest wall thicknesses, slabs, openings and storey assignments. Preview each proposed Archicad element and let the architect approve or edit it before creation.

### Further development options

Compare surveys from different dates to document construction progress or renovation changes. Compare a scan with an existing building model and prepare a PDF survey report with plans, photographs, dimensions and accuracy checks.

Explore photogrammetry for façades, textured GLB or OBJ meshes and 360 degree walkthroughs linked to photographic viewpoints.
