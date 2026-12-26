import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arhscan/about.dart';
import 'package:arhscan/scan_home.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Reads width, height and color type from a PNG header.
(int, int, int) png(String path) {
  final data = ByteData.sublistView(File(path).readAsBytesSync(), 0, 26);
  return (data.getUint32(16), data.getUint32(20), data.getUint8(25));
}

void main() {
  const icons = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';

  test('Every app icon has its declared size and no alpha channel', () {
    final images =
        (jsonDecode(File('$icons/Contents.json').readAsStringSync())
                as Map)['images']
            as List;
    for (final image in images.cast<Map>()) {
      final points = double.parse((image['size'] as String).split('x').first);
      final scale = int.parse((image['scale'] as String)[0]);
      final side = (points * scale).round();
      // Color type 2 is RGB. App Store Connect rejects transparent icons.
      expect(png('$icons/${image['filename']}'), (
        side,
        side,
        2,
      ), reason: image['filename'] as String);
    }
    expect(images.any((i) => (i as Map)['idiom'] == 'ios-marketing'), true);
  });

  test('Release configuration contains the App Store requirements', () {
    final info = File('ios/Runner/Info.plist').readAsStringSync();
    for (final key in [
      'NSCameraUsageDescription',
      'ITSAppUsesNonExemptEncryption',
      'UIRequiredDeviceCapabilities',
      'UILaunchStoryboardName',
    ]) {
      expect(info, contains('<key>$key</key>'));
    }
    final project = File(
      'ios/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    expect(project, contains('PrivacyInfo.xcprivacy in Resources */,'));
    // iPad support would also need landscape layouts and iPad screenshots.
    expect(project, isNot(contains('"1,2"')));
    expect(
      File('ios/Runner/PrivacyInfo.xcprivacy').readAsStringSync(),
      allOf(
        contains('FileTimestamp'),
        contains('C617.1'),
        contains('NSPrivacyAccessedAPICategoryDiskSpace'),
        contains('85F4.1'),
        contains('E174.1'),
      ),
    );
  });

  test('Store text fits the App Store Connect limits', () {
    String read(String name) =>
        File('appstore/metadata/$name').readAsStringSync().trim();
    const limits = {
      'en-US/name.txt': 30,
      'en-US/subtitle.txt': 30,
      'en-US/keywords.txt': 100,
      'en-US/promotional_text.txt': 170,
      'en-US/description.txt': 4000,
      'review_information/notes.txt': 4000,
    };
    limits.forEach((name, limit) {
      final length = utf8.encode(read(name)).length;
      expect(length, inInclusiveRange(2, limit), reason: name);
    });
    for (final keyword in read('en-US/keywords.txt').split(',')) {
      expect(keyword.length, greaterThan(2), reason: keyword);
    }
    for (final name in ['en-US/support_url.txt', 'en-US/privacy_url.txt']) {
      expect(read(name), startsWith('https://'));
    }
  });

  test('Published privacy policy matches the app', () {
    // Git may check the page out with Windows line endings.
    final page = File(
      'docs/privacy.html',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    for (final (title, body) in privacyPolicy) {
      expect(page, contains('<h2>$title</h2>\n<p>$body</p>'));
    }
  });

  testWidgets('Privacy policy opens from the first screen', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: ScanHome()));
    await tester.tap(find.text('Privacy & About'));
    await tester.pumpAndSettle();
    expect(find.text('Privacy policy'), findsOneWidget);
    expect(find.byType(UiKitView), findsNothing);
    final licenses = find.text('Open-source licenses');
    await tester.scrollUntilVisible(
      licenses,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(licenses);
    await tester.pumpAndSettle();
    await tester.tap(licenses);
    await tester.pumpAndSettle();
    expect(find.byType(LicensePage), findsOneWidget);
  });
}
