import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'cloud.dart';
import 'scan_reader.dart';

const _le = Endian.little;

/// Read one frame at a time in a worker isolate. Never modify the recording.
/// Neighboring frames overlap heavily, so decode at most every fourth frame of a
/// long scan. That leaves about one second between the frames used.
Cloud readPreview(File file, {void Function(int percent)? onProgress}) {
  final grid = _Grid();
  final scan = readScan(
    file,
    grid.add,
    onProgress: onProgress,
    step: (countFrames(file) ~/ 500).clamp(1, 4),
  );
  return grid.cloud(scan.frames, scan.partial);
}

typedef _Point = ({double x, double y, double z, int sample});

class _Grid {
  static const _limit = 80000;
  var _cells = <int, _Point>{};
  double _scale = 100; // Start at 1 cm. Coarsen as the scanned area grows.

  void add(double x, double y, double z, int sample) {
    _insert(x, y, z, sample);
    while (_cells.length > _limit * 2) {
      final previous = _cells;
      _cells = {};
      _scale /= 2;
      for (final p in previous.values) {
        _insert(p.x, p.y, p.z, p.sample);
      }
    }
  }

  void _insert(double x, double y, double z, int sample) {
    // Pack three signed 21-bit voxel coordinates.
    final key =
        (((x * _scale).floor() & 0x1fffff) << 42) |
        (((y * _scale).floor() & 0x1fffff) << 21) |
        ((z * _scale).floor() & 0x1fffff);
    final old = _cells[key];
    if (old != null && (old.sample >> 24) >= (sample >> 24)) return;
    _cells[key] = (x: x, y: y, z: z, sample: sample);
  }

  Cloud cloud(int frames, bool partial) {
    if (_cells.isEmpty) {
      throw const FormatException('No usable depth points in this recording.');
    }
    final count = min(_cells.length, _limit);
    final data = ByteData(count * 16);
    final low = List.filled(3, double.infinity);
    final high = List.filled(3, double.negativeInfinity);
    int index = 0, kept = 0;
    for (final p in _cells.values) {
      if (index++ != kept * _cells.length ~/ count) continue;
      final offset = kept++ * 16;
      data.setFloat32(offset, p.x, _le);
      data.setFloat32(offset + 4, p.y, _le);
      data.setFloat32(offset + 8, p.z, _le);
      data.setUint32(
        offset + 12,
        (p.sample << 8) | (p.sample >> 24),
        Endian.big,
      );
      for (int i = 0; i < 3; i++) {
        final value = data.getFloat32(offset + 4 * i, _le);
        low[i] = min(low[i], value);
        high[i] = max(high[i], value);
      }
    }
    return Cloud({
      'points': count,
      'frames': frames,
      'low': low,
      'high': high,
      'partial': partial,
    }, data.buffer.asUint8List());
  }
}
