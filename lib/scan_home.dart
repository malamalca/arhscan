import 'package:flutter/material.dart';

import 'about.dart';
import 'capture.dart';
import 'main.dart';
import 'saved_scans.dart';

class ScanHome extends StatefulWidget {
  const ScanHome({super.key});

  @override
  State<ScanHome> createState() => _ScanHomeState();
}

class _ScanHomeState extends State<ScanHome> {
  bool scanning = false;
  Set<int> previousMarkers = const {};

  void showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (scanning) {
      return Capture(
        previousMarkers: previousMarkers,
        onSavedMarkers: (ids) => previousMarkers = ids,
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
                    'LidarScan',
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
                    onPressed: () {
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
                    onPressed: () {
                      ScaffoldMessenger.of(context).hideCurrentSnackBar();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const SavedScans(),
                        ),
                      );
                    },
                    icon: const Icon(Icons.folder_outlined),
                    label: const Text('Saved Scans'),
                  ),
                  const SizedBox(height: 10),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: muted,
                      minimumSize: const Size(0, 44),
                    ),
                    onPressed: () {
                      ScaffoldMessenger.of(context).hideCurrentSnackBar();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => const About()),
                      );
                    },
                    child: const Text('Privacy & About'),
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
