import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

const _le = Endian.little;
const _damaged = FormatException('The recording contains a damaged frame.');

typedef PointSink = void Function(double x, double y, double z, int sample);

/// Stream valid Z-up points in meters. The sample packs confidence, R, G, B.
///
/// Skip a damaged frame if its declared length still leads to the next one. Stop
/// at a damaged header. Either way [partial] tells the caller to warn. Decode
/// only every [step]th frame for an overview. The frame count includes the rest.
({int frames, bool partial}) readScan(
  File file,
  PointSink add, {
  void Function(int percent)? onProgress,
  int step = 1,
}) {
  final input = file.openSync();
  try {
    final length = input.lengthSync();
    final magic = String.fromCharCodes(input.readSync(8));
    if (magic != 'ARHSCAN1' && magic != 'ARHSCAN2' && magic != 'ARHSCAN3') {
      throw const FormatException(
        'This file is not a supported .arhscan recording.',
      );
    }
    final compressed = magic != 'ARHSCAN1';
    final glass = magic == 'ARHSCAN3' ? _readGlass(input) : const <_Pane>[];
    int index = 0, frames = 0, decoded = 0, percent = 0;
    bool partial = false, damaged = false;
    while (input.positionSync() < length) {
      final header = input.readSync(compressed ? 104 : 96);
      if (header.length != (compressed ? 104 : 96)) {
        partial = true;
        break;
      }
      final data = ByteData.sublistView(header);
      final width = data.getUint32(0, _le), height = data.getUint32(4, _le);
      if (width < 1 ||
          width > 1024 ||
          height < 1 ||
          height > 1024 ||
          !data.getFloat64(8, _le).isFinite) {
        damaged = true;
        break;
      }
      final expected = width * height * 8;
      final size = compressed ? data.getUint32(96, _le) : expected;
      if (size == 0 || size > expected) {
        damaged = true;
        break;
      }
      final end = input.positionSync() + size;
      if (end > length) {
        partial = true;
        break;
      }
      if (index++ % step != 0) {
        input.setPositionSync(end);
        frames++;
      } else {
        try {
          var pixels = input.readSync(size);
          if (compressed) {
            if (size < expected) pixels = _inflate(pixels, expected);
            if (_checksum(pixels) != data.getUint32(100, _le)) throw _damaged;
          }
          _project(
            add,
            data,
            width,
            height,
            ByteData.sublistView(pixels),
            glass,
          );
          frames++;
          decoded++;
        } on FormatException {
          damaged = true;
        }
      }
      final next = input.positionSync() * 100 ~/ length;
      if (next != percent) {
        percent = next;
        onProgress?.call(percent);
      }
    }
    if (decoded == 0) {
      if (damaged) throw _damaged;
      throw const FormatException('No complete frames in this recording.');
    }
    return (frames: frames, partial: partial || damaged);
  } finally {
    input.closeSync();
  }
}

/// Count frames from their headers alone, without reading any pixels.
int countFrames(File file) {
  final input = file.openSync();
  try {
    final length = input.lengthSync();
    final magic = String.fromCharCodes(input.readSync(8));
    final compressed = magic == 'ARHSCAN2' || magic == 'ARHSCAN3';
    final size = compressed ? 104 : 96;
    int frames = 0, position = magic == 'ARHSCAN3' ? 8 + _glassBytes : 8;
    while (position + size <= length) {
      input.setPositionSync(position);
      final data = ByteData.sublistView(input.readSync(size));
      final width = data.getUint32(0, _le), height = data.getUint32(4, _le);
      if (width < 1 || width > 1024 || height < 1 || height > 1024) break;
      final pixels = compressed ? data.getUint32(96, _le) : width * height * 8;
      if (pixels == 0 || pixels > width * height * 8) break;
      position += size + pixels;
      if (position <= length) frames++;
    }
    return frames;
  } finally {
    input.closeSync();
  }
}

// Stop raw DEFLATE expansion at the declared pixel count, even for imported files.
class _FrameSink implements Sink<List<int>> {
  _FrameSink(int size) : bytes = Uint8List(size);
  final Uint8List bytes;
  int written = 0;

  @override
  void add(List<int> chunk) {
    final end = written + chunk.length;
    if (end > bytes.length) throw _damaged;
    bytes.setRange(written, end, chunk);
    written = end;
  }

  @override
  void close() {
    if (written != bytes.length) throw _damaged;
  }
}

Uint8List _inflate(Uint8List block, int expected) {
  final sink = _FrameSink(expected);
  try {
    ZLibDecoder(raw: true).startChunkedConversion(sink)
      ..add(block)
      ..close();
  } on FormatException {
    throw _damaged;
  }
  return sink.bytes;
}

int _checksum(Uint8List bytes) {
  int a = 1, b = 0;
  for (int i = 0; i < bytes.length; i++) {
    a += bytes[i];
    b += a;
  }
  return ((b % 65521) << 16) | (a % 65521);
}

const _glassBytes = 8 + 128 * 24;

List<_Pane> _readGlass(RandomAccessFile input) {
  const invalid = FormatException('Damaged glass boundaries. Recopy the scan.');
  final bytes = input.readSync(_glassBytes);
  if (bytes.length != _glassBytes) throw invalid;
  final data = ByteData.sublistView(bytes);
  final count = data.getUint32(4, _le);
  if (count > 128 ||
      data.getUint32(0, _le) != _checksum(Uint8List.sublistView(bytes, 4))) {
    throw invalid;
  }
  return List.generate(count, (i) {
    final p = List.generate(6, (j) => data.getFloat32(8 + i * 24 + j * 4, _le));
    final dx = p[2] - p[0], dz = p[3] - p[1];
    if (p.any((v) => !v.isFinite || v.abs() > 2000) ||
        p[4] >= p[5] ||
        dx * dx + dz * dz < .0001) {
      throw invalid;
    }
    return _Pane(p[0], p[1], dx, dz, p[4], p[5]);
  });
}

class _Pane {
  const _Pane(this.x, this.z, this.dx, this.dz, this.bottom, this.top);
  final double x, z, dx, dz, bottom, top;

  // Skip panes behind the camera or beyond range once per frame. Depth is
  // linear on the rectangle, so the four corners bound every possible hit.
  bool inRange(List<double> m) {
    final start =
        (m[12] - x) * m[8] + (m[14] - z) * m[10] + (m[13] - bottom) * m[9];
    final across = -dx * m[8] - dz * m[10];
    final up = (bottom - top) * m[9];
    final near = start + (across < 0 ? across : 0) + (up < 0 ? up : 0);
    final far = start + (across > 0 ? across : 0) + (up > 0 ? up : 0);
    return near <= 5.01 && far >= -.01;
  }

  // The ray runs from the original camera to the measured point, in ARKit
  // axes. Allow 3 cm beyond the plane, measured straight out from it, for the
  // frame and depth noise.
  bool blocks(List<double> m, double rx, double ry, double rz) {
    final det = rx * dz - rz * dx;
    if (det.abs() <= 1e-7) return false;
    final ox = x - m[12], oz = z - m[14];
    final t = (ox * dz - oz * dx) / det;
    if (t <= 0 || (1 - t) * det.abs() <= .03 * sqrt(dx * dx + dz * dz)) {
      return false;
    }
    final y = m[13] + t * ry;
    if (y < bottom || y > top) return false;
    final s = (ox * rz - oz * rx) / det;
    return s >= 0 && s <= 1;
  }
}

void _project(
  PointSink add,
  ByteData header,
  int width,
  int height,
  ByteData pixels,
  List<_Pane> glass,
) {
  void emit(double x, double y, double z, int sample) {
    if (x.abs() >= 10000 || y.abs() >= 10000 || z.abs() >= 10000) {
      throw _damaged;
    }
    add(x, y, z, sample);
  }

  double field(int offset) => header.getFloat32(offset, _le);
  final fx = field(16), fy = field(20), cx = field(24), cy = field(28);
  final m = List.generate(16, (i) => field(32 + 4 * i));
  if (!(fx > 0 &&
          fx <= 10000 &&
          fy > 0 &&
          fy <= 10000 &&
          cx.abs() <= width &&
          cy.abs() <= height) ||
      m.any((v) => !v.isFinite || v.abs() > 2000) ||
      m[3].abs() > .001 ||
      m[7].abs() > .001 ||
      m[11].abs() > .001 ||
      (m[15] - 1).abs() > .001) {
    throw _damaged;
  }
  // The first three columns of a rigid camera pose are orthonormal.
  for (int i = 0; i < 12; i += 4) {
    for (int j = 0; j <= i; j += 4) {
      final dot = m[i] * m[j] + m[i + 1] * m[j + 1] + m[i + 2] * m[j + 2];
      if ((dot - (i == j ? 1 : 0)).abs() > .01) throw _damaged;
    }
  }
  final panes = glass.isEmpty
      ? glass
      : glass.where((pane) => pane.inRange(m)).toList();
  for (int v = 0; v < height; v++) {
    pixel:
    for (int u = 0; u < width; u++) {
      final offset = (v * width + u) * 8;
      final quality = pixels.getUint8(offset + 4);
      if (quality != 1 && quality != 2) continue;
      final d = pixels.getFloat32(offset, _le);
      if (!(d >= .25 && d <= 5)) continue;
      final x = (u - cx) * d / fx, y = (cy - v) * d / fy;
      final rx = m[0] * x + m[4] * y - m[8] * d;
      final ry = m[1] * x + m[5] * y - m[9] * d;
      final rz = m[2] * x + m[6] * y - m[10] * d;
      for (int i = 0; i < panes.length; i++) {
        if (panes[i].blocks(m, rx, ry, rz)) continue pixel;
      }
      // ARKit looks along -Z. Convert world (X,Y,Z) to desktop (X,-Z,Y).
      emit(
        rx + m[12],
        -(rz + m[14]),
        ry + m[13],
        pixels.getUint32(offset + 4, Endian.big), // confidence, R, G, B
      );
    }
  }
}
