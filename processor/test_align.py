import json
import re
from pathlib import Path
import tempfile
import unittest

import cv2
import numpy as np
import pye57

import align
import scan


def capture(path, items):
    with path.open('wb') as out:
        out.write(scan.MAGIC)
        for i, (image, pose, intrinsics) in enumerate(items):
            h, w = image.shape
            out.write(scan.HEADER.pack(w, h, i*.25, *intrinsics, *pose.T.flat))
            image.tofile(out)


def marker_frame(tags, placement):
    image = np.zeros((192, 256), scan.PIXEL)
    image['rgb'] = 250
    image['depth'] = 1.
    image['confidence'] = 2
    for marker in tags:
        x = 35 + (marker-1)*120
        pixels = cv2.aruco.generateImageMarker(align.DICTIONARY, marker, 48)
        image['rgb'][72:120, x:x+48] = pixels[..., None]
    return image, align.Z_UP.T @ placement @ align.Z_UP, (240, 240, 128, 96)


class Registration(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.paths = [self.root / f'room{i}.arhscan' for i in range(3)]

    def test_printable_patterns(self):
        sheet = Path(__file__).resolve().parents[1] / 'docs' / 'field' / 'markers.html'
        patterns = re.findall(r'<path d="([^"]+)"', sheet.read_text(encoding="utf-8"))
        self.assertEqual(len(patterns), 12)
        for marker, pattern in enumerate(patterns, 1):
            bits = np.full((6, 6), 255, dtype='u1')
            for x, y in re.findall(r'M(\d) (\d)h1v1h-1z', pattern):
                bits[int(y), int(x)] = 0
            np.testing.assert_array_equal(bits, cv2.aruco.generateImageMarker(
                align.DICTIONARY, marker, 6))

    def test_conflicting_markers(self):
        tags = align.detect(*marker_frame([1, 2], np.eye(4)), 1, 4)
        moved = {1: tags[1], 2: tags[2]+[0, 0, .3]}
        with self.assertRaisesRegex(ValueError, 'Inconsistent'):
            align.marker_match(tags, moved, [], [])

    def test_damaged_and_truncated_scans_still_align(self):
        moves = [np.eye(4), align.rigid(1.7, [3, 5, 2]), align.rigid(-.8, [-1, 5, 0])]
        for path, mat in zip(self.paths, moves):
            # Give every frame its own pose so a numbering error cannot hide.
            capture(path, [marker_frame([1, 2], mat @ align.rigid(0, [.02*i, 0, 0]))
                           for i in range(4)])
        size = (self.paths[0].stat().st_size-8)//4
        with self.paths[1].open('r+b') as stream:
            stream.seek(8 + size + 32)  # Pose of the second frame.
            stream.write(np.float32(np.nan).tobytes())
        with self.paths[2].open('r+b') as stream:
            stream.truncate(8 + 4*size - 100)
        for color in ('balanced', 'original'):
            info = align.align(self.paths, self.root, color=color, require_markers=True)
            self.assertTrue(info['partial'])
            scans = info['alignment']['scans']
            self.assertEqual([s['partial'] for s in scans], [False, True, True])
            self.assertEqual([s['frames'] for s in scans], [4, 3, 3])
            saved = json.loads((self.root / 'alignment.json').read_text())['scans']
            self.assertEqual([len(s['correctedPoses']) for s in saved], [4, 3, 3])
            x = [pose[0][3] for pose in saved[1]['correctedPoses']]
            np.testing.assert_allclose(np.diff(x), [.04, .02], atol=1e-5)

    def test_scan_without_complete_frames_is_rejected(self):
        capture(self.paths[0], [marker_frame([1], np.eye(4))])
        with self.paths[0].open('r+b') as stream:
            stream.truncate(5000)
        with self.assertRaisesRegex(ValueError, 'No usable points'):
            align.align(self.paths[:1], self.root)

    def test_building_cycle(self):
        moves = [np.eye(4), align.rigid(2.4, [3, 5, 2]), align.rigid(-1.7, [-1, 5, 0])]
        for path, mat in zip(self.paths, moves):
            capture(path, [marker_frame([1, 2], mat)]*3)
        parts = [align.segment(path, 1, 4) for path in self.paths]
        result, links = align.building(parts, True)
        self.assertEqual(len(links), 3)
        for mat, recovered in zip(moves, result):
            np.testing.assert_allclose(recovered @ mat, np.eye(4), atol=1e-5)

    def test_marker_chain_out_of_order_and_export(self):
        moves = [np.eye(4), align.rigid(1.7, [3, 5, 2]), align.rigid(-.8, [-1, 5, 0])]
        for path, tags, mat in zip(self.paths, [[1], [2], [1, 2]], moves):
            capture(path, [marker_frame(tags, mat)]*3)
        info = align.align(self.paths, self.root, require_markers=True)
        self.assertEqual(len(info['alignment']['links']), 2)
        for report, mat in zip(info['alignment']['scans'], moves):
            np.testing.assert_allclose(report['toBuilding'] @ mat, np.eye(4), atol=1e-5)
        self.assertEqual((self.root / 'points.bin').stat().st_size, info['points']*16)
        self.assertEqual((self.root / 'sources.bin').stat().st_size, info['points']*2)
        filename = self.root / 'building.e57'
        scan.export(self.root, filename)
        with pye57.E57(str(filename)) as out:
            data = out.read_scan_raw(0)
            np.testing.assert_allclose(data['cartesianY'], 1., atol=1e-5)
            self.assertEqual(len(data['colorRed']), info['points'])

    def test_disconnected_and_flat_wall_rejected(self):
        for i, path in enumerate(self.paths[:2]):
            capture(path, [marker_frame([i+1], np.eye(4))]*3)
        with self.assertRaisesRegex(ValueError, 'Could not connect'):
            align.align(self.paths[:2], self.root)
        with self.assertRaisesRegex(ValueError, 'distinct'):
            align.align([self.paths[0]]*2, self.root)

    def test_camera_seed_and_icp(self):
        scan.demo(self.paths[0])
        move = align.rigid(.76, [2, -3, .7])
        shifted = [(img, align.Z_UP.T @ move @ align.Z_UP @ pose, cal)
                   for img, pose, cal in scan.frames(self.paths[0])]
        capture(self.paths[1], shifted)
        result = align.align(self.paths[:2], self.root, color='original')
        alignment = result['alignment']
        self.assertEqual(alignment['links'][0]['method'], 'ICP')
        np.testing.assert_allclose(alignment['scans'][1]['toBuilding'] @ move,
                                   np.eye(4), atol=.003)
        with self.assertRaisesRegex(ValueError, 'Could not connect'):
            align.align(self.paths[:2], self.root, require_markers=True)

    def test_icp_loop_closure(self):
        scan.demo(self.paths[0])
        frames = list(scan.frames(self.paths[0]))[:5]
        items = []
        for offset in [0., 1.6, 1.85, .09]:
            for image, pose, cal in frames:
                drifted = pose.copy()
                drifted[0, 3] += offset
                items.append((image, drifted, cal))
        capture(self.paths[1], items)
        result = align.align([self.paths[1]], self.root)
        loop = result['alignment']['scans'][0]['loops'][0]
        self.assertAlmostEqual(loop['offsetMm'], 90, delta=5)
        poses = json.loads((self.root / 'alignment.json').read_text())['scans'][0]['correctedPoses']
        self.assertAlmostEqual(poses[-1][0][3], frames[4][1][0, 3], delta=.005)
        self.assertAlmostEqual(poses[17][0][3], poses[2][0][3], delta=.005)
        self.assertLess(poses[7][0][3], items[7][1][0, 3]-.01)

    def test_marker_loop_closure(self):
        capture(self.paths[0], [marker_frame(tags, align.rigid(0, [x, 0, 0]))
                                for tags, x in [([1], 0.), ([], 2.), ([], 1.5), ([1], .1)]
                                for _ in range(5)])
        part = align.segment(self.paths[0], 1, 4)
        self.assertEqual(part.report['loops'][0]['method'], 'ArUco 1')
        self.assertAlmostEqual(part.poses[-1][0, 3], 0., delta=.002)
        self.assertEqual(part.report['markers'], [1])


if __name__ == '__main__':
    unittest.main()
