import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'cloud.dart';

// The processor prepares this small sample when it reconstructs the scan.
const defaultPreviewPoints = 80000;

int previewSize(int total, int limit) => limit == 0 ? total : min(total, limit);

Future<Cloud> loadDesktopPreview(
  Directory folder,
  Map<String, dynamic> info,
  int limit, {
  required bool tagged,
}) => Isolate.run(() {
  final int total = info['points'];
  final size = previewSize(total, limit);
  final cached = size == defaultPreviewPoints && size < total;
  final records = cached ? size : total;
  Uint8List read(String name, int stride) {
    final bytes = File.fromUri(folder.uri.resolve(name)).readAsBytesSync();
    if (bytes.length != records * stride) {
      throw const FormatException('Incomplete point cache. Reopen the scan.');
    }
    return bytes;
  }

  final points = read(cached ? 'preview.bin' : 'points.bin', 16);
  final sources = tagged
      ? read(cached ? 'sources.bin' : 'point-sources.bin', 2)
      : null;
  if (size == records) return Cloud(info, points, sources: sources);

  // Voxel order is spatial. Jitter one pick in each disjoint interval to
  // cover the whole cloud without regular stripes or duplicate samples.
  final random = Random(42);
  final input = Uint32List.sublistView(points);
  final sample = Uint32List(size * 4);
  final ids = sources == null ? null : Uint16List.sublistView(sources);
  final sampleIds = ids == null ? null : Uint16List(size);
  var start = 0;
  for (var i = 0; i < size; i++) {
    final end = (i + 1) * total ~/ size;
    final index = start + random.nextInt(end - start);
    sample.setRange(i * 4, i * 4 + 4, input, index * 4);
    if (ids != null) sampleIds![i] = ids[index];
    start = end;
  }
  return Cloud(
    info,
    sample.buffer.asUint8List(),
    sources: sampleIds?.buffer.asUint8List(),
  );
});
