import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'capture.dart';
import 'main.dart';

class ScanHome extends StatefulWidget {
  const ScanHome({super.key});

  @override
  State<ScanHome> createState() => _ScanHomeState();
}

class _ScanHomeState extends State<ScanHome> {
  static const library = MethodChannel('arhscan/library');
  bool scanning = false;
  bool exporting = false;

  void showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> exportScan() async {
    if (scanning || exporting) return;
    setState(() => exporting = true);
    try {
      final rows = await library.invokeListMethod<Object?>('list') ?? [];
      final scans = rows
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      if (!mounted) return;
      final selected = await showDialog<String>(
        context: context,
        builder: (context) => _SavedScans(scans: scans),
      );
      if (mounted && selected != null) {
        await library.invokeMethod<void>('share', selected);
      }
    } on PlatformException catch (error) {
      if (mounted) {
        showMessage(error.message ?? 'Could not open the saved scan.');
      }
    } catch (_) {
      if (mounted) {
        showMessage(
          'Could not access saved scans. Try Files → On My iPhone → Arhscan.',
        );
      }
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (scanning) {
      return Capture(
        onExit: (message) {
          if (!mounted) return;
          setState(() => scanning = false);
          if (message != null) showMessage(message);
        },
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Container(
              key: const ValueKey('scan-menu'),
              constraints: const BoxConstraints(maxWidth: 380),
              padding: const EdgeInsets.fromLTRB(22, 32, 22, 26),
              decoration: BoxDecoration(
                color: panel,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: line),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.view_in_ar_rounded, size: 54, color: mint),
                  const SizedBox(height: 12),
                  const Text(
                    'Arhscan',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -1,
                    ),
                  ),
                  const SizedBox(height: 5),
                  const Text(
                    'LiDAR scanner',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: muted, fontSize: 15),
                  ),
                  const SizedBox(height: 30),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 54),
                    ),
                    onPressed: exporting
                        ? null
                        : () {
                            ScaffoldMessenger.of(context).hideCurrentSnackBar();
                            setState(() => scanning = true);
                          },
                    icon: const Icon(Icons.add),
                    label: const Text('New Scan'),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 54),
                    ),
                    onPressed: exporting ? null : exportScan,
                    icon: const Icon(Icons.ios_share),
                    label: const Text('Export Scan'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SavedScans extends StatelessWidget {
  const _SavedScans({required this.scans});
  final List<Map<String, dynamic>> scans;

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.all(18),
    title: const Text('Export Scan', textAlign: TextAlign.center),
    contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
    content: scans.isEmpty
        ? const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'No saved scans yet. Finish a new scan to export it.',
              textAlign: TextAlign.center,
            ),
          )
        : SizedBox(
            width: 380,
            height: MediaQuery.sizeOf(context).height * .48,
            child: ListView.separated(
              itemCount: scans.length,
              separatorBuilder: (_, _) => const Divider(height: 1, color: line),
              itemBuilder: (context, index) {
                final scan = scans[index];
                final name = scan['name'] as String;
                final time = DateTime.fromMillisecondsSinceEpoch(
                  scan['modified'] as int,
                );
                final locale = MaterialLocalizations.of(context);
                final date = locale.formatShortDate(time);
                final hour = locale.formatTimeOfDay(
                  TimeOfDay.fromDateTime(time),
                  alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(
                    context,
                  ),
                );
                final mb = ((scan['bytes'] as int) / 1000000).toStringAsFixed(
                  1,
                );
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  title: Text(
                    name,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  subtitle: Text(
                    '$date · $hour · $mb MB',
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                  trailing: const Icon(Icons.ios_share, color: mint, size: 19),
                  onTap: () => Navigator.of(context).pop(name),
                );
              },
            ),
          ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
    ],
  );
}
