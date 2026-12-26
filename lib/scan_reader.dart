import 'dart:io';
import 'dart:typed_data';

const _le = Endian.little;
const _damaged = FormatException('The recording contains a damaged frame.');

typedef PointSink = void Function(double x, double y, double z, int sample);

/// Stream valid Z-up points in meters. The sample packs confidence, R, G, B.
({int frames, bool partial}) readScan(
  File file,
  PointSink add, {
  void Function(int percent)? onProgress,
}) {
  final input = file.openSync();
  try {
    final length = input.lengthSync();
    final magic = String.fromCharCodes(input.readSync(8));
    if (magic != 'ARHSCAN1' && magic != 'ARHSCAN2') {
      throw const FormatException(
        'This file is not a supported .arhscan recording.',
      );
    }
    final v2 = magic == 'ARHSCAN2';
    int frames = 0, percent = 0;
    bool partial = false;
    while (input.positionSync() < length) {
      final header = input.readSync(v2 ? 104 : 96);
      if (header.length != (v2 ? 104 : 96)) {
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
        throw _damaged;
      }
      final expected = width * height * 8;
      final size = v2 ? data.getUint32(96, _le) : expected;
      if (size == 0 || size > expected) throw _damaged;
      var pixels = input.readSync(size);
      if (pixels.length < size) {
        partial = true;
        break;
      }
      if (v2) {
        if (size < expected) pixels = _inflate(pixels, expected);
        if (_checksum(pixels) != data.getUint32(100, _le)) throw _damaged;
      }
      _project(add, data, width, height, ByteData.sublistView(pixels));
      frames++;
      final next = input.positionSync() * 100 ~/ length;
      if (next != percent) {
        percent = next;
        onProgress?.call(percent);
      }
    }
    if (frames == 0) {
      throw const FormatException('No complete frames in this recording.');
    }
    return (frames: frames, partial: partial);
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

void _project(
  PointSink add,
  ByteData header,
  int width,
  int height,
  ByteData pixels,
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
  for (int v = 0; v < height; v++) {
    for (int u = 0; u < width; u++) {
      final offset = (v * width + u) * 8;
      final quality = pixels.getUint8(offset + 4);
      if (quality != 1 && quality != 2) continue;
      final d = pixels.getFloat32(offset, _le);
      if (!(d >= .25 && d <= 5)) continue;
      final x = (u - cx) * d / fx, y = (cy - v) * d / fy;
      // ARKit looks along -Z. Convert world (X,Y,Z) to desktop (X,-Z,Y).
      emit(
        m[0] * x + m[4] * y - m[8] * d + m[12],
        -(m[2] * x + m[6] * y - m[10] * d + m[14]),
        m[1] * x + m[5] * y - m[9] * d + m[13],
        pixels.getUint32(offset + 4, Endian.big), // confidence, R, G, B
      );
    }
  }
}
