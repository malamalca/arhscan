import 'dart:typed_data';

import 'package:arhscan/alignment.dart';
import 'package:arhscan/cloud.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Select unique scans, change the anchor and require markers', (
    tester,
  ) async {
    ScanSet? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                selection = await showDialog<ScanSet>(
                  context: context,
                  builder: (_) => AlignDialog(
                    initial: (files: ['a.arhscan'], requireMarkers: false),
                    pick: () async => ['A.arhscan', 'b.arhscan'],
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Open'));
    await tap(find.text('Add recordings'));
    expect(find.textContaining('Skipped'), findsOneWidget);
    await tap(find.byTooltip('Move up').last);
    await tap(find.byType(Checkbox));
    await tap(find.text('Align building'));
    expect(selection!.files, ['b.arhscan', 'a.arhscan']);
    expect(selection!.requireMarkers, isTrue);
  });

  testWidgets('Report shows offset and ICP overlap separately', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AlignmentReport({
          'settings': {'mm': 20},
          'seconds': 1.2,
          'scans': [
            {
              'file': 'A',
              'frames': 20,
              'bytes': 1000,
              'markers': [1],
              'loops': [
                {
                  'first': 3,
                  'second': 18,
                  'offsetMm': 85,
                  'method': 'ArUco 1',
                  'rmsMm': 2.1,
                  'overlap': null,
                },
              ],
            },
            {
              'file': 'B',
              'partial': true,
              'frames': 6,
              'bytes': 1000,
              'markers': [],
              'loops': [],
            },
          ],
          'links': [
            {
              'first': 1,
              'second': 2,
              'method': 'ICP',
              'rmsMm': 3.2,
              'overlap': 82,
            },
          ],
        }),
      ),
    );
    expect(find.textContaining('85 mm offset'), findsOneWidget);
    expect(find.textContaining('82% overlap'), findsOneWidget);
    expect(find.textContaining('No verified'), findsOneWidget);
    // Only the scan with skipped frames carries the warning.
    expect(find.textContaining('frames skipped'), findsOneWidget);
  });

  testWidgets(
    'Source coloring preserves RGB and measurement uses 3D distance',
    (tester) async {
      final bytes = Uint8List(32);
      final raw = ByteData.sublistView(bytes);
      raw.setFloat32(16, .6, Endian.little);
      raw.setFloat32(24, .8, Endian.little);
      final cloud = Cloud(
        {
          'points': 2,
          'frames': 5,
          'partial': false,
          'low': [0.0, 0.0, 0.0],
          'high': [.6, 0.0, .8],
        },
        bytes,
        sources: Uint8List.fromList([0, 0, 1, 0]),
      );
      expect(cloud.byScan![0], isNot(cloud.byScan![1]));
      expect(cloud.rgb[0], cloud.rgb[1]);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Viewer(cloud))));
      for (final label in ['Top view', 'Color by scan', 'Measure distance']) {
        await tester.tap(find.byTooltip(label));
        await tester.pumpAndSettle();
      }
      for (final x in [196.6, 603.4]) {
        await tester.tapAt(Offset(x, 308));
        await tester.pump();
      }
      expect(find.textContaining('1000 mm'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
