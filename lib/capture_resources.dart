import 'package:flutter/material.dart';

import 'main.dart';

typedef RecordingEstimate = ({int seconds, String limit});
typedef _Sample = ({double time, int bytesLeft, int cellsLeft});

/// Use progress in the recorded stream. Status polls, pauses and time spent
/// waiting for ARKit do not count as additional recording time.
class RecordingBudget {
  final _samples = <_Sample>[];
  ({double time, int percent})? _batteryStart;
  RecordingEstimate? estimate;

  void update(Map state) {
    final time = (state['recordedSeconds'] as num?)?.toDouble();
    final bytes = state['fileBytesLeft'] as int?;
    final cells = state['cellsLeft'] as int?;
    if (time == null ||
        bytes == null ||
        cells == null ||
        (state['mode'] != 'recording' && state['mode'] != 'paused')) {
      _samples.clear();
      _batteryStart = null;
      estimate = null;
      return;
    }

    final percent = state['battery'] as int?;
    final active = state['mode'] == 'recording' && state['tracking'] == true;
    if (!active || percent == null || state['charging'] == true) {
      _batteryStart = null;
    } else if (_batteryStart == null || percent > _batteryStart!.percent) {
      _batteryStart = (time: time, percent: percent);
    }

    _samples.removeWhere((s) => time - s.time > 30);
    if (_samples.isEmpty || time - _samples.last.time >= 1) {
      _samples.add((time: time, bytesLeft: bytes, cellsLeft: cells));
    }
    final first = _samples.first;
    final elapsed = time - first.time;
    if (elapsed < 5) return;

    RecordingEstimate? best;
    void consider(String limit, int left, int used, double duration) {
      if (used <= 0) return;
      final seconds = (left * duration / used).floor();
      if (best == null || seconds < best!.seconds) {
        best = (seconds: seconds, limit: limit);
      }
    }

    final written = first.bytesLeft - bytes;
    consider('file', bytes, written, elapsed);
    final free = state['freeBytes'] as int?;
    if (free != null) consider('storage', free, written, elapsed);
    consider('cells', cells, first.cellsLeft - cells, elapsed);
    final start = _batteryStart;
    if (start != null && percent != null) {
      final drop = start.percent - percent;
      final duration = time - start.time;
      // iOS reports charge in steps. One change is too noisy to extrapolate.
      if (duration >= 120 && drop >= 3) {
        consider('battery', percent, drop, duration);
      }
    }
    estimate = best;
  }
}

class CaptureResources extends StatelessWidget {
  const CaptureResources({
    super.key,
    required this.state,
    required this.estimate,
  });

  final Map state;
  final RecordingEstimate? estimate;

  String _space(int bytes) => bytes >= 1000000000
      ? '${(bytes / 1e9).toStringAsFixed(1)} GB free'
      : '${bytes ~/ 1000000} MB free';

  String _time(RecordingEstimate value) {
    final s = value.seconds;
    final duration = s < 60
        ? '${s}s'
        : '${s ~/ 60}m ${(s % 60).toString().padLeft(2, '0')}s';
    return '~$duration left · ${value.limit}';
  }

  @override
  Widget build(BuildContext context) {
    final battery = state['battery'] as int?;
    final charging = state['charging'] == true;
    final free = state['freeBytes'] as int?;
    final thermal = state['thermal'];
    final lowBattery = !charging && battery != null && battery <= 20;
    final lowStorage = free != null && free < 500000000;
    final recording = state['mode'] == 'recording' || state['mode'] == 'paused';
    final short = estimate != null && estimate!.seconds <= 60;
    final critical = thermal == 'critical';
    final warning = switch (thermal) {
      'critical' =>
        recording
            ? 'Critical heat. Finish now and let the phone cool.'
            : 'Critical heat. Close the camera and let the phone cool.',
      'serious' =>
        recording
            ? 'Phone is hot. Finish soon and let it cool.'
            : 'Phone is hot. Let it cool before recording.',
      _ when lowStorage =>
        recording
            ? 'Low storage. Finish soon to save this scan.'
            : 'Low storage. Free up space before recording.',
      _ when lowBattery => 'Low battery. Connect power soon.',
      _ when short => 'Recording limit approaching. Finish soon.',
      _ => null,
    };

    Widget metric(IconData icon, String label, bool alert) {
      final color = alert ? Colors.amber : Colors.white;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 3),
          Text(label, style: TextStyle(color: color, fontSize: 12)),
        ],
      );
    }

    return Container(
      margin: const EdgeInsets.only(top: 6, bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: ink.withValues(alpha: .89),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 4,
            children: [
              metric(
                charging
                    ? Icons.battery_charging_full
                    : lowBattery
                    ? Icons.battery_alert
                    : Icons.battery_std,
                battery == null ? 'Battery —' : '$battery%',
                lowBattery,
              ),
              metric(
                Icons.storage,
                free == null ? 'Space —' : _space(free),
                lowStorage,
              ),
              if (recording)
                metric(
                  Icons.timelapse,
                  estimate == null ? 'Estimating…' : _time(estimate!),
                  short,
                ),
              if (thermal == 'fair') metric(Icons.thermostat, 'Warm', false),
            ],
          ),
          if (warning != null)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  warning,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: critical ? const Color(0xffff8585) : Colors.amber,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
