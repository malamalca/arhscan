import 'dart:io';
import 'dart:typed_data';
import 'package:arhscan/alignment.dart';
import 'package:arhscan/cloud.dart';
import 'package:arhscan/desktop_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const total = 260001;
  const info = {
    'points': total,
    'frames': 35,
    'low': [-130000.0, 0.0, 0.0],
    'high': [130000.0, 0.0, 0.0],
    'partial': false,
  };

  test(
    'Preview budgets preserve coordinates, RGB, scan IDs and clipping',
    () async {
      final folder = Directory.systemTemp.createTempSync();
      addTearDown(() => folder.deleteSync(recursive: true));
      final points = ByteData(total * 16);
      final ids = ByteData(total * 2);
      for (int i = 0; i < total; i++) {
        points.setFloat32(i * 16, i - 130000.0, Endian.little);
        points.setUint8(i * 16 + 12, i % 256);
        ids.setUint16(i * 2, i % 3, Endian.little);
      }
      void write(String name, ByteData data, int length) => File.fromUri(
        folder.uri.resolve(name),
      ).writeAsBytesSync(data.buffer.asUint8List(0, length));
      write('preview.bin', points, defaultPreviewPoints * 16);
      write('sources.bin', ids, defaultPreviewPoints * 2);
      final small = await loadDesktopPreview(
        folder,
        info,
        defaultPreviewPoints,
        tagged: true,
      );
      expect(small.rgb.length, 80000);
      final clip = ClipBox(small).change(0, const RangeValues(0, 130000));
      expect(clip.count, 0);

      write('points.bin', points, total * 16);
      write('point-sources.bin', ids, total * 2);
      final medium = await loadDesktopPreview(
        folder,
        info,
        250000,
        tagged: true,
      );
      expect(medium.count, total);
      expect(medium.rgb.length, 250000);
      expect(medium.xyz.first, -130000);
      expect(medium.xyz[medium.xyz.length - 3], greaterThanOrEqualTo(129999));
      for (int i = 1; i < medium.rgb.length; i += 997) {
        final index = medium.xyz[i * 3].toInt() + 130000;
        expect(medium.rgb[i] >> 16 & 255, index % 256);
        expect(
          medium.byScan![i].toUnsigned(32),
          scanColor(index % 3).toARGB32(),
        );
      }
      final all = await loadDesktopPreview(folder, info, 0, tagged: true);
      expect(all.rgb.length, total);
      expect(clip.rebase(all).count, 130001);
      expect(previewSize(total, 1000000), total);
      expect(previewSize(2000000, 1000000), 1000000);
      write('point-sources.bin', ids, 4);
      await expectLater(
        loadDesktopPreview(folder, info, 0, tagged: true),
        throwsFormatException,
      );
    },
  );

  testWidgets('Dense clouds return to full detail after moving', (
    tester,
  ) async {
    final cloud = Cloud(info, Uint8List(total * 16));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Viewer(cloud))));
    Projection projection() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<Projection>()
        .single;
    expect(projection().navigating, false);
    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pump();
    expect(projection().navigating, true);
    await tester.pump(const Duration(milliseconds: 200));
    expect(projection().navigating, false);
  });
}
