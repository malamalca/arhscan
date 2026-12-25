"""Arhscan v1. All lengths are metres unless the argument name specifies mm."""
import argparse
import json
import os
from pathlib import Path
import struct
import sys
import tempfile

import numpy as np

MAGIC = b"ARHSCAN1"
HEADER = struct.Struct("<IId4f16f")
PIXEL = np.dtype([("depth", "<f4"), ("confidence", "u1"), ("rgb", "3u1")])
POINT = np.dtype([("xyz", "<3f4"), ("rgb", "3u1"), ("quality", "u1")])
MAX_POINTS = 6_000_000


def frames(path):
    with open(path, "rb") as f:
        if f.read(8) != MAGIC:
            raise ValueError("Select an Arhscan v1 recording.")
        while header := f.read(HEADER.size):
            if len(header) != HEADER.size:
                yield None
                return
            w, h, stamp, fx, fy, cx, cy, *matrix = HEADER.unpack(header)
            pose = np.asarray(matrix, np.float32).reshape(4, 4).T
            if (not (0 < w <= 1024 and 0 < h <= 1024)
                    or not np.isfinite([stamp, fx, fy, cx, cy, *matrix]).all()
                    or min(fx, fy) <= 0 or max(fx, fy) > 10000
                    or abs(cx) > w or abs(cy) > h or np.abs(pose).max() > 2000
                    or not np.allclose(pose[3], [0, 0, 0, 1], atol=0.001)
                    or not np.allclose(pose[:3, :3].T @ pose[:3, :3],
                                       np.eye(3), atol=0.01)):
                raise ValueError("Invalid frame dimensions, calibration or pose.")
            pixels = np.fromfile(f, PIXEL, count=w*h)
            if len(pixels) < w*h:
                yield None
                return
            yield pixels.reshape(h, w), pose, (fx, fy, cx, cy)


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


def reduce_cloud(data, mm):
    # Signed cell coordinates in [-2^20, 2^20), packed into 63 bits.
    xyz = np.floor(data["xyz"] * (1000.0/mm)).astype(np.int64) + (1 << 20)
    if xyz.min() < 0 or xyz.max() >= (1 << 21):
        raise ValueError("Coordinates outside the project bounds.")
    ids = (xyz[:, 0] << 42) | (xyz[:, 1] << 21) | xyz[:, 2]
    # Stable sort puts the earliest high-confidence observation first.
    order = np.argsort((ids.view('u8') << 1) | (2-data['quality']), kind="stable")
    cells = ids[order]
    return data[order[np.r_[True, cells[1:] != cells[:-1]]]]


def process(src, folder, mm=20, minimum=1, limit=4.0):
    if not 5 <= mm <= 100 or not 0.25 < limit <= 5 or minimum not in (1, 2):
        raise ValueError("Invalid filter settings.")
    fused = np.empty(0, POINT)
    batches, count, pending, partial = [], 0, 0, False
    for frame in frames(src):
        if frame is None:
            partial = True
            break
        count += 1
        data = project(*frame, minimum, limit)
        if len(data):
            batches.append(data)
            pending += len(data)
        if pending >= 1_500_000:
            chunk = reduce_cloud(np.concatenate(batches), mm)
            fused = reduce_cloud(np.concatenate([fused, chunk]), mm)
            batches, pending = [], 0
            if len(fused) > MAX_POINTS:
                raise ValueError("Over 6 million voxels. Increase spacing or split the scan.")
    if pending:
        fused = reduce_cloud(np.concatenate([fused, *batches]), mm)
    if not len(fused):
        raise ValueError("No complete frames with usable depth. Check range and confidence.")
    if len(fused) > MAX_POINTS:
        raise ValueError("Over 6 million voxels. Increase spacing or split the scan.")
    fused.tofile(folder / "points.bin")
    preview = fused
    if len(fused) > 80000:
        preview = fused[np.random.default_rng(42).choice(len(fused), 80000, replace=False)]
    preview.tofile(folder / "preview.bin")
    return dict(frames=count, points=len(fused), partial=partial,
                low=fused["xyz"].min(axis=0).tolist(),
                high=fused["xyz"].max(axis=0).tolist())


def export(folder, destination):
    import pye57
    points = np.fromfile(folder / "points.bin", POINT)
    ext = destination.suffix.lower()
    if ext not in (".e57", ".ply") or not len(points):
        raise ValueError("Expected a .ply or .e57 destination and processed points.")
    with tempfile.NamedTemporaryFile(dir=destination.parent, suffix=ext, delete=False) as tmp:
        temp = Path(tmp.name)
    try:
        if ext == ".e57":
            fields = {"cartesian"+axis: points["xyz"][:, i].astype("f8")
                      for i, axis in enumerate("XYZ")}
            fields.update({"color"+color: points["rgb"][:, i].copy()
                           for i, color in enumerate(("Red", "Green", "Blue"))})
            with pye57.E57(str(temp), mode="w") as out:
                out.write_scan_raw(fields, name="Arhscan")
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
    parser.add_argument("command", choices=["demo", "process", "export"])
    parser.add_argument("file", type=Path)
    parser.add_argument("--folder", type=Path)
    parser.add_argument("--mm", type=int, default=20)
    parser.add_argument("--confidence", type=int, default=1)
    parser.add_argument("--range", type=float, default=4)
    args = parser.parse_args()
    if args.command == "demo":
        if args.file.exists():
            raise ValueError("Choose a new demo file.")
        demo(args.file)
    elif args.command == "process":
        args.folder.mkdir(exist_ok=True, parents=True)
        print(json.dumps(process(args.file, args.folder, args.mm, args.confidence, args.range)))
    else:
        print(json.dumps(export(args.folder, args.file)))


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
