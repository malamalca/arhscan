import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'main.dart';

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

  Future<void> actOnScan(Map scan, {required bool delete}) async {
    if (busy) return;
    final name = scan['name'] as String;
    setState(() => busy = true);
    try {
      if (delete) {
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
        await library.invokeMethod<void>('share', name);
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
          if (snapshot.connectionState != ConnectionState.done) {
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
                subtitle: Text(
                  '$date · $hour · $mb MB',
                  style: const TextStyle(color: muted, fontSize: 13),
                ),
                onTap: () => actOnScan(scan, delete: false),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Share $name',
                      icon: const Icon(Icons.ios_share),
                      color: mint,
                      onPressed: busy
                          ? null
                          : () => actOnScan(scan, delete: false),
                    ),
                    IconButton(
                      tooltip: 'Delete $name',
                      icon: const Icon(Icons.delete_outline),
                      color: Theme.of(context).colorScheme.error,
                      onPressed: busy
                          ? null
                          : () => actOnScan(scan, delete: true),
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
