import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:arhscan/cloud.dart';
import 'package:arhscan/capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Point renderer preserves full RGB and draws near surfaces last',
    (tester) async {
      final bytes = Uint8List(32);
      final fields = ByteData.sublistView(bytes);
      fields.setFloat32(4, -.25, Endian.little);
      fields.setFloat32(20, .25, Endian.little);
      bytes.setRange(12, 15, [186, 177, 163]);
      bytes.setRange(28, 31, [151, 175, 171]);
      final cloud = Cloud({
        'points': 2,
        'frames': 1,
        'low': [0.0, -.25, 0.0],
        'high': [0.0, .25, 0.0],
        'partial': false,
      }, bytes);
      expect(cloud.rgb.first.toUnsigned(32), 0xffbab1a3);
      final pixels = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        cloud.renderer.draw(
          canvas,
          const Size(10, 10),
          cloud,
          cloud.rgb,
          0,
          0,
          1000,
          5,
          5,
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(10, 10);
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        picture.dispose();
        image.dispose();
        return data!.getUint32((5 * 10 + 5) * 4);
      });
      expect(pixels, 0xbab1a3ff);
    },
  );
  testWidgets('Viewer modes and scaling are accessible', (tester) async {
    final cloud = Cloud({
      'points': 1,
      'frames': 1,
      'low': [0.0, 0.0, 0.0],
      'high': [1.0, 1.0, 1.0],
      'partial': false,
    }, Uint8List(16));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Viewer(cloud))));
    for (final action in [
      'Top view',
      'Color by height',
      'Zoom in',
      'Fit cloud',
      'Orbit view',
    ]) {
      await tester.tap(find.byTooltip(action));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });
  test('Capture surface is constructible', () {
    expect(const Capture(), isA<StatefulWidget>());
  });
}
