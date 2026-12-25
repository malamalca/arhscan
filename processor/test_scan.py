import tempfile
import unittest
from pathlib import Path
import numpy as np
import pye57
import scan


class Pipeline(unittest.TestCase):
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


if __name__ == "__main__":
    unittest.main()
