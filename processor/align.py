"""Gravity-aligned registration of ARKit trajectories, in metres and Z-up."""
import argparse
from dataclasses import dataclass
import json
from pathlib import Path
import sys
import time

import cv2
import numpy as np
from scipy.optimize import least_squares
from scipy.spatial import cKDTree

if __name__ == "__main__":
    # The desktop launcher runs Python in isolated mode.
    sys.path.insert(0, str(Path(__file__).resolve().parent))
import scan

Z_UP = np.array([[1, 0, 0, 0], [0, 0, -1, 0], [0, 1, 0, 0], [0, 0, 0, 1]])
DICTIONARY = cv2.aruco.getPredefinedDictionary(cv2.aruco.DICT_4X4_50)
DETECTOR = cv2.aruco.ArucoDetector(DICTIONARY)
WINDOW = 5


def rigid(angle=0., shift=(0., 0., 0.)):
    c, s = np.cos(angle), np.sin(angle)
    mat = np.eye(4)
    mat[:2, :2] = [[c, -s], [s, c]]
    mat[:3, 3] = shift
    return mat


def yaw(mat):
    return np.arctan2(mat[1, 0], mat[0, 0])


def apply(mat, xyz):
    return xyz @ mat[:3, :3].T + mat[:3, 3]


def fit(source, target):
    """Least squares yaw + translation, preserving gravity and scale."""
    a, b = source.mean(0), target.mean(0)
    cross = (source-a).T @ (target-b)
    angle = np.arctan2(cross[0, 1]-cross[1, 0], cross[0, 0]+cross[1, 1])
    return rigid(angle, b-apply(rigid(angle), a))


def detect(image, pose, intrinsics, minimum, limit):
    """Intersect corner rays with the local LiDAR plane, independent of print size."""
    rgb = np.ascontiguousarray(image["rgb"])
    gray = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY)
    corners, ids, _ = DETECTOR.detectMarkers(cv2.resize(gray, None, fx=3, fy=3,
                                                        interpolation=cv2.INTER_LINEAR))
    tags = {}
    if ids is None:
        return tags
    fx, fy, cx, cy = intrinsics
    for marker, raw in zip(ids.ravel().tolist(), corners):
        quad = (raw[0]+.5)/3-.5
        if np.count_nonzero(ids == marker) != 1 or cv2.contourArea(quad) < 18**2:
            continue
        mask = np.zeros(gray.shape, "u1")
        inner = quad*.82 + quad.mean(0)*.18
        cv2.fillConvexPoly(mask, np.rint(inner).astype("i4"), 1)
        d, q = image["depth"], image["confidence"]
        v, u = np.where((mask == 1) & (q >= minimum) & (q <= 2) & (d >= .25) & (d <= limit))
        if len(u) < 40:
            continue
        # Inverse depth is affine on a plane under perspective projection.
        design = np.column_stack((u, v, np.ones(len(u))))
        z = d[v, u]
        ok = np.ones(len(z), bool)
        for _ in range(3):
            coeff = np.linalg.lstsq(design[ok], 1/z[ok], rcond=None)[0]
            ok = np.abs(design @ coeff * z - 1) * z < .025
            if ok.mean() < .75:
                break
        if ok.mean() < .75:
            continue
        inv = quad @ coeff[:2]+coeff[2]
        if np.any(inv <= 0):
            continue
        x, y = quad.T
        rays = np.column_stack(((x-cx)/fx, (cy-y)/fy, -np.ones(4)))
        world = apply(Z_UP @ pose, rays/inv[:, None])
        sides = np.linalg.norm(world-np.roll(world, 1, axis=0), axis=1)
        if .07 < sides.min() and sides.max() < min(1., 1.3*sides.min()):
            tags[marker] = world
    return tags


def sample(xyz, maximum=6000):
    if not len(xyz):
        return xyz
    cells = np.floor(xyz/.04).astype("i4")
    indices = np.unique(cells, axis=0, return_index=True)[1]
    if len(indices) > maximum:
        indices = indices[np.linspace(0, len(indices)-1, maximum, dtype=int)]
    return xyz[indices]


@dataclass
class Match:
    matrix: np.ndarray  # maps the second scan into the first
    method: str
    rms: float
    overlap: float | None = None


def icp(target, source, seed):
    """Trimmed point-to-plane ICP. Reject unobservable directions and poor fits."""
    if min(len(target), len(source)) < 150:
        return None
    tree = cKDTree(target)
    dist, idx = tree.query(target, k=12)
    patches = target[idx]
    patches -= patches.mean(axis=1, keepdims=True)
    values, vectors = np.linalg.eigh(patches.transpose(0, 2, 1) @ patches)
    normals = vectors[:, :, 0]
    planar = ((dist[:, -1] < .24) & (values[:, 1] > .0005)
              & (values[:, 0] < .16*values[:, 1]))
    current = seed.copy()
    for iteration in range(26):
        xyz = apply(current, source)
        distances, indices = tree.query(xyz)
        valid = planar[indices] & (distances < (.28 if iteration < 8 else .14))
        if valid.sum() < max(100, .25*len(xyz)):
            return None
        a, b = xyz[valid], target[indices[valid]]
        n = normals[indices[valid]]
        error = np.sum((b-a)*n, axis=1)
        center = a.mean(0)
        rot = (a[:, 0]-center[0])*n[:, 1] - (a[:, 1]-center[1])*n[:, 0]
        jac = np.column_stack((n, rot))
        weights = np.minimum(1, .025/np.maximum(np.abs(error), 1.e-8))
        delta, _, _, singular = np.linalg.lstsq(jac*weights[:, None], error*weights, rcond=None)
        if singular[-1] < .065*singular[0] or abs(delta[3]) > .25:
            return None
        step = rigid(delta[3], center+delta[:3]-apply(rigid(delta[3]), center))
        current = step @ current
        if iteration >= 8 and np.linalg.norm(delta) < .00015:
            break
    xyz = apply(current, source)
    distances, indices = tree.query(xyz)
    near = distances < .085
    inliers = near & planar[indices]
    if near.mean() < .45 or inliers.sum() < max(100, .25*len(xyz)):
        return None
    errors = np.sum((xyz-target[indices])*normals[indices], axis=1)[inliers]
    rms = np.sqrt(np.mean(errors**2))
    if (rms > .027 or abs(yaw(current @ np.linalg.inv(seed))) > .32
            or np.linalg.norm(xyz.mean(0)-apply(seed, source.mean(0))) > .45):
        return None
    return Match(current, "ICP", float(rms), float(near.mean()))


def marker_match(first, second, target, source):
    shared = sorted(first.keys() & second.keys())
    if not shared:
        return None
    a = np.vstack([first[k] for k in shared])
    b = np.vstack([second[k] for k in shared])
    start = fit(b, a)
    def residual(mat):
        return np.linalg.norm(apply(mat, b)-a, axis=1)
    if residual(start).max() > .055:
        raise ValueError(f"Inconsistent ArUco IDs {shared}. Check for moved or duplicate sheets.")
    refined = icp(target, source, start)
    label = "ArUco " + ", ".join(map(str, shared))
    if refined and residual(refined.matrix).max() <= .055:
        refined.method = label + " + ICP"
        return refined
    return Match(start, label, float(np.sqrt(np.mean(residual(start)**2))))


def stable_tags(observations):
    result = {}
    for key, group in observations.items():
        if len(group) < 2:
            continue
        median = np.median(group, axis=0)
        consistent = np.linalg.norm(group-median, axis=2).max(1) < .05
        if consistent.sum() >= 2 and consistent.mean() > .5:
            result[key] = np.mean(np.asarray(group)[consistent], axis=0)
    return result



@dataclass
class Window:
    frame: int
    camera: np.ndarray
    xyz: np.ndarray
    tags: dict


def inspect(path, minimum, limit):
    poses, windows, points, tags = [], [], [], {}
    observations = []
    partial = False
    def finish():
        middle = len(poses)-1-(len(points)-1)//2
        windows.append(Window(middle, Z_UP @ poses[middle], sample(np.vstack(points)),
                              stable_tags(tags)))
        points.clear()
        tags.clear()
    for frame in scan.frames(path):
        if frame is None:
            partial = True
            continue
        image, pose, intrinsics = frame
        poses.append(pose)
        found = detect(image, pose, intrinsics, minimum, limit)
        observations.append(found)
        for tag, corners in found.items():
            tags.setdefault(tag, []).append(corners)
        # Bound each frame's contribution before retaining a window.
        xyz = scan.project(*frame, minimum, limit)["xyz"]
        points.append(xyz[::max(1, len(xyz)//4500)].copy())
        if len(points) == WINDOW:
            finish()
    if points:
        finish()
    if not any(len(w.xyz) for w in windows):
        raise ValueError(f"No usable points in {path.name}. Check range and confidence.")
    return poses, windows, observations, partial


def loops(windows):
    """Only revisit a different part of the track after leaving the area."""
    links = []
    centers = np.array([window.camera[:3, 3] for window in windows])
    departed = np.zeros(len(windows), dtype=bool)
    for j, current in enumerate(windows):
        if j:
            departed[:j] |= np.linalg.norm(centers[:j]-centers[j-1], axis=1) > 1.25
        if j < 3 or (links and j-links[-1][1] < 2):
            continue
        candidates = []
        for i in np.flatnonzero(departed[:j-2]).tolist():
            prior = windows[i]
            common = prior.tags.keys() & current.tags.keys()
            distance = np.linalg.norm(prior.camera[:3, 3]-current.camera[:3, 3])
            facing = prior.camera[:3, 2] @ current.camera[:3, 2]
            if not common and (distance > 1.1 or facing < .72):
                continue
            candidates.append((not common, distance + 1-facing, i))
        for _, _, i in sorted(candidates)[:3]:
            prior = windows[i]
            match = marker_match(prior.tags, current.tags, prior.xyz, current.xyz)
            if match is None:
                match = icp(prior.xyz, current.xyz, np.eye(4))
                if match is None or match.overlap < .60 or match.rms > .020:
                    continue
            camera = current.camera[:3, 3]
            change = np.linalg.norm(apply(match.matrix, camera)-camera)
            if change <= .5 and abs(yaw(match.matrix)) <= .18:
                links.append((i, j, match))
                break
    return links


def parameters(mat):
    return [*mat[:3, 3], yaw(mat)]


def transform(params):
    return rigid(params[3], params[:3])


def solve(initial, links, centers, knots=None):
    """Anchor node zero. Evaluate translation error near each observed overlap."""
    def unpack(x):
        return [np.eye(4)] + [transform(p) for p in x.reshape(-1, 4)]
    def residual(x):
        poses = unpack(x)
        errors = []
        for i, j, match in links:
            expected = poses[i] @ match.matrix
            errors.extend(apply(poses[j], centers[j])-apply(expected, centers[j]))
            errors.append(2*yaw(poses[j][:3, :3] @ expected[:3, :3].T))
        if knots is not None:
            # Penalize frame-to-frame changes in the correction, not the motion.
            changes = np.diff(np.vstack([np.zeros(4), x.reshape(-1, 4)]), axis=0)
            errors.extend((.12*changes/np.sqrt(np.diff(knots)[:, None])).ravel())
        return errors
    x = np.array([parameters(t) for t in initial[1:]]).ravel()
    if knots is not None or len(initial) > 10:
        from scipy.sparse import lil_matrix
        pairs = [(i, j) for i, j, _ in links]
        if knots is not None:
            pairs += [(i, i+1) for i in range(len(initial)-1)]
        pattern = lil_matrix((4*len(pairs), len(x)), dtype=int)
        for row, pair in enumerate(pairs):
            for k in pair:
                if k:
                    pattern[4*row:4*row+4, 4*k-4:4*k] = 1
        sparsity = pattern.tocsr()
    else:
        sparsity = None
    fit_result = least_squares(residual, x, jac_sparsity=sparsity, max_nfev=60)
    if not fit_result.success or np.max(np.abs(fit_result.fun[:4*len(links)])) > .06:
        raise ValueError("Conflicting alignments. Check marker IDs and overlap between rooms.")
    return unpack(fit_result.x)


def describe(i, j, match):
    return dict(first=i+1, second=j+1, method=match.method,
                rmsMm=round(1000*match.rms, 1),
                overlap=None if match.overlap is None else round(match.overlap*100))


@dataclass
class Segment:
    path: Path
    poses: list
    windows: list
    tags: dict
    xyz: np.ndarray
    report: dict


def segment(path, minimum, limit):
    start = time.perf_counter()
    poses, windows, observations, partial = inspect(path, minimum, limit)
    links = loops(windows)
    corrections = [np.eye(4)] * len(poses)
    if links:
        # Only optimize constrained windows. Between them the minimum energy
        # solution for the smoothness term is linear in frame index.
        nodes = sorted({0} | {k for i, j, _ in links for k in (i, j)})
        indices = {k: i for i, k in enumerate(nodes)}
        edges = [(indices[i], indices[j], m) for i, j, m in links]
        centers = [windows[k].camera[:3, 3] for k in nodes]
        knots = [windows[k].frame for k in nodes]
        solved = solve([np.eye(4)]*len(nodes), edges, centers, knots)
        coords = np.array([parameters(m) for m in solved])
        values = np.column_stack([np.interp(np.arange(len(poses)), knots, col) for col in coords.T])
        corrections = [transform(p) for p in values]
    tags = {}
    for i, found in enumerate(observations):
        for tag, corners in found.items():
            tags.setdefault(tag, []).append(apply(corrections[i], corners))
    tags = stable_tags(tags)
    for w in windows:
        w.xyz = apply(corrections[w.frame], w.xyz)
        w.camera = corrections[w.frame] @ w.camera
    corrected = [Z_UP.T @ mat @ Z_UP @ pose for mat, pose in zip(corrections, poses)]
    summary = []
    for i, j, link in links:
        info = describe(windows[i].frame, windows[j].frame, link)
        camera = (Z_UP @ poses[windows[j].frame])[:3, 3]
        info["offsetMm"] = round(1000*np.linalg.norm(apply(link.matrix, camera)-camera), 1)
        summary.append(info)
    report = dict(file=path.name, frames=len(poses), partial=partial,
                  markers=sorted(tags), loops=summary,
                  bytes=path.stat().st_size, analysisSeconds=round(time.perf_counter()-start, 3))
    # Retain only a small model and the endpoints for building registration.
    stride = max(1, sum(len(w.xyz) for w in windows)//150000)
    xyz = sample(np.vstack([w.xyz[::stride] for w in windows]), 16000)
    ends = [windows[0], windows[-1]] if len(windows) > 1 else windows
    return Segment(path, corrected, ends, tags, xyz, report)


def endpoint_match(first, second):
    # For unmarked rooms, initialize ICP from corresponding camera viewpoints.
    # Require the shared viewpoint at the start of the added scan.
    moving = second.windows[0]
    best = None
    for fixed in reversed(first.windows):
        a, b = fixed.camera, moving.camera
        if min(np.linalg.norm(a[:2, 2]), np.linalg.norm(b[:2, 2])) < .4:
            continue
        angle = np.arctan2(a[1, 2], a[0, 2])-np.arctan2(b[1, 2], b[0, 2])
        seed = rigid(angle, a[:3, 3]-apply(rigid(angle), b[:3, 3]))
        match = icp(fixed.xyz, moving.xyz, seed)
        if match and match.overlap >= .60 and match.rms <= .020:
            if best is None or match.overlap > best.overlap:
                best = match
    return best


def building(parts, require_markers):
    links = []
    for j, part in enumerate(parts):
        for i, other in enumerate(parts[:j]):
            match = marker_match(other.tags, part.tags, other.xyz, part.xyz)
            if match:
                links.append((i, j, match))
    placed = {0: np.eye(4)}
    while len(placed) < len(parts):
        before = len(placed)
        for i, j, match in links:
            if i in placed and j not in placed:
                placed[j] = placed[i] @ match.matrix
            elif j in placed and i not in placed:
                placed[i] = placed[j] @ np.linalg.inv(match.matrix)
        if len(placed) != before:
            continue
        if not require_markers:
            for j in range(1, len(parts)):
                if (j-1 in placed) != (j in placed):
                    match = endpoint_match(parts[j-1], parts[j])
                    if match:
                        links.append((j-1, j, match))
                        break
            else:
                match = None
            if match:
                continue
        missing = [f"{p.path.name} (IDs {p.report['markers']})"
                   for k, p in enumerate(parts) if k not in placed]
        raise ValueError("Could not connect " + ", ".join(missing) +
                         ". Include a shared ArUco sheet in two or more frames per scan, "
                         "or use overlapping start/end views with ICP enabled.")
    initial = [placed[i] for i in range(len(parts))]
    if len(links) >= len(parts):
        initial = solve(initial, links, [p.xyz.mean(0) for p in parts])
    return initial, links


def align(paths, folder, mm=20, minimum=1, limit=4, color="balanced", require_markers=False):
    start = time.perf_counter()
    if not paths or len({p.resolve() for p in paths}) != len(paths):
        raise ValueError("Choose distinct scans.")
    parts = [segment(p, minimum, limit) for p in paths]
    matrices, links = building(parts, require_markers)
    sources = []
    for part, mat in zip(parts, matrices):
        poses = [(Z_UP.T @ mat @ Z_UP @ pose).astype("f4") for pose in part.poses]
        sources.append((part.path, poses))
        part.report["toBuilding"] = mat.tolist()
        part.report["correctedPoses"] = [p.tolist() for p in poses]
    folder.mkdir(parents=True, exist_ok=True)
    result = scan.reconstruct(sources, folder, mm, minimum, limit, color)
    report = dict(scans=[p.report for p in parts], links=[describe(*link) for link in links],
                  seconds=round(time.perf_counter()-start, 2),
                  settings=dict(mm=mm, confidence=minimum, depth=limit, color=color,
                                requireMarkers=require_markers))
    (folder / "alignment.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    for item in report["scans"]:
        del item["correctedPoses"]
    return dict(result, alignment=report)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", nargs="+", type=Path)
    parser.add_argument("--folder", required=True, type=Path)
    parser.add_argument("--mm", type=int, default=20)
    parser.add_argument("--confidence", type=int, default=1)
    parser.add_argument("--range", type=float, default=4.)
    parser.add_argument("--color", choices=("balanced", "original"), default="balanced")
    parser.add_argument("--require-markers", action="store_true")
    args = parser.parse_args()
    try:
        print(json.dumps(align(args.files, args.folder, args.mm, args.confidence, args.range,
                               args.color, args.require_markers)))
    except Exception as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
