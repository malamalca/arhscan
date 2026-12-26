import 'package:flutter/material.dart';

import 'main.dart';

/// Keep in step with docs/privacy.html, the public copy linked from the App Store.
const privacyPolicy = [
  (
    'No data collection',
    'LidarScan has no account, ads, analytics or tracking. It does not connect to '
        'the internet, and the developer receives none of your data.',
  ),
  (
    'Camera and LiDAR',
    'The camera and LiDAR scanner turn on only after you tap New Scan. LidarScan '
        'uses them to show the preview and to record depth, color and camera '
        'position. Recordings can show private rooms, objects or people. Ask for '
        'permission before scanning other people or their property.',
  ),
  (
    'Where scans are kept',
    'Scans are saved in the LidarScan folder on this iPhone, which you can open in '
        'the Files app. They may be included in your iPhone backups, depending on '
        'your settings.',
  ),
  (
    'Sharing and deleting',
    'A scan leaves this iPhone only when you share, copy or back it up. The app '
        'or service you choose then handles it under its own terms. Delete scans '
        'in Saved Scans or Files. Deleting the app deletes the scans stored in it.',
  ),
  (
    'Camera access',
    'You can turn camera access off for LidarScan at any time in iPhone Settings. '
        'Saved scans remain available.',
  ),
];

class About extends StatelessWidget {
  const About({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Privacy & About')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(22),
        children: [
          const Text(
            'Privacy policy',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
          ),
          for (final (title, body) in privacyPolicy) ...[
            const SizedBox(height: 20),
            Text(
              title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(body, style: const TextStyle(color: muted, height: 1.45)),
          ],
          const SizedBox(height: 28),
          const Divider(height: 1),
          const SizedBox(height: 20),
          const Text(
            'Measurements are approximate. Do not rely on them for construction, '
            'structural or safety decisions.',
            style: TextStyle(color: muted, height: 1.45),
          ),
          const SizedBox(height: 14),
          const SelectableText(
            'For help, email lidarscan@arhim.si.',
            style: TextStyle(color: muted, height: 1.45),
          ),
          const SizedBox(height: 20),
          OutlinedButton(
            onPressed: () =>
                showLicensePage(context: context, applicationName: 'LidarScan'),
            child: const Text('Open-source licenses'),
          ),
        ],
      ),
    ),
  );
}
