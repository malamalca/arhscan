import 'package:arhscan/scan_home.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const library = MethodChannel('arhscan/library');
  const scan = {
    'name': 'Scan-20261226-090101-4AD34C.arhscan',
    'bytes': 3982042,
    'modified': 1782200000000,
  };

  Future<void> startHome(
    WidgetTester tester,
    Future<Object?> Function(MethodCall) handler,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(library, handler);
    addTearDown(() => messenger.setMockMethodCallHandler(library, null));
    await tester.pumpWidget(const MaterialApp(home: ScanHome()));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
    expect(find.byType(UiKitView), findsNothing);
  }

  testWidgets(
    'Browse saved scans and share repeatedly without starting ARKit',
    (tester) async {
      final calls = <String>[];
      var empty = true;
      await startHome(tester, (call) async {
        calls.add(call.method);
        if (call.method == 'list') return empty ? [] : [scan];
        expect(call.arguments, scan['name']);
        return null;
      });
      expect(
        tester.getCenter(find.byKey(const ValueKey('scan-menu'))),
        const Offset(187.5, 406),
      );
      expect(calls, isEmpty);
      await tap(tester, find.text('Saved Scans'));
      expect(find.textContaining('No saved scans'), findsOneWidget);
      empty = false;
      await tap(tester, find.byTooltip('Refresh'));
      expect(find.textContaining('4.0 MB'), findsOneWidget);
      await tap(tester, find.text(scan['name'] as String));
      await tap(tester, find.byIcon(Icons.ios_share));
      expect(calls, ['list', 'list', 'share', 'share']);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('New Scan'), findsOneWidget);
    },
  );

  testWidgets(
    'Delete needs confirmation and refreshes the list after success',
    (tester) async {
      final files = [
        scan,
        {...scan, 'name': 'Other.arhscan'},
      ];
      final deleted = <Object?>[];
      await startHome(tester, (call) async {
        if (call.method == 'list') return files;
        expect(call.method, 'delete');
        deleted.add(call.arguments);
        files.removeAt(0);
        return null;
      });
      await tap(tester, find.text('Saved Scans'));
      final delete = find.byTooltip('Delete ${scan['name']}');
      await tap(tester, delete);
      expect(find.textContaining('permanently deleted'), findsOneWidget);
      await tap(tester, find.text('Cancel'));
      expect(deleted, isEmpty);
      await tap(tester, delete);
      await tap(tester, find.text('Delete'));
      expect(deleted, [scan]);
      expect(find.text(scan['name'] as String), findsNothing);
      expect(find.text('Other.arhscan'), findsOneWidget);
      await tap(tester, find.byTooltip('Delete Other.arhscan'));
      await tap(tester, find.text('Delete'));
      expect(find.textContaining('No saved scans'), findsOneWidget);
    },
  );

  testWidgets(
    'Retry listing and recover from failed actions and missing files',
    (tester) async {
      var attempts = 0;
      var missing = false;
      await startHome(tester, (call) async {
        if (call.method == 'list') {
          if (attempts++ == 0) throw PlatformException(code: 'library');
          return missing ? [] : [scan];
        }
        if (call.method == 'delete') {
          throw PlatformException(code: 'library', message: 'Delete failed');
        }
        missing = true;
        throw PlatformException(code: 'missing', message: 'Scan unavailable');
      });
      await tap(tester, find.text('Saved Scans'));
      await tap(tester, find.textContaining('Try again'));
      await tap(tester, find.byIcon(Icons.delete_outline));
      await tap(tester, find.text('Delete'));
      expect(find.text('Delete failed'), findsOneWidget);
      await tap(tester, find.byIcon(Icons.ios_share));
      expect(find.text('Scan unavailable'), findsOneWidget);
      expect(find.textContaining('No saved scans'), findsOneWidget);
    },
  );

  testWidgets(
    'Mock LiDAR: tracking gates recording and resume, stop preserves share and new scan',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final messenger = tester.binding.defaultBinaryMessenger;
      var tracking = false;
      var mode = 'ready';
      final actions = <String>[];
      final channels = <MethodChannel>[];

      messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        if (call.method == 'create') {
          expect(call.arguments['viewType'], 'arhscan/camera');
          mode = 'ready';
          final id = call.arguments['id'];
          final host = MethodChannel('arhscan/camera/$id');
          channels.add(host);
          messenger.setMockMethodCallHandler(host, (cmd) async {
            if (cmd.method != 'status') {
              actions.add(cmd.method);
            }
            mode = switch (cmd.method) {
              'start' || 'startLossless' || 'resume' => 'recording',
              'pause' => 'paused',
              'stop' => 'saved',
              'new' => 'ready',
              _ => mode,
            };
            return <String, dynamic>{
              'mode': mode,
              'tracking': tracking,
              'name': 'Room.arhscan',
              'frames': mode == 'ready' ? 0 : 120,
              'cells': 42000,
              'seconds': 31,
              'mb': 48,
              'hint': tracking ? 'Ready' : 'Tracking limited',
            };
          });
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
        for (final channel in channels) {
          messenger.setMockMethodCallHandler(channel, null);
        }
      });

      await tester.pumpWidget(const MaterialApp(home: ScanHome()));
      Future<void> tick() async {
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(tester.takeException(), isNull);
      }

      Future<void> press(String label) async {
        await tester.tap(find.text(label));
        await tick();
      }

      await tick();
      expect(channels, isEmpty);
      await press('New Scan');
      expect(find.text('Tracking limited'), findsOneWidget);
      await press('Start scan');
      expect(actions, isEmpty);
      tracking = true;
      await tick();
      await press('Start scan');
      expect(find.text('REC   00:31'), findsOneWidget);
      await press('Pause');
      tracking = false;
      await tick();
      await press('Resume');
      expect(actions, ['start', 'pause']);
      tracking = true;
      await tick();
      await press('Resume');
      await press('Finish');
      expect(find.textContaining('Room.arhscan'), findsOneWidget);
      expect(find.byType(UiKitView), findsNothing);
      await press('New Scan');
      expect(find.text('Start scan'), findsOneWidget);
      expect(actions, ['start', 'pause', 'resume', 'stop', 'close']);
      expect(channels.length, 2);
      await press('Lossless');
      await press('Start scan');
      expect(actions.last, 'startLossless');
      expect(find.text('Finish'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tick();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tick();
      expect(find.byType(UiKitView), findsNothing);
      expect(find.text('New Scan'), findsOneWidget);
      expect(actions.last, 'close');
      await press('New Scan');
      await tester.tap(find.byTooltip('Close camera'));
      await tick();
      expect(find.byType(UiKitView), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
