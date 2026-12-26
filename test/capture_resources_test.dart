import 'package:arhscan/capture_resources.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, dynamic> sample(int t, {int battery = 90}) => {
    'mode': 'recording',
    'tracking': true,
    'battery': battery,
    'thermal': 'nominal',
    'recordedSeconds': t.toDouble(),
    'fileBytesLeft': 1000000000 - t * 1000000,
    'freeBytes': 2000000000 - t * 1000000,
    'cellsLeft': 600000 - t * 100,
  };

  test('Estimate uses active time and the first binding limit', () {
    final budget = RecordingBudget();
    budget.update(sample(0));
    budget.update(sample(4));
    expect(budget.estimate, isNull);
    budget.update(sample(10));
    expect(budget.estimate, (seconds: 990, limit: 'file'));
    for (int i = 0; i < 50; i++) {
      budget.update(sample(10)..['mode'] = 'paused');
    }
    expect(budget.estimate, (seconds: 990, limit: 'file'));
    budget.update(sample(11)..['freeBytes'] = 32000000);
    expect(budget.estimate, (seconds: 32, limit: 'storage'));
    budget.update(sample(12)..['cellsLeft'] = 300000);
    expect(budget.estimate, (seconds: 12, limit: 'cells'));
    budget.update({'mode': 'ready'});
    expect(budget.estimate, isNull);
  });

  test(
    'Estimate adapts to recent file growth and tolerates missing readings',
    () {
      final budget = RecordingBudget();
      for (int i = 0; i <= 60; i++) {
        final state = sample(i)
          ..remove('battery')
          ..remove('freeBytes');
        if (i > 30) state['fileBytesLeft'] = 970000000 - (i - 30) * 2000000;
        budget.update(state);
      }
      expect(budget.estimate, (seconds: 455, limit: 'file'));
    },
  );

  test(
    'Battery projection needs sustained unplugged use and resets on charge',
    () {
      final budget = RecordingBudget();
      for (int i = 0; i < 120; i++) {
        budget.update(sample(i, battery: 15 - i ~/ 30));
      }
      expect(budget.estimate?.limit, 'file');
      budget.update(sample(120, battery: 11));
      expect(budget.estimate, (seconds: 330, limit: 'battery'));
      budget.update(sample(121, battery: 11)..['charging'] = true);
      expect(budget.estimate?.limit, 'file');
      budget.update(sample(122, battery: 11));
      expect(budget.estimate?.limit, 'file');
    },
  );

  testWidgets(
    'Resource warnings prioritize heat and keep low readings visible',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = sample(10, battery: 15);
      Future<void> refresh() => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CaptureResources(
              state: state,
              estimate: (seconds: 45, limit: 'storage'),
            ),
          ),
        ),
      );
      await refresh();
      expect(find.textContaining('Low battery'), findsOneWidget);
      state['charging'] = true;
      await refresh();
      expect(find.byIcon(Icons.battery_charging_full), findsOneWidget);
      expect(find.textContaining('Low battery'), findsNothing);
      state['freeBytes'] = 45000000;
      await refresh();
      expect(find.text('45 MB free'), findsOneWidget);
      expect(find.text('~45s left · storage'), findsOneWidget);
      expect(find.textContaining('Low storage'), findsOneWidget);
      state['thermal'] = 'serious';
      await refresh();
      expect(find.textContaining('Phone is hot'), findsOneWidget);
      expect(find.text('45 MB free'), findsOneWidget);
      state['thermal'] = 'critical';
      await refresh();
      expect(find.textContaining('Critical heat'), findsOneWidget);
      state.remove('freeBytes');
      state.remove('battery');
      await refresh();
      expect(find.text('Battery —'), findsOneWidget);
      expect(find.text('Space —'), findsOneWidget);
    },
  );
}
