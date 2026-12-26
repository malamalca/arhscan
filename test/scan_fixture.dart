import 'dart:convert';

// Python struct.pack + zlib (raw DEFLATE). 4x2 depth map, two valid samples,
// camera rotated 90 degrees about Y and translated by (1, 2, 3) metres.
final compressedScan = base64Decode(
  'QVJIU0NBTjIEAAAAAgAAAAAAAAAAAPA/AAAAQAAAAEAAAIA/AAAAAAAAAAAAAAAA'
  'AACAvwAAAAAAAAAAAACAPwAAAAAAAAAAAACAPwAAAAAAAAAAAAAAAAAAgD8AAABA'
  'AABAQAAAgD8UAAAAgwRFr2NgYHBg3LVxMQNh4MA0ff1qdEEA',
);
