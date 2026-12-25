import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'main.dart';

class Cloud {
  Cloud(Map<String, dynamic> info, Uint8List bytes)
    : frames = info['frames'],
      count = info['points'],
      partial = info['partial'],
      low = List<double>.from(info['low']),
      high = List<double>.from(info['high']) {
    final raw = ByteData.sublistView(bytes);
    if (bytes.isEmpty || bytes.length % 16 != 0) {
      throw const FormatException('Invalid preview');
    }
    final center = List.generate(3, (i) => (low[i] + high[i]) * .5);
    span = max(
      .1,
      sqrt(
        List.generate(
          3,
          (i) => pow(high[i] - low[i], 2),
        ).reduce((a, b) => a + b),
      ),
    );
    final colors = <int, List<double>>{}, levels = <int, List<double>>{};
    for (int i = 0; i < bytes.length; i += 16) {
      final x = raw.getFloat32(i, Endian.little) - center[0];
      final y = raw.getFloat32(i + 4, Endian.little) - center[1];
      final z = raw.getFloat32(i + 8, Endian.little) - center[2];
      final rgb =
          0xff101010 |
          ((bytes[i + 12] & 224) << 16) |
          ((bytes[i + 13] & 224) << 8) |
          (bytes[i + 14] & 224);
      final height =
          ((z + center[2] - low[2]) / max(.001, high[2] - low[2]) * 48).round();
      for (final list in [
        colors.putIfAbsent(rgb, () => []),
        levels.putIfAbsent(height, () => []),
      ]) {
        list
          ..add(x)
          ..add(y)
          ..add(z);
      }
    }
    groups = colors.entries.map((e) => Batch(Color(e.key), e.value)).toList();
    gradient = levels.entries
        .map(
          (e) => Batch(
            HSVColor.fromAHSV(1, 212 - e.key * 3.4, .62, .97).toColor(),
            e.value,
          ),
        )
        .toList();
  }
  final int frames, count;
  final bool partial;
  final List<double> low, high;
  late final double span;
  late final List<Batch> groups, gradient;
}

class Batch {
  Batch(this.color, List<double> p)
    : xyz = Float32List.fromList(p),
      xy = Float32List(p.length ~/ 3 * 2);
  final Color color;
  final Float32List xyz, xy;
}

class Viewer extends StatefulWidget {
  const Viewer(this.cloud, {super.key});
  final Cloud cloud;
  @override
  State<Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<Viewer> {
  double yaw = .59, pitch = .43, zoom = 1;
  bool height = false;
  Offset shift = Offset.zero;
  void adjust(double by) => setState(() => zoom = (zoom * by).clamp(.24, 10.0));
  Widget tool(
    String label,
    IconData icon,
    VoidCallback onTap, {
    bool selected = false,
  }) => IconButton(
    tooltip: label,
    onPressed: onTap,
    icon: Icon(icon, size: 20, color: selected ? mint : Colors.white),
  );
  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      Listener(
        onPointerMove: (e) {
          if (e.buttons == kSecondaryMouseButton) {
            setState(() => shift += e.delta);
          }
        },
        onPointerSignal: (e) {
          if (e is PointerScrollEvent) {
            adjust(exp(-e.scrollDelta.dy * .0015));
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (d) => setState(() {
            yaw += d.delta.dx * .008;
            pitch = (pitch + d.delta.dy * .008).clamp(-pi / 2, pi / 2);
          }),
          child: CustomPaint(
            painter: Projection(widget.cloud, yaw, pitch, zoom, height, shift),
          ),
        ),
      ),
      Positioned(
        top: 16,
        left: 16,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: line),
          ),
          child: Row(
            children: [
              tool(
                'Orbit view',
                Icons.view_in_ar,
                () => setState(() {
                  yaw = .59;
                  pitch = .43;
                }),
                selected: pitch != pi / 2,
              ),
              tool(
                'Top view',
                Icons.grid_4x4,
                () => setState(() {
                  yaw = 0;
                  pitch = pi / 2;
                }),
                selected: pitch == pi / 2,
              ),
              const SizedBox(height: 20, child: VerticalDivider(color: line)),
              tool(
                'Color by height',
                Icons.gradient,
                () => setState(() => height = !height),
                selected: height,
              ),
              tool('Zoom out', Icons.remove, () => adjust(.82)),
              tool('Zoom in', Icons.add, () => adjust(1.22)),
              tool(
                'Fit cloud',
                Icons.center_focus_strong,
                () => setState(() {
                  zoom = 1;
                  shift = Offset.zero;
                }),
              ),
            ],
          ),
        ),
      ),
      const Positioned(
        left: 18,
        bottom: 15,
        child: IgnorePointer(
          child: Text(
            'Drag to orbit   /   Right-drag to pan   /   Scroll to zoom',
            style: TextStyle(color: muted, fontSize: 12),
          ),
        ),
      ),
    ],
  );
}

class Projection extends CustomPainter {
  Projection(
    this.cloud,
    this.yaw,
    this.pitch,
    this.zoom,
    this.height,
    this.shift,
  );
  final Cloud cloud;
  final double yaw, pitch, zoom;
  final bool height;
  final Offset shift;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final ox = size.width / 2 + shift.dx, oy = size.height / 2 + shift.dy + 8;
    final s = min(size.width * .97, size.height * 1.13) / cloud.span * zoom;
    final c = cos(yaw), a = sin(yaw), b = sin(pitch), d = cos(pitch);
    Offset at(double x, double y, double z) => Offset(
      ox + s * (x * c - y * a),
      oy - s * ((x * a + y * c) * b + z * d),
    );
    final grid = Paint()
      ..strokeWidth = .7
      ..color = const Color(0xff263136);
    final base = (cloud.low[2] - cloud.high[2]) / 2;
    final step = pow(10, (log(cloud.span / 6) / ln10).floor()).toDouble();
    final width = step * 40;
    for (int i = -40; i <= 40; i++) {
      canvas.drawLine(
        at(step * i, -width, base),
        at(step * i, width, base),
        grid,
      );
      canvas.drawLine(
        at(-width, step * i, base),
        at(width, step * i, base),
        grid,
      );
    }
    final brush = Paint()
      ..strokeWidth = (s * cloud.span / 270).clamp(1.4, 4.0)
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = false;
    for (final g in height ? cloud.gradient : cloud.groups) {
      final f = g.xyz, p = g.xy;
      for (int i = 0, j = 0; i < f.length; i += 3, j += 2) {
        p[j] = ox + s * (f[i] * c - f[i + 1] * a);
        p[j + 1] = oy - s * ((f[i] * a + f[i + 1] * c) * b + f[i + 2] * d);
      }
      canvas.drawRawPoints(ui.PointMode.points, p, brush..color = g.color);
    }
    if (size.width > 490) {
      final unit = pow(10, (log(115 / s) / ln10).floor()).toDouble();
      final length = unit * s;
      final start = Offset(size.width - 22 - length, size.height - 21);
      canvas.drawLine(
        start,
        start + Offset(length, 0),
        Paint()
          ..color = mint
          ..strokeWidth = 2,
      );
      (TextPainter(
        text: TextSpan(
          text: unit < 1 ? '${(unit * 100).round()} cm' : '${unit.round()} m',
          style: const TextStyle(color: mint, fontSize: 12),
        ),
        textDirection: TextDirection.ltr,
      )..layout()).paint(canvas, start - const Offset(0, 21));
    }
  }

  @override
  bool shouldRepaint(Projection old) => true;
}
