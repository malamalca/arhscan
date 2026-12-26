import 'dart:io';
import 'package:arhscan/recent_scans.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryStore extends RecentScans {
  MemoryStore() : super(File('unused'));
  List<String> paths = ['C:/Room A/Survey.arhscan', 'C:/Room B/Survey.arhscan'];
  @override
  Future<List<String>> read() async => paths;
  @override
  Future<void> save(List<String> value) async {
    paths = value;
  }
}

void main() {
  test(
    'Recent scans survive restart, deduplicate, limit, clear, and ignore malformed data',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'LidarScan-recent-test-',
      );
      addTearDown(() => folder.delete(recursive: true));
      final dest = File('${folder.path}/settings/recent.json');
      final store = RecentScans(dest);
      expect(await store.read(), isEmpty);
      final paths = List.generate(12, (i) => 'C:/Scans/Room$i.arhscan');
      await store.save([r'c:\scans\ROOM2.arhscan', 'x.txt', ...paths]);
      final restarted = RecentScans(dest);
      final data = await restarted.read();
      expect(data.length, 10);
      expect(data.first, r'c:\scans\ROOM2.arhscan');
      expect(data[1], paths[0]);
      expect(data.contains(paths[2]), isFalse);
      await restarted.save([]);
      expect(await store.read(), isEmpty);
      await dest.writeAsString('bad json');
      expect(await store.read(), isEmpty);
    },
  );

  testWidgets(
    'Recent files selects the right folder, then clears only the history',
    (tester) async {
      final store = MemoryStore();
      String? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RecentButton(
              store: store,
              busy: false,
              compact: false,
              onOpen: (value) => opened = value,
            ),
          ),
        ),
      );
      Future<void> tap(String text) async {
        await tester.tap(find.text(text).first);
        await tester.pumpAndSettle();
      }

      await tap('Recent files');
      expect(find.text('Survey.arhscan'), findsNWidgets(2));
      await tester.tap(find.text('Survey.arhscan').last);
      await tester.pumpAndSettle();
      expect(opened, store.paths[1]);
      await tap('Recent files');
      await tap('Clear history');
      expect(store.paths, isEmpty);
      await tap('Recent files');
      expect(find.text('Open a scan to add it here.'), findsOneWidget);
      await tap('Cancel');
    },
  );
}
