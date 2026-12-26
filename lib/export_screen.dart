import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'main.dart';
import 'scan_export.dart';

void _convert((String, String, ExportFormat, bool, int?, SendPort) request) {
  final (source, output, format, compressE57, freeBytes, port) = request;
  try {
    final partial = exportCloud(
      File(source),
      File(output),
      format,
      compressE57: compressE57,
      freeBytes: freeBytes,
      onProgress: port.send,
    );
    port.send(partial);
  } on FormatException catch (error) {
    port.send(error.message);
  } on FileSystemException {
    port.send(
      'Could not export this scan. Check available storage and try again.',
    );
  }
}

class ExportScreen extends StatefulWidget {
  const ExportScreen({super.key, required this.scan});
  final Map scan;

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends State<ExportScreen> {
  static const library = MethodChannel('arhscan/library');
  String get name => widget.scan['name'] as String;
  Isolate? worker;
  ExportFormat? active;
  bool compressE57 = true;
  int progress = 0;
  String? failure;

  @override
  void dispose() {
    worker?.kill(priority: Isolate.immediate);
    super.dispose();
  }

  // Auto-Lock would suspend the app and stall a long conversion.
  Future<void> keepAwake(bool on) async {
    try {
      await library.invokeMethod<void>('keepAwake', on);
    } on PlatformException {
      // The export still works while the screen stays on.
    }
  }

  Future<bool> convert(String path, String output, ExportFormat format) async {
    final messages = ReceivePort();
    try {
      await keepAwake(true);
      final free = await library.invokeMethod<int>('freeSpace');
      if (!mounted) return false;
      final port = messages.sendPort;
      worker = await Isolate.spawn(
        _convert,
        (path, output, format, compressE57, free, port),
        onError: port,
        onExit: port,
      );
      if (!mounted) worker!.kill(priority: Isolate.immediate);
      await for (final message in messages) {
        if (!mounted) return false;
        if (message is int) {
          setState(() => progress = message);
        } else if (message is bool) {
          return message;
        } else {
          throw FormatException(
            message is String ? message : 'Could not convert this scan.',
          );
        }
      }
      throw const FormatException('Export stopped.');
    } finally {
      messages.close();
      worker = null;
      await keepAwake(false);
    }
  }

  Future<void> export(ExportFormat format) async {
    if (active != null) return;
    final route = ModalRoute.of(context)!;
    setState(() {
      active = format;
      progress = 0;
      failure = null;
    });
    Directory? temp;
    try {
      final args = {...widget.scan};
      if (format != ExportFormat.arhscan) {
        final path = await library.invokeMethod<String>(
          'previewPath',
          widget.scan,
        );
        if (!route.isCurrent || path == null) return;
        temp = await Directory.systemTemp.createTemp('arhscan-export-');
        if (!route.isCurrent) return;
        final stem = name.substring(0, name.lastIndexOf('.'));
        final output = '${temp.path}/$stem.${format.name}';
        final partial = await convert(path, output, format);
        if (!mounted || !route.isCurrent) return;
        if (partial) {
          final proceed = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Incomplete recording'),
              content: const Text(
                'Some frames are damaged or incomplete and were skipped. Export the remaining points?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Export'),
                ),
              ],
            ),
          );
          if (!route.isCurrent || proceed != true) return;
        }
        args['exportPath'] = output;
      }
      final completed = await library.invokeMethod<bool>('share', args);
      if (mounted && route.isCurrent && completed == true) {
        Navigator.pop(context);
      }
    } on PlatformException catch (error) {
      if (!mounted || !route.isCurrent) return;
      if (error.code == 'missing') {
        Navigator.pop(context, error.message ?? 'Recording unavailable.');
      } else {
        failure = error.message ?? 'Could not share this scan.';
      }
    } on FormatException catch (error) {
      failure = error.message;
    } on FileSystemException {
      failure =
          'Could not create an export. Check available storage and try again.';
    } on IsolateSpawnException {
      failure = 'Could not start the export. Try again.';
    } finally {
      if (temp != null) {
        try {
          await temp.delete(recursive: true);
        } on FileSystemException {
          // iOS also clears temporary files.
        }
      }
      if (mounted) setState(() => active = null);
    }
  }

  Widget option(ExportFormat format, IconData icon, String description) {
    final converting = active == format && format != ExportFormat.arhscan;
    final tile = ListTile(
      enabled: active == null,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      leading: Icon(icon, color: mint),
      title: Text(
        format.name.toUpperCase(),
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: converting
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Preparing… $progress%'),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: progress / 100),
              ],
            )
          : Text(description, style: const TextStyle(color: muted)),
      trailing: const Icon(Icons.chevron_right),
      onTap: active == null ? () => export(format) : null,
    );
    return Card(
      color: panel,
      margin: const EdgeInsets.only(bottom: 12),
      child: format == ExportFormat.e57
          ? Column(
              children: [
                tile,
                const Divider(height: 1, indent: 16, endIndent: 16),
                SwitchListTile.adaptive(
                  title: const Text(
                    'Compress E57',
                    style: TextStyle(fontSize: 14),
                  ),
                  value: compressE57,
                  onChanged: active == null
                      ? (value) => setState(() => compressE57 = value)
                      : null,
                ),
              ],
            )
          : tile,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Export scan')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(name, style: const TextStyle(color: muted)),
          const SizedBox(height: 22),
          Text(
            'Choose a format',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          option(
            ExportFormat.e57,
            Icons.view_in_ar,
            compressE57
                ? 'Color point cloud · 1 mm precision'
                : 'Color point cloud · Full precision',
          ),
          option(
            ExportFormat.las,
            Icons.grain,
            'LiDAR point cloud with RGB color',
          ),
          option(
            ExportFormat.arhscan,
            Icons.inventory_2_outlined,
            'Original frames may include points behind glass',
          ),
          if (failure != null)
            Text(
              failure!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
  );
}
