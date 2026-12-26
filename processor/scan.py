"""LidarScan recordings (.arhscan v1–3). Lengths are metres unless marked mm."""
import argparse
import json
import os
from pathlib import Path
import struct
import sys
import tempfile
import zlib

import numpy as np

MAGIC = b"ARHSCAN1"
COMPRESSED = b"ARHSCAN2"
GLASS = b"ARHSCAN3"
BLOCK = struct.Struct("<II")
HEADER = struct.Struct("<IId4f16f")
PIXEL = np.dtype([("depth", "<f4"), ("confidence", "u1"), ("rgb", "3u1")])
POINT = np.dtype([("xyz", "<3f4"), ("rgb", "3u1"), ("quality", "u1")])
MAX_POINTS = 6_000_000


def read_glass(f):
    header = f.read(8 + 128*24)
    if len(header) != 8 + 128*24:
        raise ValueError("Incomplete glass boundaries.")
    checksum, count = BLOCK.unpack_from(header)
    if count > 128 or checksum != zlib.adler32(header[4:]):
        raise ValueError("Damaged glass boundaries. Recopy the scan.")
    panes = np.frombuffer(header, "<f4", count=count*6, offset=8).reshape(-1, 6).astype(float)
    if (not np.isfinite(panes).all() or (np.abs(panes) > 2000).any()
            or (panes[:, 4] >= panes[:, 5]).any()
            or (np.sum((panes[:, :2]-panes[:, 2:4])**2, axis=1) < .0001).any()):
        raise ValueError("Invalid glass boundaries.")
    return panes


def mask_glass(image, pose, intrinsics, panes):
    """Clip camera rays before marker detection, pose correction and reconstruction."""
    fx, fy, cx, cy = intrinsics
    depth = image["depth"]
    v, u = np.where(np.isfinite(depth) & (depth > 0))
    if not len(v):
        return image
    d = depth[v, u].astype(float)
    rays = np.stack(((u-cx)*d/fx, (cy-v)*d/fy, -d), axis=1) @ pose[:3, :3].T
    rx, ry, rz = rays.T
    x, y, z = pose[:3, 3]
    # Cull rectangles outside the bounding box of all camera-to-sample segments.
    low = np.minimum(rays.min(axis=0), 0) + pose[:3, 3]
    high = np.maximum(rays.max(axis=0), 0) + pose[:3, 3]
    blocked = np.zeros(len(d), bool)
    for ax, az, bx, bz, bottom, top in panes:
        if (min(ax, bx) > high[0] or max(ax, bx) < low[0] or top < low[1] or bottom > high[1]
                or min(az, bz) > high[2] or max(az, bz) < low[2]):
            continue
        dx, dz = bx-ax, bz-az
        ox, oz = ax-x, az-z
        det = rx*dz - rz*dx
        det[np.abs(det) <= 1e-7] = np.inf
        t = (ox*dz - oz*dx) / det
        s = (ox*rz - oz*rx) / det
        height = y + t*ry
        # Allow 3 cm beyond the plane, measured straight out from it.
        beyond = (1-t) * np.abs(det) / np.hypot(dx, dz)
        blocked |= ((t > 0) & (beyond > .03) & (s >= 0) & (s <= 1)
                    & (height >= bottom) & (height <= top))
    if blocked.any():
        image = image.copy()
        image[v[blocked], u[blocked]] = np.zeros((), PIXEL)
    return image


def unpack(payload, checksum, expected):
    """Decode one v2 or v3 pixel block without trusting its contents."""
    if len(payload) < expected:
        codec = zlib.decompressobj(wbits=-15)
        try:
            payload = codec.decompress(payload, expected+1)
        except zlib.error as exc:
            raise ValueError("Damaged .arhscan compressed frame.") from exc
        if len(payload) != expected or not codec.eof or codec.unused_data:
            raise ValueError("Invalid .arhscan compressed frame.")
    if zlib.adler32(payload) != checksum:
        raise ValueError(".arhscan frame checksum mismatch. Recopy the recording.")
    return payload


def frames(path):
    """Yield (image, pose, intrinsics), or None in place of an unusable frame.

    Skip a damaged frame if its declared length still leads to the next one. Stop
    at a damaged header or a truncated frame. Raise if damage leaves no frames.
    Every pass over a file skips the same frames, so callers can number the rest.
    """
    with open(path, "rb") as f:
        magic = f.read(8)
        if magic not in (MAGIC, COMPRESSED, GLASS):
            raise ValueError("Select an .arhscan v1, v2 or v3 recording.")
        panes = read_glass(f) if magic == GLASS else ()
        decoded, damage = 0, None
        while header := f.read(HEADER.size):
            if len(header) != HEADER.size:
                yield None
                break
            w, h, stamp, fx, fy, cx, cy, *matrix = HEADER.unpack(header)
            if not (0 < w <= 1024 and 0 < h <= 1024) or not np.isfinite(stamp):
                damage = ValueError("Invalid frame dimensions, calibration or pose.")
                yield None
                break
            size = expected = w*h*PIXEL.itemsize
            checksum = None
            if magic != MAGIC:
                marker = f.read(BLOCK.size)
                if len(marker) < BLOCK.size:
                    yield None
                    break
                size, checksum = BLOCK.unpack(marker)
                if not 0 < size <= expected:
                    damage = ValueError("Invalid .arhscan frame length.")
                    yield None
                    break
            payload = f.read(size)
            if len(payload) < size:
                yield None
                break
            pose = np.asarray(matrix, np.float32).reshape(4, 4).T
            try:
                if (not np.isfinite([fx, fy, cx, cy, *matrix]).all()
                        or min(fx, fy) <= 0 or max(fx, fy) > 10000
                        or abs(cx) > w or abs(cy) > h or np.abs(pose).max() > 2000
                        or not np.allclose(pose[3], [0, 0, 0, 1], atol=0.001)
                        or not np.allclose(pose[:3, :3].T @ pose[:3, :3],
                                           np.eye(3), atol=0.01)):
                    raise ValueError("Invalid frame dimensions, calibration or pose.")
                if checksum is not None:
                    payload = unpack(payload, checksum, expected)
            except ValueError as error:
                damage = error
                yield None
                continue
            image = np.frombuffer(payload, PIXEL).reshape(h, w)
            if len(panes):
                image = mask_glass(image, pose, (fx, fy, cx, cy), panes)
            decoded += 1
            yield image, pose, (fx, fy, cx, cy)
        if damage and not decoded:
            raise damage


def compact_pixels(image, pose, intrinsics, seen, token):
    """Reference implementation of the phone's 10 mm repeat filter."""
    d, q = image["depth"], image["confidence"]
    valid = (d >= .25) & (d <= 5) & (q >= 1) & (q <= 2)
    keep = np.zeros_like(valid)
    keep[::4, ::4] = valid[::4, ::4]  # Keep color calibration samples.
    if valid.any():
        points = project(image, pose, intrinsics, 1, 5)
        ids = cell_ids(points, 10)
        sorted_ids = np.argsort(ids, kind="stable")
        # Keep the first sample, a second observation in a different frame,
        # and a confidence upgrade even if the cell already has both.
        first = sorted_ids[np.r_[True, np.diff(ids[sorted_ids]) != 0]]
        high = sorted_ids[points["quality"][sorted_ids] == 2]
        if len(high):
            high = high[np.r_[True, np.diff(ids[high]) != 0]]
        pixel_index = np.flatnonzero(valid)
        for i in np.union1d(first, high):
            key = int(ids[i])
            old = seen.get(key, 0)
            # Low two bits count observations, bit 2 records high confidence,
            # remaining bits hold a local per-frame token.
            previous = old & 3
            upgrade = not (old & 4) and points["quality"][i] == 2
            if (previous < 2 and old >> 3 != token) or upgrade:
                keep.flat[pixel_index[i]] = True
                seen[key] = (token << 3) | (old & 4) | (4 if upgrade else 0) | min(
                    2, previous + int(old >> 3 != token))
    result = np.zeros_like(image)
    result[keep] = image[keep]
    return result


def compress(src, destination, compact=True):
    """Convert a finished v1 recording, never overwriting an existing file."""
    seen = {}
    with Path(src).open("rb") as headers:
        if headers.read(8) != MAGIC:
            raise ValueError("Compression expects an original v1 recording.")
        with Path(destination).open("xb") as out:
            try:
                out.write(COMPRESSED)
                count = kept = 0
                for frame in frames(src):
                    if frame is None:
                        raise ValueError("The original has a damaged or incomplete frame.")
                    image, pose, intrinsics = frame
                    header = headers.read(HEADER.size)
                    headers.seek(image.nbytes, 1)
                    if compact:
                        if count % 48 == 0 or len(seen) >= 500_000:
                            seen.clear()
                        image = compact_pixels(image, pose, intrinsics, seen, count+1)
                    count += 1
                    kept += int(np.count_nonzero(image["confidence"]))
                    payload = image.tobytes()
                    codec = zlib.compressobj(5, zlib.DEFLATED, -15)
                    body = codec.compress(payload)+codec.flush()
                    if len(body) >= len(payload):
                        body = payload
                    out.write(header)
                    out.write(BLOCK.pack(len(body), zlib.adler32(payload)))
                    out.write(body)
                if not count:
                    raise ValueError("No complete frames to compress.")
            except BaseException:
                out.close()
                Path(destination).unlink(missing_ok=True)
                raise
    return dict(frames=count, retained=kept, bytes=Path(destination).stat().st_size)


def project(image, pose, intrinsics, minimum, limit):
    fx, fy, cx, cy = intrinsics
    d, q = image["depth"], image["confidence"]
    v, u = np.where((d >= 0.25) & (d <= limit) & (q >= minimum) & (q <= 2))
    z = d[v, u]
    # ARKit optical axis is -Z. Image v increases down. Then rotate Y-up to Z-up.
    camera = np.stack(((u-cx)*z/fx, (cy-v)*z/fy, -z), axis=1).astype("f4")
    world = camera @ pose[:3, :3].T + pose[:3, 3]
    points = np.empty(len(z), POINT)
    points["xyz"] = world[:, [0, 2, 1]] * [1, -1, 1]
    points["rgb"] = image["rgb"][v, u]
    points["quality"] = q[v, u]
    return points


def cell_ids(data, mm):
    # Signed cell coordinates in [-2^20, 2^20), packed into 63 bits.
    xyz = np.floor(data["xyz"] * (1000.0/mm)).astype(np.int64) + (1 << 20)
    if xyz.min() < 0 or xyz.max() >= (1 << 21):
        raise ValueError("Coordinates outside the project bounds.")
    return (xyz[:, 0] << 42) | (xyz[:, 1] << 21) | xyz[:, 2]


def exposure_gains(src, minimum, limit, poses=None):
    """Estimate RGB gains from matching world cells. Ignore dark and clipped pixels.

    Only small, subsampled views are kept. Links spanning up to 48 keyframes
    reconnect return passes without comparing every frame with every other.
    """
    history, edges = {}, []
    count = 0
    for frame in frames(src):
        if frame is None:
            continue
        image, pose, intrinsics = frame
        i = count
        if poses is not None:
            pose = poses[i]
        count += 1
        stride = max(4, int(np.sqrt(image.size / 3200)))
        points = project(image[::stride, ::stride], pose,
                         np.asarray(intrinsics)/stride, minimum, limit)
        rgb = points["rgb"]
        useful = (rgb.min(axis=1) > 24) & (rgb.max(axis=1) < 245)
        if useful.sum() >= 64:
            keys, ix = np.unique(cell_ids(points[useful], 50), return_index=True)
            colors = np.log(rgb[useful][ix].astype("f4"))
            for gap in (1, 3, 7, 12, 20, 32, 40, 48):
                j = i-gap
                if j not in history:
                    continue
                prior, ref = history[j]
                _, a, b = np.intersect1d(keys, prior, assume_unique=True, return_indices=True)
                if len(a) < 64:
                    continue
                delta = ref[b] - colors[a]
                offset = np.median(delta, axis=0)
                inlier = np.max(np.abs(delta-offset), axis=1) < 0.10
                if inlier.sum() < max(45, 0.5*len(a)):
                    continue
                weight = min(1.0, inlier.sum()/400)
                edges.append((i, j, weight, *np.median(delta[inlier], axis=0)))
            history[i] = keys, colors
        history.pop(i-48, None)

    gains = np.zeros((count, 3))
    if edges:
        # Relax the weighted equations gain[i]-gain[j] = log(RGB[j]/RGB[i]).
        # The weak identity prior anchors disconnected sequences independently.
        links = np.asarray(edges)
        left, right = links[:, :2].astype(int).T
        u, v = np.r_[left, right], np.r_[right, left]
        weight = np.tile(links[:, 2], 2)
        delta = np.vstack([links[:, 3:], -links[:, 3:]])
        degree = np.bincount(u, weights=weight, minlength=count)
        for ch in range(3):
            x = gains[:, ch]
            rhs = np.bincount(u, weights=weight*delta[:, ch], minlength=count)
            for _ in range(64):
                neighbours = np.bincount(u, weights=weight*x[v], minlength=count)
                x[:] = 0.25*x + 0.75*(rhs + neighbours)/(degree + 0.025)
    return np.exp(np.clip(gains, -0.30, 0.30)).astype("f4")


def reduce_cloud(data, mm, weights=None):
    ids = cell_ids(data, mm)
    # Stable sort puts the earliest high-confidence observation first.
    order = np.argsort((ids.view('u8') << 1) | (2-data['quality']), kind="stable")
    cells = ids[order]
    starts = np.flatnonzero(np.r_[True, cells[1:] != cells[:-1]])
    result = data[order[starts]]
    if weights is None:
        return result
    # Keep exactly the same geometry. Combine colors only within each voxel,
    # carrying the weight through chunk merges so a lone late frame cannot dominate.
    w = weights[order]
    total = np.add.reduceat(w, starts)
    for ch in range(3):
        summed = np.add.reduceat(data["rgb"][:, ch][order] * w, starts)
        result["rgb"][:, ch] = np.rint(summed / total).clip(0, 255)
    return result, total


def process(src, folder, mm=20, minimum=1, limit=4.0, color="balanced"):
    return reconstruct([(src, None)], folder, mm, minimum, limit, color)


def reconstruct(sources, folder, mm, minimum, limit, color):
    """Fuse in one grid after registration. Keep the winning scan ID for inspection."""
    if not 5 <= mm <= 100 or not 0.25 < limit <= 5 or minimum not in (1, 2):
        raise ValueError("Invalid filter settings.")
    if color not in ("balanced", "original"):
        raise ValueError("Unknown color mode.")
    tagged = len(sources) > 1
    dtype = np.dtype(POINT.descr + [("source", "<u2")]) if tagged else POINT
    fused = np.empty(0, dtype)
    weights = np.empty(0, "f4")

    def merge(batches, fused, weights):
        data = np.concatenate(batches)
        if color == "original":
            return reduce_cloud(np.concatenate([fused, data]), mm), weights
        chunk, w = reduce_cloud(data, mm, data["quality"].astype("f4"))
        if not len(fused):
            return chunk, w
        return reduce_cloud(np.concatenate([fused, chunk]), mm,
                            np.concatenate([weights, w]))
    batches, count, pending, partial = [], 0, 0, False
    for index, (src, poses) in enumerate(sources):
        gains = exposure_gains(src, minimum, limit, poses) if color == "balanced" else None
        loaded = 0
        for frame in frames(src):
            if frame is None:
                partial = True
                continue
            image, pose, intrinsics = frame
            if ((poses is not None and loaded >= len(poses)) or
                    (gains is not None and loaded >= len(gains))):
                raise ValueError("Recording changed while loading. Open a finished scan.")
            if poses is not None:
                pose = poses[loaded]
            data = project(image, pose, intrinsics, minimum, limit)
            loaded += 1
            if not len(data):
                continue
            if gains is not None:
                data["rgb"] = np.rint(data["rgb"] * gains[loaded-1]).clip(0, 255)
            if tagged:
                labeled = np.empty(len(data), dtype)
                for field in POINT.names:
                    labeled[field] = data[field]
                labeled["source"] = index
                data = labeled
            batches.append(data)
            pending += len(data)
            if pending >= 1_500_000:
                fused, weights = merge(batches, fused, weights)
                batches, pending = [], 0
                if len(fused) > MAX_POINTS:
                    raise ValueError("Over 6 million voxels. Increase spacing or split the scan.")
        if poses is not None and loaded != len(poses):
            raise ValueError("Recording changed while loading. Open a finished scan.")
        count += loaded
    if pending:
        fused, weights = merge(batches, fused, weights)
    if not len(fused):
        raise ValueError("No complete frames with usable depth. Check range and confidence.")
    if len(fused) > MAX_POINTS:
        raise ValueError("Over 6 million voxels. Increase spacing or split the scan.")
    if tagged:
        # Preserve the 16-byte export layout without allocating another full cloud.
        fused["source"].tofile(folder / "point-sources.bin")
        with (folder / "points.bin").open("wb") as stream:
            for start in range(0, len(fused), 100_000):
                block = fused[start:start+100_000]
                block.view("u1").reshape(-1, dtype.itemsize)[:, :16].tofile(stream)
    else:
        fused.tofile(folder / "points.bin")
    preview = fused
    if len(fused) > 80000:
        preview = fused[np.random.default_rng(42).choice(len(fused), 80000, replace=False)]
    if tagged:
        preview["source"].tofile(folder / "sources.bin")
        preview.view("u1").reshape(-1, dtype.itemsize)[:, :16].tofile(folder / "preview.bin")
    else:
        preview.tofile(folder / "preview.bin")
    return dict(frames=count, points=len(fused), partial=partial,
                low=fused["xyz"].min(axis=0).tolist(),
                high=fused["xyz"].max(axis=0).tolist())


def export(folder, destination, clip=None):
    import pye57
    points = np.fromfile(folder / "points.bin", POINT)
    ext = destination.suffix.lower()
    if ext not in (".e57", ".ply") or not len(points):
        raise ValueError("Expected a .ply or .e57 destination and processed points.")
    if clip is not None:
        limits = np.asarray(clip, dtype=np.float64)
        if (limits.shape != (6,) or not np.isfinite(limits).all()
                or np.any(limits[::2] > limits[1::2])
                or np.any(np.abs(limits) > np.finfo(np.float32).max)):
            raise ValueError("Expected finite, ordered X, Y and Z clipping bounds.")
        # Match the inclusive planes and coordinate precision of the preview.
        keep = np.ones(len(points), dtype=bool)
        for axis, (low, high) in enumerate(limits.astype('f4').reshape(3, 2)):
            xyz = points["xyz"][:, axis]
            keep &= (xyz >= low) & (xyz <= high)
        if not keep.any():
            raise ValueError("No points inside the clipping planes. Widen the region or reset clipping.")
        points = points[keep]
    with tempfile.NamedTemporaryFile(dir=destination.parent, suffix=ext, delete=False) as tmp:
        temp = Path(tmp.name)
    try:
        if ext == ".e57":
            fields = {"cartesian"+axis: points["xyz"][:, i].astype("f8")
                      for i, axis in enumerate("XYZ")}
            fields.update({"color"+color: points["rgb"][:, i].copy()
                           for i, color in enumerate(("Red", "Green", "Blue"))})
            with pye57.E57(str(temp), mode="w") as out:
                out.write_scan_raw(fields, name="LidarScan")
        else:
            header = ("ply\nformat binary_little_endian 1.0\n"
                      f"element vertex {len(points)}\n"
                      "property float x\nproperty float y\nproperty float z\n"
                      "property uchar red\nproperty uchar green\nproperty uchar blue\nend_header\n")
            with temp.open("wb") as out:
                out.write(header.encode("ascii"))
                points.view("u1").reshape(-1, 16)[:, :15].tofile(out)
        os.replace(temp, destination)
    finally:
        temp.unlink(missing_ok=True)
    return dict(points=len(points))


def demo(path):
    """Ray-cast an open room with a recessed window pattern and a workbench."""
    w, h, f = 208, 156, 154.
    v, u = np.indices((h, w))
    rays = np.stack(((u-w/2)/f, (h/2-v)/f, -np.ones_like(v)), axis=-1)
    with path.open("wb") as stream:
        stream.write(MAGIC)
        for i in range(24):
            yaw = np.deg2rad(22 - (i % 8)*15)
            pitch = np.deg2rad([14, -20, -52][i//8])
            c, s, a, b = np.cos(yaw), np.sin(yaw), np.cos(pitch), np.sin(pitch)
            pose = np.eye(4)
            pose[:3, :3] = np.array([[c,0,s],[0,1,0],[-s,0,c]]) @ [[1,0,0],[0,a,-b],[0,b,a]]
            pose[:3, 3] = [-.9 + (i % 8)*.16, 0, .8]
            ox, oy, oz = pose[:3, 3]
            dx, dy, dz = (rays @ pose[:3,:3].T).transpose(2,0,1)
            img = np.zeros((h, w), PIXEL)
            depth = img["depth"]
            depth[:] = 99
            with np.errstate(divide="ignore", invalid="ignore"):
                for axis, pos in [(2,-2.), (0,2.), (1,-1.45)]:
                    t = (pos - (ox,oy,oz)[axis])/(dx,dy,dz)[axis]
                    x, y, z = ox+t*dx, oy+t*dy, oz+t*dz
                    hit = ((t > 0) & (t < depth) & (x >= -2) & (x <= 2.001)
                           & (y >= -1.451) & (y < 1.45) & (z >= -2.001) & (z < 1.7))
                    depth[hit] = t[hit]
                    rgb = img["rgb"]
                    if axis == 1:
                        rgb[hit] = [168,133,98]
                        rgb[hit & ((x % .28 < .012) | (z % 1.25 < .012))] = [96,78,67]
                    elif axis == 0:
                        rgb[hit] = [178,177,154]
                        rgb[hit & (abs(z) < .57) & (abs(y-.24) < .46)] = [201,99,53]
                    else:
                        rgb[hit] = [220,218,196]
                        window = hit & (abs(x+.36)<1.02) & (abs(y-.26)<.79)
                        rgb[window] = [49,73,82]
                        rgb[window & (abs(x+.36)<.96) & (abs(y-.26)<.73)
                            & (abs(x+.36)>.025) & (abs(y-.26)>.025)] = [133,196,211]
                    if axis != 1:
                        rgb[hit & (y < -1.32)] = [78,84,76]
                for axis, pos in [(2,-1.27), (1,-.60), (0,-1.45), (0,.8)]:
                    t = (pos - (ox,oy,oz)[axis])/(dx,dy,dz)[axis]
                    x, y, z = ox+t*dx, oy+t*dy, oz+t*dz
                    hit = ((t>0)&(t<depth)&(x>=-1.451)&(x<=.801)&(y>=-1.45)
                           &(y<=-.599)&(z>=-1.99)&(z<=-1.269))
                    depth[hit] = t[hit]
                    rgb[hit] = [221,166,101] if axis == 1 else [59,117,112]
                    rgb[hit & (axis==2) & ((x+.1)%.75<.018)] = [32,61,65]
            img["confidence"] = np.where(depth < 6, np.where(u%9,2,1), 0)
            stream.write(HEADER.pack(w,h,i*.25,f,f,w/2,h/2,*pose.T.flat))
            img.tofile(stream)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["demo", "process", "export", "compress"])
    parser.add_argument("file", type=Path)
    parser.add_argument("--folder", type=Path)
    parser.add_argument("--mm", type=int, default=20)
    parser.add_argument("--confidence", type=int, default=1)
    parser.add_argument("--range", type=float, default=4)
    parser.add_argument("--color", choices=("balanced", "original"), default="balanced")
    parser.add_argument("--out", type=Path)
    parser.add_argument("--lossless", action="store_true")
    parser.add_argument("--clip", help="Export bounds in metres: xmin,xmax,ymin,ymax,zmin,zmax")
    args = parser.parse_args()
    if args.command == "demo":
        if args.file.exists():
            raise ValueError("Choose a new demo file.")
        demo(args.file)
    elif args.command == "compress":
        if not args.out or args.out.suffix.lower() != ".arhscan":
            raise ValueError("Specify --out with a new .arhscan filename.")
        print(json.dumps(compress(args.file, args.out, not args.lossless)))
    elif args.command == "process":
        args.folder.mkdir(exist_ok=True, parents=True)
        print(json.dumps(process(args.file, args.folder, args.mm, args.confidence, args.range, args.color)))
    else:
        clip = None if args.clip is None else [float(v) for v in args.clip.split(",")]
        print(json.dumps(export(args.folder, args.file, clip)))


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
