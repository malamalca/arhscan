import 'dart:io';
import 'dart:typed_data';

import 'package:arhscan/scan_export.dart';
import 'package:arhscan/scan_preview.dart';
import 'package:arhscan/scan_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scan_fixture.dart';

Uint8List glassScan(List<List<double>> panes) {
  const le = Endian.little;
  final table = ByteData(8 + 128 * 24)..setUint32(4, panes.length, le);
  for (int i = 0; i < panes.length; i++) {
    for (int j = 0; j < 6; j++) {
      table.setFloat32(8 + 24 * i + 4 * j, panes[i][j], le);
    }
  }
  final bytes = table.buffer.asUint8List();
  int a = 1, b = 0;
  for (final byte in bytes.skip(4)) {
    a = (a + byte) % 65521;
    b = (b + a) % 65521;
  }
  table.setUint32(0, b << 16 | a, le);
  return Uint8List.fromList([
    ...'ARHSCAN3'.codeUnits,
    ...bytes,
    ...compressedScan.skip(8),
    ...compressedScan.skip(8),
  ]);
}

void main() {
  late File file;
  setUp(() {
    final dir = Directory.systemTemp.createTempSync('glass');
    addTearDown(() => dir.deleteSync(recursive: true));
    file = File('${dir.path}/glass.arhscan');
  });

  // The two rays go from (1,2,3) to (-1,2,4) and (-1,1,3) in ARKit axes.
  test('A finite pane filters all frames, previews and exports', () {
    file.writeAsBytesSync(
      glassScan([
        [0, 3.25, 0, 3.75, 1.8, 2.2],
      ]),
    );
    expect(countFrames(file), 2);
    final points = <List<double>>[];
    final scan = readScan(file, (x, y, z, _) => points.add([x, y, z]));
    expect(scan, (frames: 2, partial: false));
    expect(points, [
      [-1, -3, 1],
      [-1, -3, 1],
    ]);
    expect(readPreview(file).count, 1);
    final las = File('${file.path}.las');
    expect(exportCloud(file, las, ExportFormat.las), isFalse);
    expect(
      ByteData.sublistView(las.readAsBytesSync()).getUint32(107, Endian.little),
      2,
    );
  });

  test('Retain frame returns, foreground, parallel rays and short panes', () {
    file.writeAsBytesSync(
      glassScan([
        [-.98, 1, -.98, 5, 0, 3],
        [-2, 1, -2, 5, 0, 3],
        [0, 1, 0, 5, 2.2, 3],
        [-1, 4.5, 1, 4.5, 0, 3],
      ]),
    );
    int kept = 0;
    readScan(file, (_, _, _, _) => kept++);
    expect(kept, 4);
    file.writeAsBytesSync(glassScan([]));
    expect(readPreview(file).count, 2);
  });

  test('Measure the tolerance straight out from the pane', () {
    // The first ray ends at Z = 4. A pane just before that is met obliquely:
    // the sample is twice as far behind it in camera depth as straight out.
    int kept(double behind) {
      file.writeAsBytesSync(
        glassScan([
          [-2, 4 - behind, 1, 4 - behind, 0, 3],
        ]),
      );
      int count = 0;
      readScan(file, (_, _, _, _) => count++);
      return count;
    }

    expect(kept(.02), 4);
    expect(kept(.04), 2);
  });

  test('Reject broken boundaries before emitting points', () {
    final corrupt = glassScan([])..[20] = 1;
    for (final bytes in [
      corrupt,
      corrupt.sublist(0, 30),
      glassScan([
        [0, 3, 0, 3, 0, 2],
      ]),
    ]) {
      file.writeAsBytesSync(bytes);
      expect(
        () => readScan(file, (_, _, _, _) => fail('unfiltered')),
        throwsFormatException,
      );
    }
  });
}
