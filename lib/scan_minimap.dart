import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'main.dart';

/// One snapshot contains ARKit world positions in metres, packed as float4s.
/// The fourth path component marks the start of an independent segment.
class ScanMinimap extends StatefulWidget {
  const ScanMinimap({
    super.key,
    required this.snapshot,
    required this.tracking,
  });

  final Map snapshot;
  final bool tracking;

  @override
  State<ScanMinimap> createState() => _ScanMinimapState();
}

class _ScanMinimapState extends State<ScanMinimap> {
  bool top = false;

  @override
  Widget build(BuildContext context) {
    final points = widget.snapshot['points'];
    final path = widget.snapshot['path'];
    final camera = widget.snapshot['camera'];
    if (points is! Float32List ||
        points.length % 4 != 0 ||
        path is! Float32List ||
        path.isEmpty ||
        path.length % 4 != 0 ||
        camera is! Float32List ||
        camera.length != 8) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Semantics(
        label:
            'Scan minimap, ${top ? "top" : "3D"} view, '
            '${widget.tracking ? "tracking" : "last known position"}',
        button: true,
        child: GestureDetector(
          onTap: () => setState(() => top = !top),
          child: RepaintBoundary(
            child: Container(
              width: 154,
              height: 142,
              decoration: BoxDecoration(
                color: ink.withValues(alpha: .89),
                border: Border.all(
                  color: widget.tracking ? line : Colors.amber,
                ),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CustomPaint(
                    painter: _MapPainter(
                      points,
                      path,
                      camera,
                      top,
                      widget.tracking,
                    ),
                  ),
                  Positioned(
                    top: 5,
                    left: 8,
                    child: Row(
                      children: [
                        Icon(
                          top ? Icons.layers_outlined : Icons.view_in_ar,
                          color: Colors.white,
                          size: 13,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          top ? 'Top' : '3D',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!widget.tracking)
                    const Positioned(
                      top: 5,
                      right: 8,
                      child: Text(
                        'Last known',
                        style: TextStyle(fontSize: 11, color: Colors.amber),
                      ),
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

class _MapPainter extends CustomPainter {
  _MapPainter(this.points, this.path, this.camera, this.top, this.tracking);
  final Float32List points, path, camera;
  final bool top, tracking;

  @override
  bool shouldRepaint(_MapPainter old) =>
      top != old.top ||
      tracking != old.tracking ||
      points != old.points ||
      path != old.path ||
      camera != old.camera;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.shortestSide < 65) return;
    // Keep the map fixed as the operator turns. Look diagonally across the
    // room in 3D so walls parallel to the initial view also have visible depth.
    final yaw = top ? 0.0 : math.pi / 7;
    final c = math.cos(yaw), s = math.sin(yaw);
    final tilt = top ? 0.0 : .55;
    final depth = math.sqrt(1 - tilt * tilt);
    double horizontal(Float32List v, int i) => v[i] * c - v[i + 2] * s;
    double ground(Float32List v, int i) => (v[i] * s + v[i + 2] * c) * depth;
    double vertical(Float32List v, int i) => ground(v, i) - v[i + 1] * tilt;
    double left = horizontal(camera, 0), right = left;
    double low = vertical(camera, 0), high = low;
    for (final vertices in [points, path]) {
      for (int i = 0; i < vertices.length; i += 4) {
        final x = horizontal(vertices, i), y = vertical(vertices, i);
        left = math.min(left, x);
        right = math.max(right, x);
        low = math.min(low, y);
        high = math.max(high, y);
      }
    }
    final scale = math.min(
      (size.width - 32) / math.max(3, right - left),
      (size.height - 50) / math.max(2.5, high - low),
    );
    final origin = Offset(
      size.width / 2 - (left + right) * scale / 2,
      size.height / 2 + 5 - (low + high) * scale / 2,
    );
    Offset project(Float32List v, int i) =>
        origin + Offset(horizontal(v, i), vertical(v, i)) * scale;

    // Batch the cloud in height bands relative to the starting phone height.
    final bands = List.generate(3, (_) => Float32List(points.length ~/ 2));
    final used = [0, 0, 0];
    for (int i = 0; i < points.length; i += 4) {
      final h = points[i + 1] - path[1];
      final band = h < -.65 ? 0 : (h < .65 ? 1 : 2);
      bands[band][used[band]++] = origin.dx + horizontal(points, i) * scale;
      bands[band][used[band]++] = origin.dy + vertical(points, i) * scale;
    }
    const palette = [Color(0x885989ad), Color(0xbb65b6df), Color(0x99b3e4ff)];
    for (int i = 0; i < bands.length; i++) {
      if (used[i] == 0) continue;
      canvas.drawRawPoints(
        ui.PointMode.points,
        Float32List.sublistView(bands[i], 0, used[i]),
        Paint()
          ..color = palette[i]
          ..strokeWidth = 1.8,
      );
    }

    final route = Path();
    for (int i = 0; i < path.length; i += 4) {
      final p = project(path, i);
      if (i == 0 || path[i + 3] != 0) {
        route.moveTo(p.dx, p.dy);
      } else {
        route.lineTo(p.dx, p.dy);
      }
    }
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      route,
      pen
        ..color = ink
        ..strokeWidth = 4,
    );
    canvas.drawPath(
      route,
      pen
        ..color = Colors.amber
        ..strokeWidth = 2,
    );
    final start = project(path, 0);
    canvas.drawCircle(start, 4, Paint()..color = ink);
    canvas.drawCircle(start, 4, pen..color = Colors.white);

    final here = project(camera, 0);
    canvas.drawCircle(here, 6, Paint()..color = ink);
    final heading = Offset(horizontal(camera, 4), ground(camera, 4));
    if (tracking && heading.distance > .12) {
      final forward = heading / heading.distance;
      final side = Offset(-forward.dy, forward.dx);
      final arrow = Path()
        ..addPolygon([
          here + forward * 12,
          here - forward * 5 + side * 6,
          here - forward * 2,
          here - forward * 5 - side * 6,
        ], true);
      canvas.drawPath(
        arrow,
        pen
          ..color = ink
          ..strokeWidth = 3,
      );
      canvas.drawPath(arrow, Paint()..color = mint);
    } else {
      canvas.drawCircle(
        here,
        4,
        Paint()..color = tracking ? mint : Colors.amber,
      );
    }
  }
}
