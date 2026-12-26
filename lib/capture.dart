import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'capture_resources.dart';
import 'main.dart';
import 'scan_minimap.dart';

const _library = MethodChannel('arhscan/library');

class Capture extends StatefulWidget {
  const Capture({
    super.key,
    required this.onExit,
    this.previousMarkers = const {},
    this.onSavedMarkers,
  });
  final ValueChanged<String?> onExit;
  final Set<int> previousMarkers;
  final ValueChanged<Set<int>>? onSavedMarkers;
  @override
  State<Capture> createState() => _CaptureState();
}

class _CaptureState extends State<Capture> with WidgetsBindingObserver {
  MethodChannel? bridge;
  Timer? timer;
  Map state = {};
  final budget = RecordingBudget();
  String? failure;
  bool waiting = false, polling = false;
  bool compact = true;
  bool stopAtGlass = false;
  bool closing = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle == AppLifecycleState.paused) unawaited(close());
  }

  Future<void> close([Map? saved]) async {
    if (closing || !mounted) return;
    closing = true;
    timer?.cancel();
    String? message;
    try {
      final finalState = await bridge?.invokeMapMethod<String, dynamic>(
        'close',
      );
      final info = saved ?? finalState;
      if (info?['mode'] == 'saved') {
        widget.onSavedMarkers?.call(_repeated(_markerCounts(info!)));
        message =
            info?['error'] as String? ??
            'Saved ${info?['name']}. Open Saved Scans to view or export it.';
      }
    } on PlatformException {
      message = 'Check Files → On My iPhone → LidarScan for the recording.';
    } on MissingPluginException {
      message = 'The camera session ended.';
    }
    if (mounted) widget.onExit(message);
  }

  void attach(int id) {
    if (!mounted || closing) return;
    bridge = MethodChannel('arhscan/camera/$id');
    unawaited(call('status'));
    timer?.cancel();
    timer = Timer.periodic(
      const Duration(milliseconds: 350),
      (_) => call('status'),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    super.dispose();
  }

  Future<void> call(String name) async {
    final poll = name == 'status';
    if (closing || waiting || bridge == null || (poll && polling)) {
      return;
    }
    if (poll) {
      polling = true;
    } else {
      setState(() {
        waiting = true;
        failure = null;
      });
    }
    try {
      final start = name == 'start' || name == 'startLossless';
      final result = await bridge!.invokeMapMethod<String, dynamic>(
        name,
        start && stopAtGlass ? true : null,
      );
      if (mounted && !closing && result != null) {
        if (result['mode'] == 'saved') {
          await close(result);
          return;
        }
        budget.update(result);
        setState(() => state = result);
      }
    } catch (e) {
      if (mounted) {
        setState(() => failure = e.toString());
      }
    } finally {
      if (poll) {
        polling = false;
      } else if (mounted) {
        setState(() => waiting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mode = state['mode'] ?? 'ready',
        live = mode == 'recording',
        paused = mode == 'paused';
    final ok = state['tracking'] == true;
    final error = failure ?? state['error'];
    final coaching = live && ok && error == null;
    final warning = coaching
        ? switch (state['warning']) {
            'motion' => 'Moving too fast. Slow down and turn gently.',
            'depth' => 'Weak depth. Aim at a nearby matte surface.',
            'overlap' => 'Low overlap. Bring the previous wall back into view.',
            'drift' =>
              'Possible drift. Revisit a familiar corner and check for double edges.',
            _ => null,
          }
        : null;
    final hint = error ?? warning ?? state['hint'] ?? 'Starting LiDAR…';
    final speed = state['speed'] as num?;
    final cells = state['cells'] as int? ?? 0;
    final multiAngle = state['multiAngle'] as int?;
    final markers = _markerCounts(state);
    final glass = (live || paused) && state.containsKey('glassAuto');
    final pending = state['glassPending'] == true;
    final seconds = state['seconds'] ?? 0;
    final time =
        '${(seconds ~/ 60).toString().padLeft(2, "0")}:${(seconds % 60).toString().padLeft(2, "0")}';
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          UiKitView(viewType: 'arhscan/camera', onPlatformViewCreated: attach),
          const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black87,
                    Colors.transparent,
                    Colors.transparent,
                    Colors.black87,
                  ],
                  stops: [0, .27, .62, 1],
                ),
              ),
            ),
          ),
          const IgnorePointer(
            child: Center(
              child: Icon(Icons.add, color: Colors.white70, size: 30),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
              child: Column(
                children: [
                  Row(
                    children: [
                      if (!live && !paused)
                        IconButton(
                          tooltip: 'Close camera',
                          onPressed: waiting ? null : () => close(),
                          icon: const Icon(Icons.close),
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.black45,
                          ),
                        ),
                      const Expanded(
                        child: FittedBox(
                          alignment: Alignment.centerLeft,
                          fit: BoxFit.scaleDown,
                          child: Brand(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.circle,
                                size: 10,
                                color: live ? Colors.redAccent : mint,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                live
                                    ? 'REC   $time'
                                    : mode.toString().toUpperCase(),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.2,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (state.containsKey('thermal'))
                    CaptureResources(state: state, estimate: budget.estimate)
                  else
                    const SizedBox(height: 14),
                  Text(
                    '${state["frames"] ?? 0} frames   /   ${state["mb"] ?? 0} MB   /   $cells cells',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 13),
                  ),
                  if ((live || paused) && cells > 0 && multiAngle != null)
                    Text(
                      '${(100 * multiAngle / cells).round()}% of saved cells seen from multiple angles',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13, color: mint),
                    ),
                  if ((live || paused) &&
                      (markers.isNotEmpty || widget.previousMarkers.isNotEmpty))
                    _MarkerSummary(markers, widget.previousMarkers),
                  Expanded(
                    child: Align(
                      alignment: Alignment.topRight,
                      child: (live || paused) && state['minimap'] is Map
                          ? ScanMinimap(
                              snapshot: state['minimap'] as Map,
                              tracking: ok,
                            )
                          : null,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: ink.withValues(alpha: .90),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            hint,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: !ok || warning != null || error != null
                                  ? Colors.amber
                                  : Colors.white,
                            ),
                          ),
                        ),
                        if (coaching && state['depth'] != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            [
                              if (speed != null)
                                '${speed.toStringAsFixed(2)} m/s',
                              'Depth ${state['depth']}%',
                              if (state['overlap'] != null)
                                'Overlap ${state['overlap']}%',
                            ].join('   ·   '),
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 13, color: muted),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 10,
                          runSpacing: 6,
                          children: [
                            const _LegendDot(Color(0xffff6678), 'Gap'),
                            const _LegendDot(Colors.amber, 'First pass'),
                            const _LegendDot(Color(0xff60a5ff), 'Repeat'),
                            const _LegendDot(mint, 'Multi-angle'),
                            if (glass)
                              const _LegendDot(Color(0xffca8aff), 'Glass'),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (mode == 'ready') ...[
                          const Text(
                            '0.25–5 m · Move sideways for a second angle.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12, color: muted),
                          ),
                          Material(
                            type: MaterialType.transparency,
                            child: SwitchListTile(
                              title: const Text('Stop at glass'),
                              subtitle: const Text(
                                'Detect windows or mark frame corners',
                                style: TextStyle(fontSize: 12, color: muted),
                              ),
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              value: stopAtGlass,
                              onChanged: waiting
                                  ? null
                                  : (value) =>
                                        setState(() => stopAtGlass = value),
                            ),
                          ),
                          const SizedBox(height: 10),
                          SegmentedButton<bool>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(
                                value: true,
                                label: Text('Compact'),
                              ),
                              ButtonSegment(
                                value: false,
                                label: Text('Lossless'),
                              ),
                            ],
                            selected: {compact},
                            onSelectionChanged: waiting
                                ? null
                                : (selection) =>
                                      setState(() => compact = selection.first),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            compact
                                ? 'Reduces repeat points in 1 cm cells'
                                : 'Keeps every depth and color sample',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: muted, fontSize: 12),
                          ),
                          const SizedBox(height: 10),
                        ],
                        if (glass)
                          _GlassControls(
                            state: state,
                            waiting: waiting,
                            tracking: ok,
                            pending: pending,
                            call: call,
                          ),
                        if (live || paused)
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: waiting || (paused && !ok)
                                      ? null
                                      : () => call(live ? 'pause' : 'resume'),
                                  child: Text(live ? 'Pause' : 'Resume'),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: waiting
                                      ? null
                                      : () => call('stop'),
                                  icon: const Icon(Icons.stop),
                                  label: const Text('Finish'),
                                ),
                              ),
                            ],
                          ),
                        if (state['cameraDenied'] == true)
                          FilledButton.icon(
                            onPressed: () =>
                                _library.invokeMethod<void>('openSettings'),
                            icon: const Icon(Icons.settings),
                            label: const Text('Open Settings'),
                          )
                        else if (!live && !paused)
                          FilledButton.icon(
                            onPressed: waiting || !ok
                                ? null
                                : () =>
                                      call(compact ? 'start' : 'startLossless'),
                            icon: const Icon(Icons.fiber_manual_record),
                            label: const Text('Start scan'),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GlassControls extends StatelessWidget {
  const _GlassControls({
    required this.state,
    required this.waiting,
    required this.tracking,
    required this.pending,
    required this.call,
  });

  final Map state;
  final bool waiting, tracking, pending;
  final ValueChanged<String> call;

  @override
  Widget build(BuildContext context) {
    final auto = state['glassAuto'] == true;
    final supported = state['glassSupported'] == true;
    final manual = state['glassManual'] as int? ?? 0;
    final depth = state['glassDepth'] as num?;
    final distance = depth == null
        ? 'No depth'
        : '${depth.toStringAsFixed(2)} m';
    final instruction = pending
        ? 'Aim at the diagonally opposite frame corner'
        : 'Aim at a solid frame corner';
    // A failed mark leaves its message up. Keep the depth readable beside it.
    final message = state['glassMessage'] as String?;
    return Column(
      children: [
        Text(
          message == null
              ? '$instruction · $distance'
              : '$message $distance',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12, color: Color(0xffe0baff)),
        ),
        Row(
          children: [
            TextButton(
              onPressed: waiting || !supported ? null : () => call('glassAuto'),
              child: Text(
                !supported
                    ? 'Manual only'
                    : auto
                    ? 'Auto ${state["glassWindows"]}'
                    : 'Auto off',
              ),
            ),
            Expanded(
              child: TextButton(
                onPressed: waiting || !tracking || depth == null
                    ? null
                    : () => call('glassMark'),
                child: Text(
                  pending
                      ? 'Set opposite'
                      : manual == 0
                      ? 'Mark glass'
                      : 'Mark glass ($manual)',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            IconButton(
              tooltip: pending
                  ? 'Cancel first corner'
                  : 'Undo last pane ($manual marked)',
              onPressed: waiting || (!pending && manual == 0)
                  ? null
                  : () => call('glassUndo'),
              icon: Icon(pending ? Icons.close : Icons.undo),
            ),
          ],
        ),
      ],
    );
  }
}

Map<int, int> _markerCounts(Map state) => {
  for (final marker in state['markers'] as List? ?? const [])
    marker['id'] as int: marker['count'] as int,
};

Set<int> _repeated(Map<int, int> counts) => {
  for (final entry in counts.entries)
    if (entry.value >= 2) entry.key,
};

class _MarkerSummary extends StatelessWidget {
  const _MarkerSummary(this.counts, this.previous);

  final Map<int, int> counts;
  final Set<int> previous;

  @override
  Widget build(BuildContext context) {
    final shared = _repeated(counts).intersection(previous);
    final matched = shared.isNotEmpty;
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: ink.withValues(alpha: .89),
        borderRadius: BorderRadius.circular(10),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            if (previous.isNotEmpty)
              Text(
                matched
                    ? 'Shared IDs ${shared.join(", ")}'
                    : 'No shared ID yet · Previous ${previous.join(", ")}',
                style: TextStyle(
                  color: matched ? mint : Colors.amber,
                  fontSize: 12,
                ),
              ),
            for (final marker in counts.entries)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  'ID ${marker.key} · ${marker.value}×',
                  style: TextStyle(
                    color: marker.value >= 2 ? mint : Colors.amber,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot(this.color, this.label);

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.circle, color: color, size: 10),
      const SizedBox(width: 4),
      Text(label, style: const TextStyle(fontSize: 12)),
    ],
  );
}
