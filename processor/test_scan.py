import tempfile
import unittest
import struct
import zlib
from pathlib import Path
import numpy as np
import pye57
import scan


class Pipeline(unittest.TestCase):
    def test_glass_tolerance_is_measured_from_the_plane(self):
        pane = np.array([[-1, 0, 1, 0, -1, 1.]])
        for degrees in (0, 45, 60, 75):
            a = np.radians(degrees)
            pose = np.eye(4)
            pose[:3, :3] = [[np.cos(a), 0, np.sin(a)], [0, 1, 0], [-np.sin(a), 0, np.cos(a)]]
            pose[:3, 3] = [2*np.sin(a), 0, 2*np.cos(a)]
            image = np.zeros((1, 1), scan.PIXEL)
            for behind, kept in ((-.5, True), (.02, True), (.029, True), (.031, False), (.1, False)):
                image['depth'] = 2 + behind/np.cos(a)
                out = scan.mask_glass(image, pose, (200, 200, 0, 0), pane)
                self.assertEqual(out['depth'][0, 0] > 0, kept, (degrees, behind))

    def test_glass_filters_both_sides_before_reconstruction(self):
        table = struct.pack("<I6f", 1, -.6, -1, .6, -1, -.4, .4) + bytes(127*24)
        image = np.zeros((3, 5), scan.PIXEL)
        image['depth'] = 2
        image['depth'][1, 1:3] = [.5, 1.02]
        image['confidence'] = 2
        image['rgb'] = [20, 120, 55]
        pixels = image.tobytes()
        with self.file.open("wb") as out:
            out.write(scan.GLASS + struct.pack("<I", zlib.adler32(table)) + table)
            for i in range(2):
                pose = np.eye(4)
                if i:
                    pose[0, 0] = pose[2, 2] = -1
                    pose[2, 3] = -2
                out.write(scan.HEADER.pack(5, 3, i, 2, 2, 2, 1, *pose.T.flat))
                payload = zlib.compress(pixels, wbits=-15) if i else pixels
                out.write(scan.BLOCK.pack(len(payload), zlib.adler32(pixels)) + payload)
        decoded = list(scan.frames(self.file))
        self.assertEqual(len(decoded), 2)
        expected = image.copy()
        expected[1, 3] = np.zeros((), scan.PIXEL)
        for frame, _, _ in decoded:
            np.testing.assert_array_equal(frame, expected)
        info = scan.process(self.file, self.root)
        self.assertEqual(info['points'], 28)
        original = self.file.read_bytes()
        self.file.write_bytes(original[:18] + bytes([original[18] ^ 1]) + original[19:])
        with self.assertRaisesRegex(ValueError, "glass boundaries"):
            list(scan.frames(self.file))
        self.file.write_bytes(original[:20])
        with self.assertRaisesRegex(ValueError, "Incomplete glass"):
            list(scan.frames(self.file))

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.file = self.root / "sample.arhscan"

    def test_roundtrip(self):
        scan.demo(self.file)
        info = scan.process(self.file, self.root)
        self.assertEqual(info["frames"], 24)
        self.assertGreater(info["points"], 20000)
        self.assertAlmostEqual(info["low"][2], -1.45, places=4)
        self.assertAlmostEqual(info["high"][1], 2, places=4)
        raw = np.fromfile(self.root / "points.bin", scan.POINT)
        for ext in ["ply", "e57"]:
            scan.export(self.root, self.file.with_suffix("."+ext))
        body = self.file.with_suffix(".ply").read_bytes().split(b"end_header\n",1)[1]
        self.assertEqual(body, raw.view("u1").reshape(-1,16)[:,:15].tobytes())
        with pye57.E57(str(self.file.with_suffix(".e57"))) as e57:
            saved = e57.read_scan_raw(0)
            for i, axis in enumerate("XYZ"):
                np.testing.assert_allclose(saved["cartesian"+axis], raw["xyz"][:,i], atol=1e-6)
            for i, color in enumerate(("Red","Green","Blue")):
                np.testing.assert_array_equal(saved["color"+color], raw["rgb"][:,i])
        print("Round trip:", info)

    def test_fine_spacing_and_full_scan_ids(self):
        scan.demo(self.file)
        default = scan.process(self.file, self.root, color="original")
        # Two copies have the same depth and confidence. The first wins.
        info = scan.reconstruct([(self.file, None)] * 2, self.root, 5, 1, 4, "original")
        self.assertGreater(info["points"], max(80000, default["points"]))
        self.assertEqual((self.root / "preview.bin").stat().st_size, 80000 * 16)
        self.assertEqual((self.root / "sources.bin").stat().st_size, 80000 * 2)
        ids = np.fromfile(self.root / "point-sources.bin", "<u2")
        self.assertEqual(len(ids), info["points"])
        self.assertTrue((ids == 0).all())
        self.assertEqual((self.root / "points.bin").stat().st_size, len(ids) * 16)

    def test_axes_confidence_and_partial(self):
        pose = np.eye(4)
        pose[:3,3] = [1,2,3]
        with self.file.open("wb") as out:
            out.write(scan.MAGIC)
            out.write(scan.HEADER.pack(3,1,1,2,2,1,0,*pose.T.flat))
            out.write(bytes.fromhex("0000803f00010203 0000004002040506 0000004001070809 ff"))
        result = scan.process(self.file,self.root,minimum=2)
        self.assertTrue(result["partial"])
        self.assertEqual(result["points"],1)
        self.assertEqual(result["low"],[1,-1,2])
        result = scan.process(self.file,self.root)
        self.assertEqual(result["points"],2)
        self.assertEqual(result["high"],[2,-1,2])
        with self.assertRaises(ValueError):
            scan.process(self.file,self.root,limit=1)

    def test_clipped_export_includes_boundaries_and_preserves_cache(self):
        points = np.zeros(7, scan.POINT)
        points["xyz"] = [[-1, 0, 1.2], [1, 2, 1.3], [0, 1, 1.25],
                         [-2, 1, 1.2], [0, -1, 1.2], [0, 1, 1.19], [0, 1, 1.31]]
        points["rgb"] = np.arange(21).reshape(7, 3)
        cache = self.root / "points.bin"
        points.tofile(cache)
        clip = [-1, 1, 0, 2, 1.2, 1.3]
        for ext in ['.ply', '.e57']:
            output = self.file.with_suffix(ext)
            self.assertEqual(scan.export(self.root, output, clip)['points'], 3)
            if ext == '.ply':
                payload = output.read_bytes().split(b'end_header\n', 1)[1]
                self.assertEqual(payload, points[:3].view('u1').reshape(3, 16)[:, :15].tobytes())
            else:
                with pye57.E57(str(output)) as cloud:
                    saved = cloud.read_scan_raw(0)
                    for i, axis in enumerate('XYZ'):
                        np.testing.assert_allclose(saved['cartesian'+axis], points['xyz'][:3,i], atol=1e-6)
            before = output.read_bytes()
            for bad in ([2,3,0,1,1,2], [1,-1,0,2,1,2], [np.nan,1,0,2,1,2], [1,2]):
                with self.assertRaises(ValueError):
                    scan.export(self.root, output, bad)
                self.assertEqual(output.read_bytes(), before)
        self.assertEqual(cache.read_bytes(), points.tobytes())

    def test_voxels(self):
        raw = np.zeros(3, scan.POINT)
        raw["xyz"][:,0] = [-.001,0,.001]
        raw["quality"] = [2,1,2]
        data = scan.reduce_cloud(raw,20)
        self.assertEqual(len(data),2)
        self.assertEqual(data["quality"].tolist(),[2,2])

    def test_invalid(self):
        self.file.write_bytes(b"not a scan")
        with self.assertRaises(ValueError):
            scan.process(self.file,self.root)

    def test_compressed_repeats_keep_geometry_and_calibration(self):
        image = np.zeros((32,32),scan.PIXEL)
        image['depth'] = 1.5
        image['confidence'] = 1
        image['rgb'] = [64,120,190]
        with self.file.open("wb") as out:
            out.write(scan.MAGIC)
            for i in range(6):
                out.write(scan.HEADER.pack(32,32,i,120,120,16,16,*np.eye(4).flat))
                if i == 3:
                    image["confidence"] = 2
                image.tofile(out)
        compact=self.root/'compact.arhscan'
        lossless=self.root/'lossless.arhscan'
        result=scan.compress(self.file,compact)
        self.assertLess(result['bytes'],self.file.stat().st_size)
        self.assertEqual(result['frames'],6)
        self.assertLess(result['retained'],6*1024)
        decoded=list(scan.frames(compact))
        self.assertEqual(np.count_nonzero(decoded[2][0]["confidence"]),64)
        self.assertEqual(np.count_nonzero(decoded[3][0]["confidence"]),1024)
        scan.compress(self.file,lossless,False)
        for old,new in zip(scan.frames(self.file),scan.frames(lossless),strict=True):
            self.assertEqual(old[0].tobytes(),new[0].tobytes())
            np.testing.assert_array_equal(old[1],new[1])
        scan.process(self.file,self.root)
        original=(self.root/'points.bin').read_bytes()
        scan.process(compact,self.root)
        self.assertEqual((self.root/'points.bin').read_bytes(),original)
        with self.assertRaises(FileExistsError):
            scan.compress(self.file,compact)
        # A partial final block and a damaged earlier block both lose one frame.
        original=bytearray(compact.read_bytes())
        compact.write_bytes(original[:-1])
        info=scan.process(compact,self.root)
        self.assertTrue(info["partial"])
        self.assertEqual(info["frames"],5)
        original[8+scan.HEADER.size+4] ^= 1
        compact.write_bytes(original)
        self.assertEqual([f is None for f in scan.frames(compact)],[True]+[False]*5)
        info=scan.process(compact,self.root)
        self.assertEqual((info["frames"],info["partial"]),(5,True))

    def test_damaged_frames_are_skipped(self):
        first = self.root / "v1.arhscan"
        scan.demo(first)
        scan.compress(first, self.file, compact=False)
        whole = self.file.read_bytes()
        good = list(scan.frames(self.file))
        starts, position = [], 8
        while position < len(whole):
            starts.append(position)
            size, _ = scan.BLOCK.unpack_from(whole, position + scan.HEADER.size)
            position += scan.HEADER.size + scan.BLOCK.size + size
        bad = starts[12]
        body = bad + scan.HEADER.size + scan.BLOCK.size

        def damaged(offset, value):
            data = bytearray(whole)
            data[offset:offset+len(value)] = value
            self.file.write_bytes(data)
            return list(scan.frames(self.file))

        nan = struct.pack("<f", np.nan)
        # Pixels, checksum, focal length and pose leave the next header in place.
        for offset, value in [(body + 200, bytes(8)), (body - 4, bytes(4)),
                              (bad + 16, nan), (bad + 32, nan)]:
            found = damaged(offset, value)
            self.assertEqual([i for i, f in enumerate(found) if f is None], [12])
            for old, new in zip(good[13:], found[13:], strict=True):
                np.testing.assert_array_equal(old[0], new[0])
                np.testing.assert_array_equal(old[1], new[1])
        # Balanced color makes a second pass and must number the frames alike.
        for color in ("balanced", "original"):
            info = scan.process(self.file, self.root, color=color)
            self.assertEqual((info["frames"], info["partial"]), (23, True))
        # Without valid dimensions or a length there is no way to the next frame.
        for offset, value in [(bad, bytes(4)), (body - 8, bytes(4))]:
            found = damaged(offset, value)
            self.assertEqual((len(found), found[-1]), (13, None))

    def test_damaged_v1_pose_keeps_later_frames(self):
        scan.demo(self.file)
        data = bytearray(self.file.read_bytes())
        data[8+32:8+36] = struct.pack("<f", np.nan)
        self.file.write_bytes(data)
        found = list(scan.frames(self.file))
        self.assertEqual([f is None for f in found], [True]+[False]*23)
        with self.assertRaisesRegex(ValueError, "damaged or incomplete"):
            scan.compress(self.file, self.root / "copy.arhscan")
        self.assertFalse((self.root / "copy.arhscan").exists())

    def test_bounded_v2_decode(self):
        import zlib
        header=scan.HEADER.pack(2,2,1,1,1,1,1,*np.eye(4).flat)
        body=zlib.compress(b'X'*1000,wbits=-15)
        self.file.write_bytes(scan.COMPRESSED+header+scan.BLOCK.pack(len(body),0)+body)
        with self.assertRaisesRegex(ValueError,"compressed frame"):
            list(scan.frames(self.file))
        pixels=bytes(range(32))
        self.file.write_bytes(scan.COMPRESSED+header+scan.BLOCK.pack(32,zlib.adler32(pixels))+pixels)
        self.assertEqual(next(scan.frames(self.file))[0].tobytes(),pixels)

    def test_exposure_balance_preserves_geometry_and_raw_mode(self):
        size = 64
        image = np.zeros((size, size), scan.PIXEL)
        image["depth"] = 2.
        image["confidence"] = 2
        with self.file.open("wb") as out:
            out.write(scan.MAGIC)
            for i, color in enumerate([[100,110,120], [150,143,156], [77,78,79]]):
                pose = np.eye(4)
                if i == 2:
                    pose[0,3] = 10
                out.write(scan.HEADER.pack(size,size,i,64,64,32,32,*pose.T.flat))
                image["rgb"] = color
                image.tofile(out)
        gains = scan.exposure_gains(self.file,1,4)
        np.testing.assert_allclose(gains[0]*[100,110,120],gains[1]*[150,143,156],atol=2)
        np.testing.assert_allclose(gains[2],1)
        scan.process(self.file, self.root, color="original")
        raw=np.fromfile(self.root/"points.bin",scan.POINT)
        scan.process(self.file, self.root)
        corrected=np.fromfile(self.root/"points.bin",scan.POINT)
        np.testing.assert_array_equal(corrected["xyz"],raw["xyz"])
        near=raw["xyz"][:,0]<5
        self.assertTrue(np.all(raw["rgb"][near]==[100,110,120]))
        self.assertTrue(np.all(corrected["rgb"][near] > raw["rgb"][near]))
        np.testing.assert_array_equal(corrected["rgb"][~near],raw["rgb"][~near])

    def test_weighted_color_and_singleton(self):
        raw=np.zeros(3,scan.POINT)
        raw["xyz"][:,0]=[0.001,0.002,0.045]
        raw["rgb"]=[[0,0,90],[60,30,0],[11,22,33]]
        raw["quality"]=[1,2,2]
        data,weights=scan.reduce_cloud(raw,20,raw["quality"].astype('f4'))
        np.testing.assert_array_equal(data["rgb"],[[40,20,30],[11,22,33]])
        np.testing.assert_array_equal(data["xyz"],raw["xyz"][[1,2]])
        np.testing.assert_array_equal(weights,[3,2])


if __name__ == "__main__":
    unittest.main()
