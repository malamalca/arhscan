import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:arhscan/scan_preview.dart';
import 'package:arhscan/scan_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scan_fixture.dart';

void main() {
  late File file;
  final pixels = base64Decode(
    'AAAAQAG6saMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEACl6+rAAAAAAAAAAAAAAAAAAAAAA==',
  );
  final v1 = [
    ...'ARHSCAN1'.codeUnits,
    ...compressedScan.sublist(8, 104),
    ...pixels,
  ];
  final raw = [
    ...compressedScan.take(104),
    64,
    0,
    0,
    0,
    ...compressedScan.sublist(108, 112),
    ...pixels,
  ];
  setUp(() {
    final temp = Directory.systemTemp.createTempSync('arhscan');
    file = File('${temp.path}/sample.arhscan');
    addTearDown(() => temp.deleteSync(recursive: true));
  });

  test(
    'Legacy, compact and raw v2 preserve pose, metric distances and RGB',
    () {
      for (final bytes in [v1, compressedScan, raw]) {
        file.writeAsBytesSync(bytes);
        final progress = <int>[];
        final cloud = readPreview(file, onProgress: progress.add);
        expect(progress, [100]);
        expect(cloud.partial, isFalse);
        expect(cloud.count, 2);
        expect(cloud.low, [-1, -4, 1]);
        expect(cloud.high, [-1, -3, 2]);
        expect(cloud.distance(0, 1), closeTo(sqrt(2), 1e-6));
        expect(cloud.rgb.map((v) => v.toUnsigned(32)), [
          0xffbab1a3,
          0xff97afab,
        ]);
        expect(file.readAsBytesSync(), bytes);
      }
    },
  );

  test(
    'Keep higher confidence colors and warn on a truncated trailing frame',
    () {
      final frame = v1.sublist(8);
      frame.setRange(100, 104, [2, 7, 8, 9]);
      file.writeAsBytesSync([...v1, ...frame, ...frame.take(100)]);
      final cloud = readPreview(file);
      expect(cloud.partial, isTrue);
      expect(cloud.frames, 2);
      expect(cloud.count, 2);
      expect(cloud.rgb.first.toUnsigned(32), 0xff070809);
    },
  );

  test(
    'Reject bad magic, invalid calibration, bad sizes, checksum and empty scans',
    () {
      for (final bytes in [
        [0, 1, 2],
        v1.sublist(0, 120),
        v1.toList()..fillRange(24, 28, 0),
        v1.toList()..fillRange(40, 104, 0),
        v1.toList()..fillRange(104, v1.length, 0),
        compressedScan.toList()..[104] = 65,
        compressedScan.toList()..[108] ^= 1,
        compressedScan.toList()..[112] = 255,
        compressedScan.toList()..[8] = 2,
      ]) {
        file.writeAsBytesSync(bytes);
        expect(() => readPreview(file), throwsFormatException);
      }
    },
  );

  test('Skip damaged frames, stop at a damaged header and always warn', () {
    final frame = v1.sublist(8);
    final block = compressedScan.sublist(8);
    final broken = block.toList()..[100] ^= 1; // Checksum of the pixels.
    file.writeAsBytesSync([...compressedScan, ...broken, ...block]);
    var cloud = readPreview(file);
    expect((cloud.frames, cloud.partial, cloud.count), (2, true, 2));

    file.writeAsBytesSync([...v1, ...frame.toList()..[0] = 0, ...frame]);
    cloud = readPreview(file);
    expect((cloud.frames, cloud.partial, cloud.count), (1, true, 2));
  });

  test('Long scans sample frames but report every frame and the end', () {
    final block = Uint8List.fromList(compressedScan.sublist(8));
    final bytes = BytesBuilder()..add(compressedScan);
    for (int i = 1; i < 2400; i++) {
      bytes.add(block);
    }
    ByteData.sublistView(block).setFloat32(80, 21, Endian.little);
    for (int i = 0; i < 4; i++) {
      bytes.add(block);
    }
    file.writeAsBytesSync(bytes.toBytes());
    expect(countFrames(file), 2404);
    final cloud = readPreview(file);
    expect((cloud.frames, cloud.partial), (2404, false));
    expect(cloud.high.first - cloud.low.first, 20);
    // A frame that is skipped must still be complete.
    file.writeAsBytesSync([...bytes.toBytes(), ...block.take(110)]);
    expect(countFrames(file), 2404);
    expect(readPreview(file).partial, isTrue);
  });

  test('Large scans retain late frames within the preview budget', () {
    final frame = ByteData(96 + 512 * 512 * 8);
    frame.buffer.asUint8List().setRange(0, 96, v1, 8);
    for (final offset in [0, 4]) {
      frame.setUint32(offset, 512, Endian.little);
      frame.setFloat32(offset + 16, 100, Endian.little);
    }
    for (int i = 96; i < frame.lengthInBytes; i += 8) {
      frame.setFloat32(i, 2, Endian.little);
      frame.setUint8(i + 4, 2);
    }
    file.writeAsBytesSync('ARHSCAN1'.codeUnits);
    for (final x in [0.0, 12.0]) {
      frame.setFloat32(80, x, Endian.little);
      file.writeAsBytesSync(frame.buffer.asUint8List(), mode: FileMode.append);
    }
    final cloud = readPreview(file);
    expect(cloud.count, inInclusiveRange(1, 80000));
    expect(cloud.frames, 2);
    expect(cloud.high.first - cloud.low.first, 12);
  });
}
