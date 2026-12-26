"""Compare the iPhone C detector with the dictionary used by processor/align.py.

Run python tool/check_markers.py path/to/compiled/library after building with
cc -O2 -shared -fPIC ios/Runner/MarkerDetector.c -o build/markers.so -lm
or cl /O2 /std:c11 /LD ios/Runner/MarkerDetector.c /Fobuild/MarkerDetector.obj
   /link /export:LSDetectMarkers /out:build/MarkerDetector.dll /implib:build/MarkerDetector.lib
"""
import ctypes as c
from pathlib import Path
import sys
import cv2
import numpy as np


class Hit(c.Structure):
    _fields_ = [('id', c.c_int32), ('corners', c.c_float * 8)]


detect = c.CDLL(str(Path(sys.argv[1]).resolve())).LSDetectMarkers
detect.argtypes = [c.c_void_p] + [c.c_int32]*5 + [c.POINTER(Hit), c.c_int32]
dictionary = cv2.aruco.getPredefinedDictionary(cv2.aruco.DICT_4X4_50)


def check(frame, expected):
    out = (Hit * 16)()
    h, w = frame.shape
    count = detect(frame.ctypes.data, w, h, frame.strides[0], 256, 192, out, len(out))
    ids = sorted(hit.id for hit in out[:count])
    assert ids == expected, (ids, expected)


def marker(i):
    return cv2.aruco.generateImageMarker(dictionary, i, 48)


blank = np.full((192, 256), 240, np.uint8)
check(blank, [])
check(blank*0, [])
for i in range(50):
    for rotation in range(4):
        image = blank.copy()
        image[60:108, 80:128] = np.rot90(marker(i), rotation)
        check(image, [i])
    # Uneven perspective, blur, reduced contrast and padded camera rows.
    square = np.float32([[0, 0], [47, 0], [47, 47], [0, 47]])
    quad = np.float32([[60, 25], [104, 35], [90, 81], [52, 69]])
    transform = cv2.getPerspectiveTransform(square, quad)
    image = cv2.warpPerspective(marker(i), transform, (256, 192), borderValue=255)
    image = (cv2.GaussianBlur(image, (3, 3), .7) * .55 + 35).astype('u1')
    large = cv2.resize(image, (1024, 768), interpolation=cv2.INTER_NEAREST)
    check(np.pad(large, ((0, 0), (0, 64)))[:, :1024], [i])
for other in [1, 2]:
    image = blank.copy()
    image[60:108, 40:88] = marker(1)
    image[60:108, 150:198] = marker(other)
    check(image, [1, other])
image = blank.copy()
image[60:108, 0:48] = marker(1)
check(image, [])
for size in [24, 32, 40, 52]:
    for i in range(1, 13):
        image = blank.copy()
        image[72:120, 104:152] = marker(i)
        for angle in range(0, 90, 5):
            rotation = cv2.getRotationMatrix2D((127.5, 95.5), angle, size/48)
            rotated = cv2.warpAffine(image, rotation, (256, 192), borderValue=240)
            check(cv2.GaussianBlur(rotated, (3, 3), .65), [i])
print("All 50 dictionary IDs, rotations, perspective, duplicate and negative checks passed.")
