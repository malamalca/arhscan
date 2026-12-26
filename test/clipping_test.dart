import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:arhscan/clip_panel.dart';
import 'package:arhscan/cloud.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Cloud fixture() {
  final data = ByteData(4 * 16);
  const points = [
    [5.0, -4.0, 1.0],
    [5.0, -2.0, 1.0],
    [6.0, -3.0, 2.0],
    [4.0, -3.0, 0.0],
  ];
  for (int i = 0; i < points.length; i++) {
    for (int j = 0; j < 3; j++) {
      data.setFloat32(i * 16 + j * 4, points[i][j], Endian.little);
    }
    data.setUint8(i * 16 + 12 + i % 3, 255);
  }
  return Cloud({
    'points': 80001,
    'frames': 2,
    'low': [4.0, -4.0, 0.0],
    'high': [6.0, -2.0, 2.0],
    'partial': false,
  }, data.buffer.asUint8List());
}

void main() {
  test('Clipping combines inclusive world bounds on all three axes', () {
    final full = ClipBox(fixture());
    expect(full.count, 4);
    expect(full.mask, isNull);
    final x = full.change(0, const RangeValues(5, 6));
    final y = x.change(1, const RangeValues(-3, -2));
    final z = y.change(2, const RangeValues(0, 1));
    expect(x.count, 3);
    expect(y.count, 2);
    expect(z.count, 1);
    expect(z.mask, [0, 1, 0, 0]);
    expect(z.exportArgument, '--clip=5.0,6.0,-3.0,-2.0,0.0,1.0');
    expect(z.rebase(fixture()).mask, z.mask);
    expect(z.change(2, const RangeValues(.1, .2)).count, 0);
    expect(full.count, 4);
  });

  testWidgets('A clipped foreground point cannot render or be picked', (
    tester,
  ) async {
    final cloud = fixture();
    final box = ClipBox(cloud).change(1, const RangeValues(-3, -2));
    final projection = Projection(
      cloud,
      0,
      0,
      1,
      false,
      Offset.zero,
      clip: box,
    );
    expect(projection.nearest(const Size(200, 200), const Offset(100, 108)), 1);
    final pixel = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      cloud.renderer.draw(
        Canvas(recorder),
        const Size(10, 10),
        cloud,
        cloud.rgb,
        0,
        0,
        100,
        5,
        5,
        mask: box.mask,
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(10, 10);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      picture.dispose();
      return data!.getUint32(55 * 4);
    });
    expect(pixel, 0x00ff00ff);
  });

  testWidgets('Move a slice, enter coordinates, stack axes and reset', (
    tester,
  ) async {
    var box = ClipBox(fixture());
    var axis = 2;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => Row(
              children: [
                Expanded(
                  child: Viewer(box.cloud, clip: box, guideAxis: axis),
                ),
                SizedBox(
                  width: 280,
                  child: ClipPanel(
                    box: box,
                    axis: axis,
                    onAxis: (i) => update(() => axis = i),
                    onChanged: (v) => update(() => box = v),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('100 mm slice'));
    await tester.pumpAndSettle();
    expect(box.count, 2);
    await tester.drag(find.byType(Slider), const Offset(44, 0));
    await tester.pumpAndSettle();
    expect(box.ranges[2].start, greaterThan(1));
    expect(box.ranges[2].end - box.ranges[2].start, closeTo(.1, .00001));
    expect(find.textContaining('No preview points'), findsOneWidget);
    await tester.tap(find.text('X'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '5,25');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(box.ranges[0].start, 5.25);
    await tester.tap(find.text('Reset X'));
    await tester.pumpAndSettle();
    expect(box.active, isTrue);
    await tester.tap(find.text('Reset all'));
    await tester.pumpAndSettle();
    expect(box.active, isFalse);
    for (final name in ['Front view', 'Side view', 'Top view']) {
      await tester.tap(find.byTooltip(name));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });
}
