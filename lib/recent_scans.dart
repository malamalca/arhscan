import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'main.dart';

class RecentScans {
  RecentScans(this.storage);
  final File storage;
  static const capacity = 10;

  factory RecentScans.forUser() {
    final local =
        Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
    return RecentScans(File('$local\\Arhscan\\recent-scans.json'));
  }

  static List<String> normalize(Iterable<String> paths) {
    final known = <String>{};
    return paths
        .where((p) {
          final key = p.replaceAll('/', '\\').toLowerCase();
          return key.endsWith('.arhscan') && known.add(key);
        })
        .take(capacity)
        .toList();
  }

  Future<List<String>> read() async {
    try {
      final stored = jsonDecode(await storage.readAsString());
      if (stored is List) return normalize(stored.whereType<String>());
    } on FileSystemException {
      return [];
    } on FormatException {
      return [];
    }
    return [];
  }

  Future<void> save(List<String> paths) async {
    await storage.parent.create(recursive: true);
    final tmp = File('${storage.path}.$pid.tmp');
    await tmp.writeAsString(jsonEncode(normalize(paths)), flush: true);
    await tmp.rename(storage.path);
  }
}

/// Reads the stored paths only. A network volume may be offline, so no scan
/// is touched until the user actually chooses it.
class RecentButton extends StatelessWidget {
  const RecentButton({
    super.key,
    required this.store,
    required this.busy,
    required this.onOpen,
    required this.compact,
  });
  final RecentScans store;
  final bool busy, compact;
  final ValueChanged<String> onOpen;

  Future<void> browse(BuildContext context) async {
    final files = await store.read();
    if (!context.mounted) return;
    final selection = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Recent files'),
        contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        content: SizedBox(
          width: 510,
          child: files.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(14),
                  child: Text(
                    'Open a scan to add it here.',
                    style: TextStyle(color: muted),
                  ),
                )
              : SizedBox(
                  height: (files.length * 76.0).clamp(
                    76.0,
                    MediaQuery.sizeOf(ctx).height * .65 + 76,
                  ),
                  child: ListView.builder(
                    itemCount: files.length,
                    itemBuilder: (context, i) {
                      final file = File(files[i]);
                      return Tooltip(
                        message: files[i],
                        child: ListTile(
                          leading: const Icon(
                            Icons.insert_drive_file_outlined,
                            color: mint,
                          ),
                          title: Text(
                            file.uri.pathSegments.last,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                          subtitle: Text(
                            file.parent.path,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            style: const TextStyle(color: muted),
                          ),
                          trailing: const Icon(Icons.chevron_right, size: 18),
                          onTap: () => Navigator.of(ctx).pop(files[i]),
                        ),
                      );
                    },
                  ),
                ),
        ),
        actions: [
          if (files.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(''),
              child: const Text('Clear history'),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (selection == null || !context.mounted) return;
    if (selection.isNotEmpty) {
      onOpen(selection);
      return;
    }
    try {
      await store.save([]);
    } on FileSystemException {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not clear recent files.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = busy ? null : () => browse(context);
    return compact
        ? IconButton(
            tooltip: 'Recent files',
            onPressed: open,
            icon: const Icon(Icons.history),
          )
        : TextButton.icon(
            onPressed: open,
            icon: const Icon(Icons.history, size: 20),
            label: const Text('Recent files'),
          );
  }
}
