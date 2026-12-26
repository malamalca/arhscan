// Draft App Store screenshots from the real app screens, without a device.
//   flutter test tool/store_screenshots_test.dart --dart-define=SCAN=path/to.arhscan
// Text uses Roboto instead of San Francisco. The camera screen needs an iPhone.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:arhscan/cloud.dart';
import 'package:arhscan/main.dart';
import 'package:arhscan/scan_home.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const scanPath = String.fromEnvironment(
  'SCAN',
  defaultValue: 'scratch/viewer-demo.arhscan',
);
const output = 'appstore/screenshots/draft/en-US';
// Pixel sizes at 3x: 6.3-inch (required) and 6.9-inch.
const sizes = {'6.3': Size(1206, 2622), '6.9': Size(1320, 2868)};

// App Store Connect rejects images with an alpha channel, so write RGB.
Uint8List encodePng(Uint8List rgba, int width, int height) {
  final rows = Uint8List(height * (width * 3 + 1));
  int to = 0;
  for (int y = 0; y < height; y++) {
    to++; // Filter type 0
    for (int from = y * width * 4; from < (y + 1) * width * 4; from += 4) {
      rows[to++] = rgba[from];
      rows[to++] = rgba[from + 1];
      rows[to++] = rgba[from + 2];
    }
  }
  final png = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  void chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    int crc = 0xffffffff;
    for (final byte in body) {
      crc ^= byte;
      for (int k = 0; k < 8; k++) {
        crc = crc.isOdd ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
      }
    }
    final frame = ByteData(8)
      ..setUint32(0, data.length)
      ..setUint32(4, crc ^ 0xffffffff);
    png
      ..add(frame.buffer.asUint8List(0, 4))
      ..add(body)
      ..add(frame.buffer.asUint8List(4, 4));
  }

  final header = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8)
    ..setUint8(9, 2);
  chunk('IHDR', header.buffer.asUint8List());
  chunk('IDAT', zlib.encode(rows));
  chunk('IEND', const []);
  return png.toBytes();
}

Future<void> loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT']!;
  final fonts = '$root/bin/cache/artifacts/material_fonts';
  Future<ByteData> font(String name) async =>
      ByteData.sublistView(File('$fonts/$name').readAsBytesSync());
  for (final family in [
    'Roboto',
    'CupertinoSystemText',
    'CupertinoSystemDisplay',
  ]) {
    final loader = FontLoader(family);
    for (final weight in ['Regular', 'Medium', 'Bold']) {
      loader.addFont(font('Roboto-$weight.ttf'));
    }
    await loader.load();
  }
  await (FontLoader(
    'MaterialIcons',
  )..addFont(font('MaterialIcons-Regular.otf'))).load();
}

void main() {
  setUpAll(loadFonts);

  for (final MapEntry(key: label, value: size) in sizes.entries) {
    testWidgets('$label-inch screenshots', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 3;
      tester.view.padding = const FakeViewPadding(top: 186, bottom: 102);
      addTearDown(tester.view.reset);
      const library = MethodChannel('arhscan/library');
      final scan = File(scanPath).absolute;
      Map entry(String name, int bytes, DateTime time) => {
        'name': name,
        'bytes': bytes,
        'modified': time.millisecondsSinceEpoch,
      };
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        library,
        (call) async => call.method == 'list'
            ? [
                entry(
                  'Demo room.arhscan',
                  scan.lengthSync(),
                  DateTime(2026, 12, 26, 9, 41),
                ),
              ]
            : scan.path,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(library, null));

      final key = GlobalKey();
      await tester.pumpWidget(
        Builder(
          builder: (context) {
            // LidarScan selects the Windows studio here, so reuse only its theme.
            final app = const LidarScan().build(context) as MaterialApp;
            return RepaintBoundary(
              key: key,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                // Unnamed fonts use the system font on iOS, but blocks in tests.
                theme: app.theme!.copyWith(
                  filledButtonTheme: FilledButtonThemeData(
                    style: app.theme!.filledButtonTheme.style!.copyWith(
                      textStyle: const WidgetStatePropertyAll(
                        TextStyle(
                          fontFamily: 'Roboto',
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
                home: const ScanHome(),
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      int index = 0;
      Future<void> save(String name) async {
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 3);
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawStraightRgba,
          );
          final file = File('$output/$label-${++index}-$name.png');
          file.parent.createSync(recursive: true);
          file.writeAsBytesSync(
            encodePng(data!.buffer.asUint8List(), image.width, image.height),
          );
          image.dispose();
        });
      }

      await save('home');
      await tester.tap(find.text('Saved Scans'));
      await tester.pumpAndSettle();
      await save('saved');
      await tester.tap(find.text('Demo room.arhscan'));
      await tester.pump();
      // The recording is decoded in a real isolate.
      for (int i = 0; i < 150 && find.byType(Viewer).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      await save('viewer');
      await tester.tap(find.text('Height'));
      await tester.pumpAndSettle();
      await save('height');
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
