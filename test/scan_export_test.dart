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
      final progress = <int>[];
      expect(
        exportCloud(source, file, ExportFormat.e57, onProgress: progress.add),
        isTrue,
      );
      expect(progress, orderedEquals(progress.toList()..sort()));
      final full = File('${temp.path}/full.e57');
      expect(
        exportCloud(source, full, ExportFormat.e57, compressE57: false),
        isTrue,
      );
      expect(file.lengthSync(), lessThan(full.lengthSync() * .6));
      final fullData = ByteData.sublistView(full.readAsBytesSync());
      expect(fullData.getFloat32(98, le), -1);
      expect(fullData.getUint16(86, le), 4096 * 4);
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
      // X is constant. Y and Z span 1000 mm, requiring 10 bits per sample.
      expect(
        List.generate(3, (i) => fields.getUint16(second + 6 + 2 * i, le)),
        [1, 3, 3],
      );
      expect(data[second + 18], 0);
      expect(data.sublist(second + 19, second + 22), [0, 0xa0, 0x0f]);
      expect(data.sublist(second + 22, second + 25), [0xe8, 3, 0]);
      expect(data.sublist(second + 25, second + 31), [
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
      expect(
        xml,
        contains(
          'cartesianY type="ScaledInteger" minimum="0" maximum="1000" scale="0.001" offset="-4.0"',
        ),
      );
    },
  );

  test(
    'Compressed E57 rounds signed bounds and coordinates to millimeters',
    () {
      final scan = Uint8List.fromList(compressedScan);
      ByteData.sublistView(scan)
        ..setFloat32(88, 1.0006, le)
        ..setFloat32(92, 1.9994, le)
        ..setFloat32(96, 3.0004, le);
      source.writeAsBytesSync(scan);
      final file = File('${temp.path}/rounded.e57');
      final progress = <int>[];
      expect(
        exportCloud(source, file, ExportFormat.e57, onProgress: progress.add),
        isFalse,
      );
      expect(progress, [50, 100]);
      final text = latin1.decode(file.readAsBytesSync());
      expect(text, contains('<xMinimum type="Float">-0.999</xMinimum>'));
      expect(text, contains('<yMinimum type="Float">-4.0</yMinimum>'));
      expect(text, contains('<zMaximum type="Float">1.999</zMaximum>'));
      expect(text, contains('scale="0.001" offset="-0.999"'));
    },
  );

  test('Large exports checksum every batched page and match the estimate', () {
    final frame = compressedScan.sublist(8);
    source.writeAsBytesSync([
      ...compressedScan,
      for (int i = 1; i < 8000; i++) ...frame,
    ]);
    for (final (format, compress, tolerance) in [
      (ExportFormat.e57, false, .02),
      (ExportFormat.las, true, .02),
    ]) {
      final file = File('${temp.path}/large-$compress.${format.name}');
      exportCloud(source, file, format, compressE57: compress);
      final size = file.lengthSync();
      expect(
        estimateExport(source, format, compress: compress),
        closeTo(size, size * tolerance),
      );
      if (format == ExportFormat.las) continue;
      final bytes = file.readAsBytesSync();
      final data = ByteData.sublistView(bytes);
      expect(bytes.length, greaterThan(3 * 64 * 1024));
      expect(data.getUint64(16, le), bytes.length);
      for (int page = 0; page < bytes.length; page += 1024) {
        var crc = 0xffffffff;
        for (int i = 0; i < 1020; i++) {
          crc ^= bytes[page + i];
          for (int bit = 0; bit < 8; bit++) {
            crc = (crc >> 1) ^ (crc.isOdd ? 0x82f63b78 : 0);
          }
        }
        expect(data.getUint32(page + 1020), crc ^ 0xffffffff);
      }
    }
  });

  test('Export stops before writing if storage is too low', () {
    final file = File('${temp.path}/low.las');
    expect(
      () =>
          exportCloud(source, file, ExportFormat.las, freeBytes: 50 * 1000000),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          allOf(contains('LAS'), contains('50 MB is free')),
        ),
      ),
    );
    expect(file.existsSync(), isFalse);
    exportCloud(source, file, ExportFormat.las, freeBytes: 200 * 1000000);
    expect(file.existsSync(), isTrue);
  });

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
