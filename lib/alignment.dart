import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'main.dart';

typedef ScanSet = ({List<String> files, bool requireMarkers});

Color scanColor(int index) =>
    HSVColor.fromAHSV(1, (164 + index * 137.508) % 360, .68, 1).toColor();

class AlignDialog extends StatefulWidget {
  const AlignDialog({super.key, required this.initial, required this.pick});
  final ScanSet initial;
  final Future<List<String>?> Function() pick;

  @override
  State<AlignDialog> createState() => _AlignDialogState();
}

class _AlignDialogState extends State<AlignDialog> {
  late final files = [...widget.initial.files];
  late bool requireMarkers = widget.initial.requireMarkers;
  String? warning;

  Future<void> add() async {
    try {
      final picked = await widget.pick();
      if (picked == null || !mounted) return;
      final seen = files.map((e) => e.toLowerCase()).toSet();
      setState(() {
        final before = files.length;
        files.addAll(picked.where((e) => seen.add(e.toLowerCase())));
        warning = files.length - before == picked.length
            ? null
            : 'Skipped files already in this list.';
      });
    } on PlatformException catch (error) {
      if (mounted) setState(() => warning = error.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Align scans'),
    scrollable: true,
    content: SizedBox(
      width: 540,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Check one recording for return passes or join several rooms. The first file sets the building origin.',
          ),
          const SizedBox(height: 12),
          for (int i = 0; i < files.length; i++)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.circle, size: 14, color: scanColor(i)),
              title: Tooltip(
                message: files[i],
                child: Text(
                  '${i + 1}. ${File(files[i]).uri.pathSegments.last}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Move up',
                    onPressed: i == 0
                        ? null
                        : () => setState(
                            () => files.insert(i - 1, files.removeAt(i)),
                          ),
                    icon: const Icon(Icons.arrow_upward, size: 19),
                  ),
                  IconButton(
                    tooltip: 'Remove from list',
                    onPressed: () => setState(() => files.removeAt(i)),
                    icon: const Icon(Icons.close, size: 19),
                  ),
                ],
              ),
            ),
          OutlinedButton.icon(
            onPressed: add,
            icon: const Icon(Icons.add),
            label: const Text('Add recordings'),
          ),
          if (warning != null)
            Text(warning!, style: const TextStyle(color: Colors.amber)),
          if (files.length > 1)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: requireMarkers,
              onChanged: (enabled) => setState(() => requireMarkers = enabled!),
              title: const Text('Require shared markers between scans'),
            ),
          const SizedBox(height: 10),
          const Text(
            'Use fixed ArUco 4×4 markers in at least two frames per room. Lossless works best. For ICP without markers, start each scan where the previous one ended or started, facing the same features.',
            style: TextStyle(color: muted, fontSize: 13),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: files.isEmpty
            ? null
            : () => Navigator.pop(context, (
                files: files,
                requireMarkers: requireMarkers,
              )),
        child: Text(files.length > 1 ? 'Align building' : 'Check loops'),
      ),
    ],
  );
}

class AlignmentReport extends StatelessWidget {
  const AlignmentReport(this.report, {super.key});
  final Map<String, dynamic> report;

  String match(Map info) {
    final overlap = info['overlap'];
    return "${info['method']}  ·  ${info['rmsMm']} mm RMS${overlap == null ? '' : '  ·  $overlap% overlap'}";
  }

  @override
  Widget build(BuildContext context) {
    final scans = report['scans'] as List;
    return AlertDialog(
      title: const Text('Alignment report'),
      scrollable: true,
      content: SizedBox(
        width: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Processed in ${report['seconds']} s  ·  ${report['settings']['mm']} mm spacing",
              style: const TextStyle(color: mint),
            ),
            for (final (i, scan) in scans.indexed) ...[
              const Divider(height: 26),
              Text(
                "${i + 1}. ${scan['file']}",
                style: TextStyle(
                  color: scanColor(i),
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                "${scan['frames']} frames  ·  ${(scan['bytes'] / 1000000).toStringAsFixed(2)} MB  ·  ArUco IDs ${scan['markers'].isEmpty ? 'none' : scan['markers'].join(', ')}",
              ),
              if (scan['partial'] == true)
                const Text(
                  'Damaged or incomplete frames skipped. If you copied this file, compare its size with the original.',
                  style: TextStyle(color: Colors.amber),
                ),
              if (scan['loops'].isEmpty)
                const Text(
                  'No verified return pass',
                  style: TextStyle(color: muted),
                ),
              for (final loop in scan['loops'])
                Text(
                  "Frames ${loop['first']} → ${loop['second']}  ·  ${loop['offsetMm']} mm offset\n${match(loop)}",
                ),
            ],
            if (scans.length > 1) ...[
              const Divider(height: 26),
              const Text(
                'Room connections',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              for (final link in report['links'])
                Text("${link['first']} ↔ ${link['second']}   ${match(link)}"),
            ],
            const SizedBox(height: 18),
            const Text(
              'RMS measures the fit of marker corners or ICP surface points. Similar rooms can match incorrectly. Inspect joins by scan color and verify independent dimensions.',
              style: TextStyle(color: muted, fontSize: 13),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Save report'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
