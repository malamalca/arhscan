import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';

import 'cloud.dart';
import 'main.dart';
import 'scan_preview.dart';

void _load((String, SendPort) request) {
  final (path, port) = request;
  try {
    final cloud = readPreview(File(path), onProgress: port.send);
    Isolate.exit(port, cloud);
  } on FormatException catch (error) {
    port.send(error.message);
  } on FileSystemException {
    port.send(
      'Could not read this recording. Refresh Saved Scans and try again.',
    );
  }
}

class ScanViewer extends StatefulWidget {
  const ScanViewer({
    super.key,
    required this.name,
    required this.path,
    required this.onExport,
  });

  final String name, path;
  final VoidCallback onExport;

  @override
  State<ScanViewer> createState() => _ScanViewerState();
}

class _ScanViewerState extends State<ScanViewer> {
  final messages = ReceivePort();
  Isolate? worker;
  int progress = 0;
  Cloud? cloud;
  String? failure;

  @override
  void initState() {
    super.initState();
    messages.listen((message) {
      setState(() {
        if (message is int) {
          progress = message;
          return;
        }
        messages.close();
        if (message is Cloud) {
          cloud = message;
        } else {
          failure = message is String
              ? message
              : 'Could not build the 3D preview.';
        }
      });
    });
    start();
  }

  Future<void> start() async {
    try {
      final port = messages.sendPort;
      worker = await Isolate.spawn(
        _load,
        (widget.path, port),
        onError: port,
        onExit: port,
      );
      if (!mounted) worker!.kill(priority: Isolate.immediate);
    } on IsolateSpawnException {
      if (mounted) setState(() => failure = 'Could not start the 3D viewer.');
    }
  }

  @override
  void dispose() {
    messages.close();
    worker?.kill(priority: Isolate.immediate);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scan = cloud;
    final numbers = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        actions: [
          IconButton(
            tooltip: 'Export',
            onPressed: widget.onExport,
            icon: const Icon(Icons.ios_share, color: mint),
          ),
        ],
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16),
            ),
            if (scan != null)
              Text(
                '${numbers.formatDecimal(scan.count)} preview ${scan.count == 1 ? 'point' : 'points'}'
                ' · ${numbers.formatDecimal(scan.frames)} ${scan.frames == 1 ? 'frame' : 'frames'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: muted),
              ),
          ],
        ),
      ),
      body: SafeArea(
        child: scan == null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (failure == null)
                        LinearProgressIndicator(value: progress / 100)
                      else
                        const Icon(Icons.error_outline, color: Colors.amber),
                      const SizedBox(height: 16),
                      Text(
                        failure ?? 'Building 3D preview… $progress%',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              )
            : Column(
                children: [
                  if (scan.partial)
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text(
                        'Damaged or incomplete frames skipped.',
                        style: TextStyle(color: Colors.amber),
                      ),
                    ),
                  Expanded(child: Viewer(scan, touch: true)),
                ],
              ),
      ),
    );
  }
}
