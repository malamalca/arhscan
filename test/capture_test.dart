import 'package:arhscan/capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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

      await tester.pumpWidget(const MaterialApp(home: Capture()));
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
      expect(find.text('Room.arhscan'), findsOneWidget);
      await press('Share');
      await press('New scan');
      expect(find.text('Start scan'), findsOneWidget);
      expect(actions, ['start', 'pause', 'resume', 'stop', 'share', 'new']);
      await press('Lossless');
      await press('Start scan');
      expect(actions.last, 'startLossless');
      expect(find.text('Finish'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
