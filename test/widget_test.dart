import 'dart:typed_data';
import 'package:arhscan/cloud.dart';
import 'package:arhscan/capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
