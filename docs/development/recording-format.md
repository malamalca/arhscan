# ARHSCAN recording format

An `.arhscan` file is a short file header followed by independent frames. Each frame stores a camera position and one depth image with color. All numbers are little-endian.

| Signature (first 8 bytes) | Written when | Adds |
| --- | --- | --- |
| `ARHSCAN1` | Early app versions and the `demo` command | Uncompressed frames |
| `ARHSCAN2` | **Stop at glass** is off | Compression and checksums |
| `ARHSCAN3` | **Stop at glass** is on | A table of glass panes before the frames |

Compact and Lossless recordings use the same layout. Compact sets removed pixels to eight zero bytes.

## Frame header

All versions start each frame with these 96 bytes (Python struct `<IId4f16f`).

| Field | Type |
| --- | --- |
| Depth width and height | 2 × UInt32 |
| Timestamp in seconds, monotonic | Float64 |
| fx, fy, cx, cy, scaled to the depth image | 4 × Float32 |
| ARKit camera-to-world matrix, column-major | 16 × Float32 |

## Pixels

Each frame has width × height pixels, row by row, in sensor orientation and without padding. One pixel takes eight bytes.

| Field | Type |
| --- | --- |
| Depth in meters | Float32 |
| Confidence (0 low, 1 medium, 2 high) | UInt8 |
| Red, green, blue | 3 × UInt8 |

**Version 1** stores the pixels directly after the header.

**Versions 2 and 3** put two UInt32 fields between the header and the pixels: the payload length and the Adler-32 checksum of the decoded pixels. The payload is a raw DEFLATE stream (Python `zlib` with `wbits=-15`). If its length equals 8 × width × height, it is not compressed.

## Glass table (version 3)

The table follows the signature. The first frame starts at byte 3088.

| Field | Type |
| --- | --- |
| Adler-32 of the pane count and all slots | UInt32 |
| Pane count | UInt32 |
| 128 slots: X₁, Z₁, X₂, Z₂, minimum Y, maximum Y | 6 × Float32 each |

Coordinates are in ARKit world meters. Unused slots are zero. Readers apply the panes to every frame and reject a damaged table. They drop a point if the line from the camera to it crosses a pane and the point lies more than 3 cm behind the glass.

## From pixels to points

For pixel column `u`, row `v` and depth `d`:

```text
camera = ((u − cx) · d / fx,  (cy − v) · d / fy,  −d)
world  = camera-to-world matrix × camera
export = (world.x, −world.z, world.y)
```

Exported coordinates are right-handed, in meters, with Z pointing up.

## Damaged files

- An incomplete last frame is skipped with a warning.
- A damaged frame is skipped if its header is valid.
- Reading stops at a header with invalid dimensions or length, since the next frame cannot be found.
- A file with no readable frames is an error.

Some early recordings have a small calibration offset that shifts points sideways by about 2–3 mm per meter of range. The file does not record this, so readers cannot correct it.
