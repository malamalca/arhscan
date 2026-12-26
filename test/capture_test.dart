import 'package:arhscan/scan_home.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Centered menu can browse, export and cancel without starting ARKit',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final messenger = tester.binding.defaultBinaryMessenger;
      const library = MethodChannel('arhscan/library');
      final calls = <String>[];
      var empty = true;
      messenger.setMockMethodCallHandler(library, (call) async {
        calls.add(call.method);
        if (call.method == 'list') {
          return empty
              ? []
              : [
                  {
                    'name': 'Before.arhscan',
                    'bytes': 3982042,
                    'modified': 1782200000000,
                  },
                ];
        }
        expect(call.arguments, 'Before.arhscan');
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(library, null));
      await tester.pumpWidget(const MaterialApp(home: ScanHome()));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.byKey(const ValueKey('scan-menu'))),
        const Offset(187.5, 406),
      );
      expect(find.byType(UiKitView), findsNothing);
      expect(calls, isEmpty);
      for (final name in [
        'Export Scan',
        'Cancel',
        'Export Scan',
        'Before.arhscan',
      ]) {
        await tester.tap(find.text(name));
        await tester.pumpAndSettle();
        expect(find.byType(UiKitView), findsNothing);
        if (name == 'Cancel') empty = false;
      }
      expect(calls, ['list', 'list', 'share']);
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
