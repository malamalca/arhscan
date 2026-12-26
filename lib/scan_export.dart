import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'scan_reader.dart';

enum ExportFormat { e57, las, arhscan }

const _le = Endian.little;

/// Run in a worker isolate, writing only to a new temporary file.
bool exportCloud(
  File source,
  File destination,
  ExportFormat format, {
  void Function(int)? onProgress,
}) {
  if (format == ExportFormat.arhscan) {
    throw ArgumentError('Share the original recording directly.');
  }
  destination.createSync(exclusive: true);
  final file = destination.openSync(mode: FileMode.write);
  try {
    final _Writer writer = format == ExportFormat.las ? _Las(file) : _E57(file);
    final scan = readScan(source, writer.add, onProgress: onProgress);
    if (writer.count == 0) {
      throw const FormatException('No usable depth points in this recording.');
    }
    writer.finish();
    return scan.partial;
  } finally {
    file.closeSync();
  }
}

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
      ..setAll(26, 'Arhscan LiDAR'.codeUnits)
      ..setAll(58, 'Arhscan'.codeUnits);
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
    file.writeFromSync(bytes);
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

// One unstructured scan, with six byte-aligned streams per data packet.
class _E57 extends _Writer {
  _E57(super.file) : pages = _Pages(file) {
    pages.append(Uint8List(80)); // File and compressed vector headers.
  }
  final _Pages pages;
  static const _capacity = 4096;
  final positions = ByteData(12 * _capacity);
  final colors = Uint8List(3 * _capacity);
  int used = 0;

  @override
  void add(double x, double y, double z, int sample) {
    for (int i = 0; i < 3; i++) {
      final offset = i * _capacity + used;
      positions.setFloat32(
        offset * 4,
        i == 0
            ? x
            : i == 1
            ? y
            : z,
        _le,
      );
      updateBounds(i, positions.getFloat32(offset * 4, _le));
      colors[offset] = sample >> (16 - 8 * i);
    }
    count++;
    if (++used == _capacity) flush();
  }

  void flush() {
    if (used == 0) return;
    final length = (18 + used * 15 + 3) & ~3;
    final packet = ByteData(length)
      ..setUint8(0, 1)
      ..setUint16(2, length - 1, _le)
      ..setUint16(4, 6, _le);
    final bytes = packet.buffer.asUint8List();
    for (int i = 0; i < 3; i++) {
      packet.setUint16(6 + 2 * i, used * 4, _le);
      packet.setUint16(12 + 2 * i, used, _le);
      final xyz = 18 + i * used * 4;
      final rgb = 18 + (12 + i) * used;
      bytes.setRange(
        xyz,
        xyz + used * 4,
        positions.buffer.asUint8List(),
        i * _capacity * 4,
      );
      bytes.setRange(rgb, rgb + used, colors, i * _capacity);
    }
    pages.append(bytes);
    used = 0;
  }

  @override
  void finish() {
    flush();
    final indexOffset = pages.physicalOffset;
    final index = ByteData(32)
      ..setUint16(2, 31, _le)
      ..setUint16(4, 1, _le)
      ..setUint64(24, 80, _le); // Record zero starts at byte 80.
    pages.append(index.buffer.asUint8List());
    final sectionLength = pages.length - 48;
    final xmlOffset = pages.physicalOffset;
    final xml = metadata().codeUnits;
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
    file.setPositionSync(0);
    pages.writePage(pages.first);
  }

  String metadata() {
    const channels = ['Red', 'Green', 'Blue'];
    final bounds = StringBuffer(), limits = StringBuffer();
    for (int i = 0; i < 3; i++) {
      final axis = 'xyz'[i], color = 'color${channels[i]}';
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
      <name type="String">Arhscan</name>
      <cartesianBounds type="Structure">$bounds</cartesianBounds>
      <colorLimits type="Structure">$limits</colorLimits>
      <points type="CompressedVector" fileOffset="48" recordCount="$count">
        <prototype type="Structure">
          <cartesianX type="Float" precision="single"/>
          <cartesianY type="Float" precision="single"/>
          <cartesianZ type="Float" precision="single"/>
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
