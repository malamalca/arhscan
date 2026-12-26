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

    final n = bytes.length ~/ 16;
    xyz = Float32List(n * 3);
    rgb = Int32List(n);
    gradient = Int32List(n);
    final ramp = List.generate(
      49,
      (i) => HSVColor.fromAHSV(1, 212 - i * 3.4, .62, .97).toColor().toARGB32(),
    );
    for (int i = 0; i < n; i++) {
      final base = i * 16;
      for (int axis = 0; axis < 3; axis++) {
        xyz[i * 3 + axis] =
            raw.getFloat32(base + axis * 4, Endian.little) - center[axis];
      }
      rgb[i] =
          0xff000000 |
          (bytes[base + 12] << 16) |
          (bytes[base + 13] << 8) |
          bytes[base + 14];
      final t =
          (xyz[i * 3 + 2] + center[2] - low[2]) / max(.001, high[2] - low[2]);
      gradient[i] = ramp[(t * 48).round().clamp(0, 48)];
    }
    renderer = PointRenderer(n);
  }
  final int frames, count;
  final bool partial;
  final List<double> low, high;
  late final double span;
  late final Float32List xyz;
  late final Int32List rgb, gradient;
  late final PointRenderer renderer;
}

/// Bucket-sort far to near in linear time. Each square has one exact ARGB
/// color. A bounded vertex batch keeps all four indices within Uint16.
class PointRenderer {
  static const _bins = 2048;
  static const _batch = 8192;
  final Float32List _xy;
  final Uint16List _depth;
  final Uint32List _order;
  final _starts = Uint32List(_bins);
  final _vertices = Float32List(_batch * 8);
  final _colors = Int32List(_batch * 4);
  final _indices = Uint16List(_batch * 6);

  PointRenderer(int n)
    : _xy = Float32List(n * 2),
      _depth = Uint16List(n),
      _order = Uint32List(n) {
    for (int i = 0; i < _batch; i++) {
      final base = i * 4;
      for (int j = 0; j < 6; j++) {
        _indices[i * 6 + j] = base + const [0, 1, 2, 0, 2, 3][j];
      }
    }
  }

  void draw(
    Canvas canvas,
    Size size,
    Cloud cloud,
    Int32List colors,
    double yaw,
    double pitch,
    double scale,
    double ox,
    double oy,
  ) {
    final x = cloud.xyz;
    final a = cos(yaw), b = sin(yaw), c = cos(pitch), d = sin(pitch);
    final radius = (scale * cloud.span / 540).clamp(.7, 2.0);
    _starts.fillRange(0, _bins, 0);
    int visible = 0;
    for (int i = 0; i < colors.length; i++) {
      final j = 3 * i;
      final side = x[j] * a - x[j + 1] * b;
      final forward = x[j] * b + x[j + 1] * a;
      final px = ox + scale * side;
      final py = oy - scale * (forward * d + x[j + 2] * c);
      if (px < -radius ||
          py < -radius ||
          px > size.width + radius ||
          py > size.height + radius) {
        _depth[i] = _bins;
        continue;
      }
      _xy[i * 2] = px;
      _xy[i * 2 + 1] = py;
      final z = forward * c - x[j + 2] * d;
      final bin = ((.5 - z / cloud.span) * (_bins - 1)).round().clamp(
        0,
        _bins - 1,
      );
      _depth[i] = bin;
      _starts[bin]++;
      visible++;
    }
    var cursor = 0;
    for (int i = 0; i < _bins; i++) {
      final n = _starts[i];
      _starts[i] = cursor;
      cursor += n;
    }
    for (int i = 0; i < colors.length; i++) {
      if (_depth[i] != _bins) {
        _order[_starts[_depth[i]]++] = i;
      }
    }
    final brush = Paint()..isAntiAlias = false;
    for (int first = 0; first < visible; first += _batch) {
      final n = min(visible - first, _batch);
      for (int i = 0; i < n; i++) {
        final id = _order[first + i];
        final px = _xy[id * 2], py = _xy[id * 2 + 1];
        final k = i * 8;
        _vertices[k] = _vertices[k + 6] = px - radius;
        _vertices[k + 2] = _vertices[k + 4] = px + radius;
        _vertices[k + 1] = _vertices[k + 3] = py - radius;
        _vertices[k + 5] = _vertices[k + 7] = py + radius;
        final m = 4 * i;
        _colors[m] = _colors[m + 1] = _colors[m + 2] = _colors[m + 3] =
            colors[id];
      }
      final vertices = ui.Vertices.raw(
        ui.VertexMode.triangles,
        Float32List.sublistView(_vertices, 0, n * 8),
        colors: Int32List.sublistView(_colors, 0, n * 4),
        indices: Uint16List.sublistView(_indices, 0, n * 6),
      );
      canvas.drawVertices(vertices, BlendMode.dst, brush);
      vertices.dispose();
    }
  }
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
    cloud.renderer.draw(
      canvas,
      size,
      cloud,
      height ? cloud.gradient : cloud.rgb,
      yaw,
      pitch,
      s,
      ox,
      oy,
    );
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
