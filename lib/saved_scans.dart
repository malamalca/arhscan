import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'export_screen.dart';
import 'main.dart';
import 'scan_viewer.dart';

enum _Action { view, export, delete }

class SavedScans extends StatefulWidget {
  const SavedScans({super.key});

  @override
  State<SavedScans> createState() => _SavedScansState();
}

class _SavedScansState extends State<SavedScans> {
  static const library = MethodChannel('arhscan/library');
  late final AppLifecycleListener lifecycle;
  late Future<List<Map>> scans;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    scans = load();
    lifecycle = AppLifecycleListener(onResume: refresh);
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  Future<List<Map>> load() async =>
      await library.invokeListMethod<Map>('list') ?? [];

  void refresh() {
    setState(() {
      scans = load();
    });
  }

  Future<void> exportScan(Map scan) async {
    final missing = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => ExportScreen(scan: scan)));
    if (!mounted || missing == null) return;
    refresh();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(missing)));
  }

  Future<void> actOnScan(Map scan, _Action action) async {
    if (busy) return;
    final name = scan['name'] as String;
    setState(() => busy = true);
    try {
      if (action == _Action.view) {
        final path = await library.invokeMethod<String>('previewPath', scan);
        if (!mounted || path == null) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ScanViewer(
              name: name,
              path: path,
              onExport: () => exportScan(scan),
            ),
          ),
        );
      } else if (action == _Action.delete) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: const Text('Delete scan?'),
            content: Text(
              '“$name” will be permanently deleted from this device. This cannot be undone.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
        await library.invokeMethod<void>('delete', scan);
        if (mounted) refresh();
      } else {
        await exportScan(scan);
      }
    } on PlatformException catch (error) {
      if (!mounted) return;
      if (error.code == 'missing') refresh();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(error.message ?? 'Could not access the scan.'),
          ),
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Saved Scans'),
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: busy ? null : refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: FutureBuilder<List<Map>>(
        future: scans,
        builder: (context, snapshot) {
          // Keep the list and its scroll position during a refresh.
          if (snapshot.connectionState != ConnectionState.done &&
              !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: TextButton.icon(
                onPressed: refresh,
                icon: const Icon(Icons.refresh),
                label: const Text('Could not load scans. Try again'),
              ),
            );
          }
          final files = snapshot.requireData;
          if (files.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No saved scans yet.\nFinish a scan to see it here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted),
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: files.length,
            separatorBuilder: (_, _) => const Divider(height: 1, color: line),
            itemBuilder: (context, index) {
              final scan = files[index];
              final name = scan['name'] as String;
              final time = DateTime.fromMillisecondsSinceEpoch(
                scan['modified'] as int,
              );
              final locale = MaterialLocalizations.of(context);
              final date = locale.formatShortDate(time);
              final hour = TimeOfDay.fromDateTime(time).format(context);
              final mb = ((scan['bytes'] as int) / 1000000).toStringAsFixed(1);
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(vertical: 6),
                enabled: !busy,
                title: Text(
                  name,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                  ),
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$date · $hour · $mb MB',
                      style: const TextStyle(color: muted, fontSize: 13),
                    ),
                    const SizedBox(height: 4),
                    const Row(
                      children: [
                        Icon(Icons.view_in_ar, size: 15, color: mint),
                        SizedBox(width: 5),
                        Text(
                          'View in 3D',
                          style: TextStyle(color: mint, fontSize: 13),
                        ),
                      ],
                    ),
                  ],
                ),
                onTap: busy ? null : () => actOnScan(scan, _Action.view),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Export $name',
                      icon: const Icon(Icons.ios_share),
                      color: mint,
                      onPressed: busy
                          ? null
                          : () => actOnScan(scan, _Action.export),
                    ),
                    IconButton(
                      tooltip: 'Delete $name',
                      icon: const Icon(Icons.delete_outline),
                      color: Theme.of(context).colorScheme.error,
                      onPressed: busy
                          ? null
                          : () => actOnScan(scan, _Action.delete),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    ),
  );
}
