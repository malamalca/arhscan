import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arhscan/scan_export.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scan_fixture.dart';

void main() {
  const le = Endian.little;
  late File source;
  late Directory temp;
  setUp(() {
    temp = Directory.systemTemp.createTempSync('arhscan');
    addTearDown(() => temp.deleteSync(recursive: true));
    source = File('${temp.path}/sample.arhscan')
      ..writeAsBytesSync(compressedScan);
  });

  test('LAS 1.2 stores millimeter coordinates, bounds and full RGB', () {
    final file = File('${temp.path}/sample.las');
    expect(exportCloud(source, file, ExportFormat.las), isFalse);
    final data = ByteData.sublistView(file.readAsBytesSync());
    expect(data.lengthInBytes, 227 + 2 * 26);
    expect(data.getUint32(96, le), 227);
    expect(data.getUint8(104), 2);
    expect(data.getUint16(105, le), 26);
    expect(data.getUint32(107, le), 2);
    expect(List.generate(6, (i) => data.getFloat64(179 + 8 * i, le)), [
      -1,
      -1,
      -3,
      -4,
      2,
      1,
    ]);
    expect(List.generate(3, (i) => data.getInt32(227 + 4 * i, le)), [
      -1000,
      -4000,
      2000,
    ]);
    expect(List.generate(3, (i) => data.getUint16(247 + 2 * i, le)), [
      0xbaba,
      0xb1b1,
      0xa3a3,
    ]);
  });

  test(
    'E57 preserves repeated points and colors across packets and checksums every page',
    () {
      final frame = compressedScan.sublist(8);
      source.writeAsBytesSync([
        ...compressedScan,
        for (int i = 0; i < 2048; i++) ...frame,
        ...frame.take(12),
      ]);
      final file = File('${temp.path}/sample.e57');
      expect(exportCloud(source, file, ExportFormat.e57), isTrue);
      final bytes = file.readAsBytesSync();
      final header = ByteData.sublistView(bytes);
      expect(header.getUint64(16, le), bytes.length);
      expect(header.getUint64(40, le), 1024);
      final logical = BytesBuilder();
      for (int page = 0; page < bytes.length; page += 1024) {
        final payload = bytes.sublist(page, page + 1020);
        logical.add(payload);
        var crc = 0xffffffff;
        for (final byte in payload) {
          crc ^= byte;
          for (int bit = 0; bit < 8; bit++) {
            crc = (crc >> 1) ^ (crc.isOdd ? 0x82f63b78 : 0);
          }
        }
        expect(header.getUint32(page + 1020), crc ^ 0xffffffff);
      }
      final data = logical.takeBytes();
      final fields = ByteData.sublistView(data);
      final second = 80 + fields.getUint16(82, le) + 1;
      expect(fields.getUint16(second + 6, le), 8);
      expect(fields.getFloat32(second + 18, le), -1);
      expect(fields.getFloat32(second + 26, le), -4);
      expect(data.sublist(second + 42, second + 48), [
        186,
        151,
        177,
        175,
        163,
        171,
      ]);
      final offset = header.getUint64(24, le);
      final start = offset - 4 * (offset ~/ 1024);
      final xml = utf8.decode(
        data.sublist(start, start + header.getUint64(32, le)),
      );
      expect(xml, contains('recordCount="4098"'));
    },
  );

  test(
    'Export cannot overwrite the source or silently accept corrupt data',
    () {
      expect(
        () => exportCloud(source, source, ExportFormat.las),
        throwsA(isA<FileSystemException>()),
      );
      expect(source.readAsBytesSync(), compressedScan);
      source.writeAsBytesSync(compressedScan.toList()..[108] ^= 1);
      expect(
        () =>
            exportCloud(source, File('${temp.path}/bad.e57'), ExportFormat.e57),
        throwsFormatException,
      );
    },
  );
}
