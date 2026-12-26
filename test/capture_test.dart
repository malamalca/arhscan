import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:arhscan/cloud.dart';
import 'package:arhscan/scan_home.dart';
import 'package:arhscan/scan_minimap.dart';
import 'package:arhscan/scan_viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scan_fixture.dart';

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
    'Tap filename to view in 3D, return and share without starting ARKit',
    (tester) async {
      final temp = Directory.systemTemp.createTempSync('arhscan');
      addTearDown(() => temp.deleteSync(recursive: true));
      final file = File('${temp.path}/${scan['name']}')
        ..writeAsBytesSync(compressedScan);
      final calls = <String>[];
      var empty = true;
      await startHome(tester, (call) async {
        calls.add(call.method);
        if (call.method == 'list') return empty ? [] : [scan];
        if (call.method == 'previewPath') {
          expect(call.arguments, scan);
          return file.path;
        }
        expect(call.method, 'share');
        expect(call.arguments, scan);
        return true;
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
      expect(find.byType(ScanViewer), findsOneWidget);
      expect(calls, ['list', 'list', 'previewPath']);
      // The decoder runs on a real isolate, outside the fake widget clock.
      for (int i = 0; i < 100 && find.byType(Viewer).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(find.textContaining('2 preview points'), findsOneWidget);
      expect(find.byType(Viewer), findsOneWidget);
      expect(find.byType(UiKitView), findsNothing);
      await tap(tester, find.byTooltip('Export'));
      expect(find.text('Export scan'), findsOneWidget);
      for (final format in ['E57', 'LAS', 'ARHSCAN']) {
        expect(find.text(format), findsOneWidget);
      }
      expect(calls, ['list', 'list', 'previewPath']);
      await tap(tester, find.text('ARHSCAN'));
      expect(find.byType(Viewer), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, find.byTooltip('Export ${scan['name']}'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(calls.last, 'share');
      await tap(tester, find.byIcon(Icons.ios_share));
      await tap(tester, find.text('ARHSCAN'));
      expect(calls, ['list', 'list', 'previewPath', 'share', 'share']);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('New Scan'), findsOneWidget);
    },
  );

  testWidgets(
    'E57 and LAS share temporary files and clean up after dismissal',
    (tester) async {
      final temp = Directory.systemTemp.createTempSync('arhscan');
      addTearDown(() => temp.deleteSync(recursive: true));
      final source = File('${temp.path}/${scan['name']}')
        ..writeAsBytesSync(compressedScan);
      final files = <File>[];
      final signatures = <String>[];
      final compressed = <bool>[];
      final awake = <Object?>[];
      var free = 1000000;
      await startHome(tester, (call) async {
        if (call.method == 'list') return [scan];
        if (call.method == 'previewPath') return source.path;
        if (call.method == 'freeSpace') return free;
        if (call.method == 'keepAwake') {
          awake.add(call.arguments);
          return null;
        }
        expect(call.method, 'share');
        final file = File(call.arguments['exportPath'] as String);
        final bytes = file.readAsBytesSync();
        signatures.add(String.fromCharCodes(bytes.take(4)));
        if (file.path.endsWith('.e57')) {
          compressed.add(String.fromCharCodes(bytes).contains('ScaledInteger'));
        }
        files.add(file);
        return false; // Cancel sharing and pick another format.
      });
      await tap(tester, find.text('Saved Scans'));
      await tap(tester, find.byIcon(Icons.ios_share));
      expect(find.textContaining('1 mm precision'), findsOneWidget);
      Future<void> convert(String label) async {
        await tester.tap(find.text(label));
        await tester.pump();
        for (
          int i = 0;
          i < 100 && find.textContaining('Preparing').evaluate().isNotEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
      }

      await convert('LAS');
      expect(find.textContaining('Not enough storage'), findsOneWidget);
      expect(files, isEmpty);
      expect(awake, [true, false]);
      free = 1000000000;
      for (final label in ['E57', 'E57', 'LAS']) {
        if (files.length == 1) {
          await tap(tester, find.text('Compress E57'));
          expect(find.textContaining('Full precision'), findsOneWidget);
        }
        await convert(label);
        expect(find.textContaining('Not enough storage'), findsNothing);
        expect(awake.last, false);
        expect(find.text('Export scan'), findsOneWidget);
        expect(files.last.path, endsWith('.${label.toLowerCase()}'));
        expect(files.last.parent.existsSync(), isFalse);
      }
      expect(signatures, ['ASTM', 'ASTM', 'LASF']);
      expect(compressed, [true, false]);
      expect(source.readAsBytesSync(), compressedScan);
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
      await tap(tester, find.text('ARHSCAN'));
      expect(find.text('Scan unavailable'), findsOneWidget);
      expect(find.textContaining('No saved scans'), findsOneWidget);
    },
  );

  testWidgets('Refreshing keeps the scan list on screen', (tester) async {
    Completer<List<Object?>>? pending;
    await startHome(tester, (call) async {
      if (pending != null) return pending.future;
      return [scan];
    });
    await tap(tester, find.text('Saved Scans'));
    pending = Completer();
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pump();
    expect(find.text(scan['name'] as String), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    pending.complete([]);
    await tester.pumpAndSettle();
    expect(find.textContaining('No saved scans'), findsOneWidget);
  });

  testWidgets('Denied camera access offers iPhone Settings', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    MethodChannel? camera;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'create') {
        camera = MethodChannel('arhscan/camera/${call.arguments['id']}');
        messenger.setMockMethodCallHandler(
          camera!,
          (_) async => <String, dynamic>{
            'mode': 'ready',
            'tracking': false,
            'cameraDenied': true,
            'hint': 'Allow Camera in Settings, then reopen LidarScan.',
          },
        );
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      messenger.setMockMethodCallHandler(camera!, null);
    });
    await startHome(tester, (call) async {
      calls.add(call.method);
      return null;
    });
    await tester.tap(find.text('New Scan'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('Start scan'), findsNothing);
    await tester.tap(find.text('Open Settings'));
    await tester.pump();
    expect(calls, ['openSettings']);
    await tester.tap(find.byTooltip('Close camera'));
    await tester.pumpAndSettle();
    expect(find.text('New Scan'), findsOneWidget);
  });

  testWidgets(
    'Mock LiDAR: tracking gates recording and resume, stop preserves share and new scan',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final messenger = tester.binding.defaultBinaryMessenger;
      var tracking = false;
      var observations = 0;
      var thermal = 'nominal';
      String? warning, glassMessage;
      var mode = 'ready';
      bool glass = false, auto = true, pending = false;
      int manual = 0;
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
            if (cmd.method == 'start' || cmd.method == 'startLossless') {
              glass = cmd.arguments == true;
            } else if (cmd.method == 'glassAuto') {
              auto = !auto;
            } else if (cmd.method == 'glassMark') {
              if (pending) manual++;
              pending = !pending;
            } else if (cmd.method == 'glassUndo') {
              if (!pending) manual--;
              pending = false;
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
              if (glass) ...{
                'glassAuto': auto,
                'glassSupported': true,
                'glassWindows': auto ? 1 : 0,
                'glassManual': manual,
                'glassPending': pending,
                'glassDepth': tracking ? 1.24 : null,
                'glassMessage': ?glassMessage,
              },
              'tracking': tracking,
              'battery': 74,
              'charging': false,
              'freeBytes': 12300000000,
              'thermal': thermal,
              'recordedSeconds': mode == 'ready' ? null : 31.0,
              'fileBytesLeft': 952000000,
              'cellsLeft': 558000,
              'name': 'Room.arhscan',
              'frames': mode == 'ready' ? 0 : 120,
              'cells': 42000,
              'multiAngle': 10500,
              'depth': 81,
              'speed': 0.4,
              'overlap': 64,
              'warning': warning,
              'markers': [
                if (observations > 0) {'id': 7, 'count': observations},
                {'id': 3, 'count': 1},
              ],
              'minimap': {
                'camera': Float32List.fromList([1, 0, 0, 1, 0, 0, -1, 0]),
                'path': Float32List.fromList([0, 0, 0, 1, 1, 0, 0, 0]),
                'points': Float32List.fromList([1, 1, -2, 1, 0, -1, -2, 1]),
              },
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
      expect(find.text('74%'), findsOneWidget);
      expect(find.text('12.3 GB free'), findsOneWidget);
      expect(find.text('Estimating…'), findsNothing);
      expect(find.byType(ScanMinimap), findsNothing);
      expect(find.textContaining('ID 3'), findsNothing);
      await press('Start scan');
      expect(actions, isEmpty);
      tracking = true;
      await tick();
      await press('Start scan');
      expect(find.text('REC   00:31'), findsOneWidget);
      expect(find.text('Mark glass'), findsNothing);
      expect(find.text('Estimating…'), findsOneWidget);
      expect(find.text('ID 3 · 1×'), findsOneWidget);
      observations = 2;
      await tick();
      expect(find.text('ID 7 · 2×'), findsOneWidget);
      expect(find.byType(ScanMinimap), findsOneWidget);
      await press('3D');
      expect(find.text('Top'), findsOneWidget);
      for (final label in ['Gap', 'First pass', 'Repeat', 'Multi-angle']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.textContaining('25% of saved cells'), findsOneWidget);
      expect(find.textContaining('0.40 m/s'), findsOneWidget);
      expect(find.textContaining('Depth 81%'), findsOneWidget);
      expect(find.textContaining('Overlap 64%'), findsOneWidget);
      for (final entry in {
        'motion': 'Moving too fast',
        'depth': 'Weak depth',
        'overlap': 'Low overlap',
        'drift': 'Possible drift',
      }.entries) {
        warning = entry.key;
        await tick();
        expect(find.textContaining(entry.value), findsOneWidget);
      }
      thermal = 'critical';
      tracking = false;
      await tick();
      expect(find.textContaining('Critical heat'), findsOneWidget);
      expect(find.text('Tracking limited'), findsOneWidget);
      expect(find.text('Last known'), findsOneWidget);
      expect(find.text('Top'), findsOneWidget);
      expect(find.textContaining('Possible drift'), findsNothing);
      expect(find.textContaining('Overlap 64%'), findsNothing);
      thermal = 'nominal';
      tracking = true;
      await press('Pause');
      expect(find.textContaining('Critical heat'), findsNothing);
      expect(find.text('Last known'), findsNothing);
      await press('Top');
      expect(find.text('3D'), findsOneWidget);
      expect(find.textContaining('Possible drift'), findsNothing);
      expect(find.textContaining('0.40 m/s'), findsNothing);
      warning = null;
      tracking = false;
      await tick();
      await press('Resume');
      expect(actions, ['start', 'pause']);
      tracking = true;
      await tick();
      await press('Resume');
      await press('Finish');
      expect(find.byType(ScanMinimap), findsNothing);
      expect(find.textContaining('Room.arhscan'), findsOneWidget);
      expect(find.byType(UiKitView), findsNothing);
      await press('New Scan');
      expect(find.text('Start scan'), findsOneWidget);
      expect(actions, ['start', 'pause', 'resume', 'stop', 'close']);
      expect(channels.length, 2);
      await press('Lossless');
      await press('Stop at glass');
      observations = 0;
      await press('Start scan');
      expect(actions.last, 'startLossless');
      expect(find.text('Glass'), findsOneWidget);
      await press('Auto 1');
      expect(find.text('Auto off'), findsOneWidget);
      glassMessage = 'Hold the crosshair on a solid frame corner.';
      await tick();
      expect(find.text('$glassMessage 1.24 m'), findsOneWidget);
      glassMessage = null;
      await tick();
      await press('Mark glass');
      expect(find.textContaining('diagonally opposite'), findsOneWidget);
      await tester.tap(find.byTooltip('Cancel first corner'));
      await tick();
      await press('Pause');
      await press('Mark glass');
      await press('Set opposite');
      expect(find.text('Mark glass (1)'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.undo));
      await tick();
      expect(find.text('Mark glass'), findsOneWidget);
      tracking = false;
      await tick();
      await press('Mark glass');
      expect(actions.last, 'glassUndo');
      tracking = true;
      await tick();
      await press('Resume');
      expect(find.text('No shared ID yet · Previous 7'), findsOneWidget);
      observations = 1;
      await tick();
      expect(find.text('No shared ID yet · Previous 7'), findsOneWidget);
      observations = 2;
      await tick();
      expect(find.text('Shared IDs 7'), findsOneWidget);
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
