import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'scan_reader.dart';

enum ExportFormat { e57, las, arhscan }

const _le = Endian.little;

// Leave room for iOS and for the app that receives the file.
const _spare = 100000000;

/// Estimate the export size from a sample of frames. Compact keeps more points
/// just after its history resets every 48 frames, so avoid a step that shares a
/// factor with 48.
int estimateExport(File source, ExportFormat format, {bool compress = true}) {
  final frames = countFrames(source);
  int step = max(1, frames ~/ 24);
  while (step > 1 && (step.isEven || step % 3 == 0)) {
    step--;
  }
  int points = 0;
  readScan(source, (_, _, _, _) => points++, step: step);
  final sampled = (frames + step - 1) ~/ step;
  // E57 packs millimeters into about 17 bits per axis, plus 24 bits of color.
  final bytes = format == ExportFormat.las ? 26 : (compress ? 10 : 15);
  return points * frames ~/ max(1, sampled) * bytes;
}

/// Run in a worker isolate, writing only to a new temporary file.
bool exportCloud(
  File source,
  File destination,
  ExportFormat format, {
  bool compressE57 = true,
  int? freeBytes,
  void Function(int)? onProgress,
}) {
  if (format == ExportFormat.arhscan) {
    throw ArgumentError('Share the original recording directly.');
  }
  if (freeBytes != null) {
    final size = estimateExport(source, format, compress: compressE57);
    if (size + _spare > freeBytes) {
      throw FormatException(
        'Not enough storage. This ${format.name.toUpperCase()} export needs about '
        '${_space(size + _spare)} and ${_space(freeBytes)} is free.',
      );
    }
  }
  destination.createSync(exclusive: true);
  final file = destination.openSync(mode: FileMode.write);
  try {
    final _Writer writer;
    var progress = onProgress;
    if (format == ExportFormat.las) {
      writer = _Las(file);
    } else {
      final e57 = _E57(file);
      if (compressE57) {
        e57.measure(source, (p) => onProgress?.call(p ~/ 2));
        progress = (p) => onProgress?.call(50 + p ~/ 2);
      }
      writer = e57;
    }
    final scan = readScan(source, writer.add, onProgress: progress);
    if (writer.count == 0) {
      throw const FormatException('No usable depth points in this recording.');
    }
    writer.finish();
    return scan.partial;
  } finally {
    file.closeSync();
  }
}

String _space(int bytes) => bytes >= 1000000000
    ? '${(bytes / 1e9).toStringAsFixed(1)} GB'
    : '${(bytes / 1e6).ceil()} MB';

abstract class _Writer {
  _Writer(this.file);
  final RandomAccessFile file;
  int count = 0;
  final low = List.filled(3, double.infinity);
  final high = List.filled(3, double.negativeInfinity);

  void updateBounds(int axis, double value) {
    low[axis] = min(low[axis], value);
    high[axis] = max(high[axis], value);
  }

  void add(double x, double y, double z, int sample);
  void finish();
}

// LAS 1.2, point record format 2 (XYZ with 16-bit RGB).
class _Las extends _Writer {
  _Las(super.file) {
    file.setPositionSync(_headerSize);
  }
  static const _headerSize = 227, _stride = 26;
  final buffer = ByteData(4096 * _stride);
  int used = 0;

  @override
  void add(double x, double y, double z, int sample) {
    if (count == 0xffffffff) {
      throw const FormatException('Too many points for LAS 1.2. Choose E57.');
    }
    for (int i = 0; i < 3; i++) {
      final value = i == 0
          ? x
          : i == 1
          ? y
          : z;
      final mm = (value * 1000).round();
      buffer.setInt32(used + 4 * i, mm, _le);
      updateBounds(i, mm / 1000);
      final channel = (sample >> (16 - 8 * i)) & 255;
      buffer.setUint16(used + 20 + 2 * i, channel * 257, _le);
    }
    buffer.setUint8(used + 14, 9); // First of one return.
    used += _stride;
    count++;
    if (used == buffer.lengthInBytes) {
      file.writeFromSync(buffer.buffer.asUint8List());
      used = 0;
    }
  }

  @override
  void finish() {
    file.writeFromSync(buffer.buffer.asUint8List(), 0, used);
    final now = DateTime.now().toUtc();
    final day = now.difference(DateTime.utc(now.year)).inDays + 1;
    final header = ByteData(_headerSize)
      ..setUint8(24, 1)
      ..setUint8(25, 2)
      ..setUint16(90, day, _le)
      ..setUint16(92, now.year, _le)
      ..setUint16(94, _headerSize, _le)
      ..setUint32(96, _headerSize, _le)
      ..setUint8(104, 2)
      ..setUint16(105, _stride, _le)
      ..setUint32(107, count, _le)
      ..setUint32(111, count, _le);
    for (int i = 0; i < 3; i++) {
      header.setFloat64(131 + 8 * i, .001, _le);
      header.setFloat64(179 + 16 * i, high[i], _le);
      header.setFloat64(187 + 16 * i, low[i], _le);
    }
    final bytes = header.buffer.asUint8List()
      ..setAll(0, 'LASF'.codeUnits)
      ..setAll(26, 'LidarScan LiDAR'.codeUnits)
      ..setAll(58, 'LidarScan'.codeUnits);
    file.setPositionSync(0);
    file.writeFromSync(bytes);
  }
}

// E57 stores 1020 logical bytes per page followed by a big-endian CRC-32C.
class _Pages {
  _Pages(this.file);
  final RandomAccessFile file;
  final page = Uint8List(1024);
  final first = Uint8List(1024);
  final _batch = Uint8List(64 * 1024); // One write per 64 pages.
  int _batched = 0;
  int length = 0;
  int get physicalOffset => length + 4 * (length ~/ 1020);

  static final _table = List.generate(256, (crc) {
    for (int i = 0; i < 8; i++) {
      crc = (crc >> 1) ^ (crc.isOdd ? 0x82f63b78 : 0);
    }
    return crc;
  });

  void writePage(Uint8List bytes) {
    int crc = 0xffffffff;
    for (int i = 0; i < 1020; i++) {
      crc = _table[(crc ^ bytes[i]) & 255] ^ (crc >> 8);
    }
    ByteData.sublistView(bytes).setUint32(1020, crc ^ 0xffffffff);
    _batch.setAll(_batched, bytes);
    _batched += bytes.length;
    if (_batched == _batch.length) flush();
  }

  void flush() {
    file.writeFromSync(_batch, 0, _batched);
    _batched = 0;
  }

  void append(List<int> data) {
    int start = 0;
    while (start < data.length) {
      final offset = length % 1020;
      final size = min(1020 - offset, data.length - start);
      page.setRange(offset, offset + size, data, start);
      length += size;
      start += size;
      if (length % 1020 == 0) {
        if (length == 1020) first.setAll(0, page);
        writePage(page);
      }
    }
  }
}

// E57 ScaledInteger stores an unsigned distance from the axis minimum.
// Use a one-bit stream even on constant axes for reader interoperability.
class _Axis {
  _Axis(this.origin, int end) : span = max(1, end - origin);
  final int origin, span;
  int get bits => span.bitLength;

  String prototype(String name) =>
      '<$name type="ScaledInteger" minimum="0" maximum="$span" '
      'scale="0.001" offset="${origin / 1000}">0</$name>';
}

// Each full packet contains a multiple of eight points so no partial bits
// carry over to the next packet. Only the last packet needs stream padding.
class _E57 extends _Writer {
  _E57(super.file) : pages = _Pages(file) {
    pages.append(Uint8List(80)); // File and compressed vector headers.
  }
  final _Pages pages;
  static const _capacity = 4096;
  final positions = ByteData(12 * _capacity);
  final colors = Uint8List(3 * _capacity);
  List<_Axis>? axes;
  int measured = 0;
  int used = 0;

  // The field widths apply to the entire scan. Make a streaming bounds pass
  // before encoding so memory use stays independent of the point count.
  void measure(File source, void Function(int) progress) {
    readScan(source, (x, y, z, _) {
      updateBounds(0, x);
      updateBounds(1, y);
      updateBounds(2, z);
      measured++;
    }, onProgress: progress);
    if (measured == 0) {
      throw const FormatException('No usable depth points in this recording.');
    }
    axes = List.generate(3, (i) {
      final first = (low[i] * 1000).round(), last = (high[i] * 1000).round();
      low[i] = first / 1000;
      high[i] = last / 1000;
      return _Axis(first, last);
    });
  }

  @override
  void add(double x, double y, double z, int sample) {
    for (int i = 0; i < 3; i++) {
      final offset = i * _capacity + used;
      final value = i == 0
          ? x
          : i == 1
          ? y
          : z;
      final axis = axes?[i];
      if (axis == null) {
        positions.setFloat32(offset * 4, value, _le);
        updateBounds(i, positions.getFloat32(offset * 4, _le));
      } else {
        final delta = (value * 1000).round() - axis.origin;
        if (delta < 0 || delta > axis.span) throw _changed;
        positions.setUint32(offset * 4, delta, _le);
      }
      colors[offset] = sample >> (16 - 8 * i);
    }
    count++;
    if (++used == _capacity) flush();
  }

  static const _changed = FormatException(
    'Recording changed during export. Try again.',
  );

  int streamSize(int axis) => (used * (axes?[axis].bits ?? 32) + 7) ~/ 8;

  void writeAxis(Uint8List bytes, int start, int i) {
    final axis = axes?[i];
    final base = i * _capacity * 4;
    if (axis == null) {
      bytes.setRange(
        start,
        start + used * 4,
        positions.buffer.asUint8List(),
        base,
      );
      return;
    }
    // Pack the least significant bits first, as required by E57.
    int buffer = 0, pending = 0;
    for (int j = 0; j < used; j++) {
      buffer |= positions.getUint32(base + j * 4, _le) << pending;
      pending += axis.bits;
      while (pending >= 8) {
        bytes[start++] = buffer & 255;
        buffer >>= 8;
        pending -= 8;
      }
    }
    if (pending > 0) bytes[start] = buffer;
  }

  void flush() {
    if (used == 0) return;
    final colorStart = 18 + streamSize(0) + streamSize(1) + streamSize(2);
    final length = (colorStart + used * 3 + 3) & ~3;
    final packet = ByteData(length)
      ..setUint8(0, 1)
      ..setUint16(2, length - 1, _le)
      ..setUint16(4, 6, _le);
    final bytes = packet.buffer.asUint8List();
    int xyz = 18;
    for (int i = 0; i < 3; i++) {
      packet.setUint16(6 + 2 * i, streamSize(i), _le);
      packet.setUint16(12 + 2 * i, used, _le);
      writeAxis(bytes, xyz, i);
      xyz += streamSize(i);
      final rgb = colorStart + i * used;
      bytes.setRange(rgb, rgb + used, colors, i * _capacity);
    }
    pages.append(bytes);
    used = 0;
  }

  @override
  void finish() {
    if (axes != null && measured != count) throw _changed;
    flush();
    final indexOffset = pages.physicalOffset;
    final index = ByteData(32)
      ..setUint16(2, 31, _le)
      ..setUint16(4, 1, _le)
      ..setUint64(24, 80, _le); // Record zero starts at byte 80.
    pages.append(index.buffer.asUint8List());
    final sectionLength = pages.length - 48;
    final xmlOffset = pages.physicalOffset;
    final xml = metadata().replaceAll(RegExp(r'\n +'), '\n').codeUnits;
    pages.append(xml);
    pages.append(Uint8List((1020 - pages.length % 1020) % 1020));

    // Rewrite the first page now that point count and offsets are known.
    pages.first.setAll(0, 'ASTM-E57'.codeUnits);
    ByteData.sublistView(pages.first)
      ..setUint32(8, 1, _le)
      ..setUint64(16, pages.physicalOffset, _le)
      ..setUint64(24, xmlOffset, _le)
      ..setUint64(32, xml.length, _le)
      ..setUint64(40, 1024, _le)
      ..setUint8(48, 1)
      ..setUint64(56, sectionLength, _le)
      ..setUint64(64, 80, _le)
      ..setUint64(72, indexOffset, _le);
    pages.flush();
    file.setPositionSync(0);
    pages.writePage(pages.first);
    pages.flush();
  }

  String metadata() {
    const channels = ['Red', 'Green', 'Blue'];
    final bounds = StringBuffer(),
        limits = StringBuffer(),
        coordinates = StringBuffer();
    for (int i = 0; i < 3; i++) {
      final axis = 'xyz'[i], color = 'color${channels[i]}';
      final name = 'cartesian${'XYZ'[i]}';
      coordinates.write(
        axes?[i].prototype(name) ?? '<$name type="Float" precision="single"/>',
      );
      bounds.write(
        '<${axis}Minimum type="Float">${low[i]}</${axis}Minimum>'
        '<${axis}Maximum type="Float">${high[i]}</${axis}Maximum>',
      );
      limits.write(
        '<${color}Minimum type="Integer">0</${color}Minimum>'
        '<${color}Maximum type="Integer">255</${color}Maximum>',
      );
    }
    return '''<?xml version="1.0" encoding="UTF-8"?>
<e57Root type="Structure" xmlns="http://www.astm.org/COMMIT/E57/2010-e57-v1.0">
  <formatName type="String">ASTM E57 3D Imaging Data File</formatName>
  <guid type="String">${_guid()}</guid>
  <versionMajor type="Integer">1</versionMajor>
  <versionMinor type="Integer">0</versionMinor>
  <data3D type="Vector" allowHeterogeneousChildren="1">
    <vectorChild type="Structure">
      <guid type="String">${_guid()}</guid>
      <name type="String">LidarScan</name>
      <cartesianBounds type="Structure">$bounds</cartesianBounds>
      <colorLimits type="Structure">$limits</colorLimits>
      <points type="CompressedVector" fileOffset="48" recordCount="$count">
        <prototype type="Structure">
          $coordinates
          <colorRed type="Integer" minimum="0" maximum="255"/>
          <colorGreen type="Integer" minimum="0" maximum="255"/>
          <colorBlue type="Integer" minimum="0" maximum="255"/>
        </prototype>
        <codecs type="Vector" allowHeterogeneousChildren="1"/>
      </points>
    </vectorChild>
  </data3D>
</e57Root>
''';
  }
}

String _guid() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = 0x40 | (bytes[6] & 15);
  bytes[8] = 0x80 | (bytes[8] & 63);
  final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '{${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}}';
}
