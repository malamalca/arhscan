import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'cloud.dart';
import 'clip_panel.dart';
import 'desktop_preview.dart';
import 'alignment.dart';
import 'main.dart';
import 'recent_scans.dart';

class Studio extends StatefulWidget {
  const Studio({super.key});
  @override
  State<Studio> createState() => _StudioState();
}

class _StudioState extends State<Studio> {
  static const dialogs = MethodChannel('arhscan/dialogs');
  // Standard Flutter Windows build layout: build/windows/x64/runner/Release.
  late final root = File(
    Platform.resolvedExecutable,
  ).parent.parent.parent.parent.parent.parent.path;
  Directory? cache;
  String? path, error, busy;
  int spacing = 20, confidence = 1, range = 4, balanced = 1;
  int previewLimit = defaultPreviewPoints;
  Cloud? cloud;
  ClipBox? clip;
  int clipAxis = 2;
  bool editClip = false, exportClip = false;
  ScanSet? aligned, retry;
  Map<String, dynamic>? metadata;
  Map<String, dynamic>? get report => metadata?['alignment'];
  late final AppLifecycleListener life;
  bool closing = false;
  final recent = RecentScans.forUser();

  @override
  void initState() {
    super.initState();
    life = AppLifecycleListener(
      onExitRequested: () async {
        if (busy != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Finish processing before closing LidarScan.'),
            ),
          );
          return AppExitResponse.cancel;
        }
        closing = true;
        final old = cache;
        cache = null;
        if (old != null && await old.exists()) {
          try {
            await old.delete(recursive: true);
          } on FileSystemException {
            /* OS temp cleanup */
          }
        }
        return AppExitResponse.exit;
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        load(null);
      }
    });
  }

  @override
  void dispose() {
    life.dispose();
    cache?.delete(recursive: true);
    super.dispose();
  }

  Future<String> run(List<String> args, {String script = 'scan'}) async {
    final python = '$root\\.venv\\Scripts\\python.exe';
    if (!File(python).existsSync()) {
      throw Exception(
        'Run Setup Windows.cmd in the LidarScan project. Keep the executable in its build folder.',
      );
    }
    final r = await Process.run(
      python,
      ['-I', '-X', 'utf8', '$root\\processor\\$script.py', ...args],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (r.exitCode != 0) {
      if (r.stderr.toString().contains('ModuleNotFoundError')) {
        throw Exception(
          'Run Setup Windows.cmd to install the alignment packages.',
        );
      }
      throw Exception((r.stderr as String).trim());
    }
    return r.stdout;
  }

  Future<void> guard(String status, Future<void> Function() action) async {
    if (busy != null || closing) {
      return;
    }
    setState(() {
      busy = status;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(() => error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) {
        setState(() => busy = null);
      }
    }
  }

  Future<void> open() async {
    try {
      final file = await dialogs.invokeMethod<String>('open');
      if (file != null && mounted) {
        await load(file, remember: true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = e.toString());
      }
    }
  }

  Future<void> align() async {
    final chosen = await showDialog<ScanSet>(
      context: context,
      builder: (_) => AlignDialog(
        initial:
            retry ?? aligned ?? (files: <String>[?path], requireMarkers: false),
        pick: () => dialogs.invokeListMethod<String>('scans'),
      ),
    );
    if (!mounted || chosen == null) return;
    retry = chosen;
    await load(chosen.files.first, scans: chosen);
    if (mounted && error == null && report != null) await showReport();
  }

  Future<void> showReport() async {
    final saveReport = await showDialog<bool>(
      context: context,
      builder: (_) => AlignmentReport(report!),
    );
    if (!mounted || saveReport != true) return;
    await guard('Saving alignment report', () async {
      final output = await dialogs.invokeMethod<String>('json');
      if (output == null) return;
      if (!output.toLowerCase().endsWith('.json')) {
        throw Exception('Choose a .json filename.');
      }
      await File('${cache!.path}\\alignment.json').copy(output);
    });
  }

  Future<void> load(
    String? input, {
    ScanSet? scans,
    bool remember = false,
    int? mm,
    int? q,
    int? distance,
    int? color,
  }) => guard(scans == null ? 'Processing frames' : 'Aligning scans', () async {
    final target = await Directory.systemTemp.createTemp('LidarScan-');
    final source = input ?? '${target.path}\\Demo.arhscan';
    final newSpacing = mm ?? spacing,
        newConfidence = q ?? confidence,
        newRange = distance ?? range,
        newBalance = color ?? balanced;
    try {
      if (input != null && !await File(input).exists()) {
        throw Exception(
          'This recording is unavailable. Reconnect its drive or use Open scan to locate it.\n\n$input',
        );
      }
      if (input == null) {
        await run(['demo', source]);
      }
      final meta = jsonDecode(
        await run([
          if (scans == null) ...[
            'process',
            source,
          ] else ...[
            ...scans.files,
            if (scans.requireMarkers) '--require-markers',
          ],
          '--folder',
          target.path,
          '--mm',
          '$newSpacing',
          '--range',
          '$newRange',
          '--confidence',
          '$newConfidence',
          '--color',
          newBalance == 1 ? 'balanced' : 'original',
        ], script: scans == null ? 'scan' : 'align'),
      );
      final result = await loadDesktopPreview(
        target,
        meta,
        previewLimit,
        tagged: (scans?.files.length ?? 0) > 1,
      );
      if (!mounted) {
        return;
      }
      final old = cache;
      final sameScan =
          mm != null || q != null || distance != null || color != null;
      setState(() {
        if (sameScan && clip != null) {
          clip = clip!.rebase(result);
          if (!clip!.active) exportClip = false;
        } else {
          clip = ClipBox(result);
          clipAxis = 2;
          editClip = exportClip = false;
        }
        path = input;
        aligned = scans;
        metadata = meta;
        retry = null;
        cloud = result;
        cache = target;
        spacing = newSpacing;
        confidence = newConfidence;
        range = newRange;
        balanced = newBalance;
      });
      if (remember && input != null) {
        try {
          await recent.save([input, ...await recent.read()]);
        } on FileSystemException {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Scan opened. Could not save recent files.'),
              ),
            );
          }
        }
      }
      if (old != null) {
        await old.delete(recursive: true);
      }
    } finally {
      if (cache != target) {
        await target.delete(recursive: true);
      }
    }
  });
  Future<void> changePreview(int limit) => guard('Loading preview', () async {
    final current = cloud!;
    if (previewSize(current.count, limit) == current.rgb.length) {
      setState(() => previewLimit = limit);
      return;
    }
    final next = await loadDesktopPreview(
      cache!,
      metadata!,
      limit,
      tagged: current.byScan != null,
    );
    if (!mounted) return;
    final nextClip = clip!.rebase(next);
    setState(() {
      cloud = next;
      clip = nextClip;
      previewLimit = limit;
    });
  });

  Future<void> save(String type) => guard(
    'Exporting ${type.toUpperCase()}',
    () async {
      final output = await dialogs.invokeMethod<String>(type);
      if (output == null) {
        return;
      }
      if (!output.toLowerCase().endsWith('.$type')) {
        throw Exception('Choose a .$type filename.');
      }
      final clipped = exportClip && clip?.active == true;
      final saved = jsonDecode(
        await run([
          'export',
          output,
          '--folder',
          cache!.path,
          if (clipped) clip!.exportArgument,
        ]),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved ${number(saved["points"])} points to $output'),
            duration: const Duration(seconds: 6),
          ),
        );
      }
    },
  );
  String number(int value) => value.toString().replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]},',
  );
  Widget heading(String text) => Text(
    text,
    style: const TextStyle(
      color: muted,
      fontSize: 11,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.55,
    ),
  );
  Widget options(
    String name,
    int selected,
    Map<int, String> choices,
    void Function(int) onTap,
  ) => Padding(
    padding: const EdgeInsets.only(top: 9),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(name, style: const TextStyle(fontSize: 13)),
        const SizedBox(height: 7),
        DecoratedBox(
          decoration: BoxDecoration(
            color: ink,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              for (final option in choices.entries)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                        backgroundColor: selected == option.key
                            ? const Color(0xff26443f)
                            : Colors.transparent,
                        foregroundColor: selected == option.key ? mint : muted,
                      ),
                      onPressed: busy != null
                          ? null
                          : () {
                              if (selected != option.key) {
                                onTap(option.key);
                              }
                            },
                      child: Text(
                        option.value,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
  Widget sidebar() {
    final c = cloud;
    final box = clip;
    return Material(
      color: panel,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          heading(path == null ? 'SYNTHETIC SAMPLE' : 'CAPTURE'),
          const SizedBox(height: 6),
          Text(
            (aligned?.files.length ?? 0) > 1
                ? 'Building · ${aligned!.files.length} scans'
                : path == null
                ? 'Studio room'
                : File(path!).uri.pathSegments.last,
            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w600),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 12),
          if (c != null) ...[
            Text(
              '${number(c.count)} points   ·   ${number(c.frames)} frames',
              style: const TextStyle(color: mint, fontSize: 14),
            ),
            const SizedBox(height: 10),
            Text(
              'XYZ   ${List.generate(3, (i) => (c.high[i] - c.low[i]).toStringAsFixed(2)).join(" × ")} m',
              style: const TextStyle(color: muted, fontSize: 13),
            ),
            if (c.partial)
              const Text(
                'Damaged or incomplete frames skipped.',
                style: TextStyle(color: Colors.amber),
              ),
            options(
              'Preview points  ·  ${number(c.rgb.length)} loaded',
              previewLimit,
              {
                defaultPreviewPoints: '80k',
                250000: '250k',
                1000000: '1M',
                0: 'All',
              },
              changePreview,
            ),
          ],
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: busy == null ? align : null,
            icon: const Icon(Icons.layers_outlined, color: mint),
            label: const Text('Align scans'),
          ),
          if (report != null)
            TextButton(
              onPressed: busy == null ? showReport : null,
              child: const Text('Alignment report'),
            ),
          if (box != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: busy != null
                  ? null
                  : () => setState(() => editClip = !editClip),
              icon: Icon(
                Icons.content_cut,
                color: box.active || editClip ? mint : muted,
              ),
              label: Row(
                children: [
                  const Expanded(child: Text('Clipping planes')),
                  Icon(editClip ? Icons.expand_less : Icons.expand_more),
                ],
              ),
            ),
            if (box.active || editClip)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '${number(box.count)} / ${number(c!.rgb.length)} preview points inside',
                  style: TextStyle(
                    fontSize: 13,
                    color: box.count == 0 ? Colors.amber : mint,
                  ),
                ),
              ),
            if (editClip)
              AbsorbPointer(
                absorbing: busy != null,
                child: ClipPanel(
                  box: box,
                  axis: clipAxis,
                  onAxis: (i) => setState(() => clipAxis = i),
                  onChanged: (next) => setState(() {
                    clip = next;
                    if (!next.active) exportClip = false;
                  }),
                ),
              ),
          ],
          const Divider(height: 22, color: line),
          heading('RECONSTRUCTION'),
          options('Point color', balanced, {
            1: 'Balanced',
            0: 'Original',
          }, (i) => load(path, scans: aligned, color: i)),
          options('Voxel spacing', spacing, {
            5: '5 mm',
            10: '10 mm',
            20: '20 mm',
            30: '30 mm',
            50: '50 mm',
          }, (i) => load(path, scans: aligned, mm: i)),
          options('Maximum depth', range, {
            2: '2 m',
            3: '3 m',
            4: '4 m',
            5: '5 m',
          }, (i) => load(path, scans: aligned, distance: i)),
          options('Depth confidence', confidence, {
            1: 'Medium + high',
            2: 'High only',
          }, (i) => load(path, scans: aligned, q: i)),
          const Divider(height: 22, color: line),
          if (box?.active == true)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text(
                'Export clipped region only',
                style: TextStyle(fontSize: 14),
              ),
              value: exportClip,
              onChanged: busy != null
                  ? null
                  : (v) => setState(() => exportClip = v!),
            ),
          FilledButton.icon(
            onPressed: c == null || busy != null ? null : () => save('e57'),
            icon: const Icon(Icons.file_download_outlined),
            label: const Text('Export E57'),
          ),
          const SizedBox(height: 9),
          OutlinedButton(
            onPressed: c == null || busy != null ? null : () => save('ply'),
            child: const Text('Export binary PLY'),
          ),
          const SizedBox(height: 12),
          Text(
            '${exportClip ? "Clipped region" : "Full cloud"}   /   Meters   /   Z up',
            textAlign: TextAlign.center,
            style: const TextStyle(color: muted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 680;
        final view = Stack(
          fit: StackFit.expand,
          children: [
            if (cloud != null)
              Viewer(
                cloud!,
                key: ValueKey(path),
                clip: clip,
                guideAxis: editClip ? clipAxis : null,
              ),
            if (busy != null)
              ColoredBox(
                color: ink.withValues(alpha: .76),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 16),
                      Text('$busy…'),
                    ],
                  ),
                ),
              ),
            if (error != null)
              Center(
                child: Card(
                  color: panel,
                  child: Container(
                    padding: const EdgeInsets.all(22),
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.error_outline, color: Colors.amber),
                          const SizedBox(height: 10),
                          SelectableText(error!),
                          if (cloud != null)
                            TextButton(
                              onPressed: () => setState(() => error = null),
                              child: const Text('Keep previous cloud'),
                            ),
                          TextButton(
                            onPressed: () => load(null),
                            child: const Text('Load sample'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
        return Column(
          children: [
            Container(
              height: 68,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: const BoxDecoration(
                color: panel,
                border: Border(bottom: BorderSide(color: line)),
              ),
              child: Row(
                children: [
                  const Brand(),
                  if (box.maxWidth > 750) ...[
                    const SizedBox(width: 20),
                    heading('POINT CLOUD STUDIO'),
                  ],
                  const Spacer(),
                  if (path != null && box.maxWidth > 590)
                    TextButton(
                      onPressed: busy == null ? () => load(null) : null,
                      child: const Text('Load sample'),
                    ),
                  RecentButton(
                    store: recent,
                    compact: box.maxWidth < 550,
                    busy: busy != null,
                    onOpen: (file) => load(file, remember: true),
                  ),
                  const SizedBox(width: 8),
                  if (box.maxWidth < 370)
                    IconButton(
                      onPressed: busy == null ? open : null,
                      tooltip: 'Open scan',
                      icon: const Icon(Icons.folder_open_outlined, color: mint),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: busy == null ? open : null,
                      icon: const Icon(
                        Icons.folder_open_outlined,
                        size: 20,
                        color: mint,
                      ),
                      label: const Text('Open scan'),
                    ),
                ],
              ),
            ),
            Expanded(
              child: compact
                  ? Column(
                      children: [
                        Expanded(child: view),
                        Expanded(child: sidebar()),
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(child: view),
                        SizedBox(width: 320, child: sidebar()),
                      ],
                    ),
            ),
          ],
        );
      },
    ),
  );
}
