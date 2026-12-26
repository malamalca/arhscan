import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'main.dart';
import 'alignment.dart';

class Cloud {
  Cloud(Map<String, dynamic> info, Uint8List bytes, {Uint8List? sources})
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
    if (sources != null) {
      if (sources.length != n * 2) {
        throw const FormatException('Invalid scan IDs');
      }
      final ids = ByteData.sublistView(sources);
      final palette = <int, int>{};
      byScan = Int32List(n);
      for (int i = 0; i < n; i++) {
        final id = ids.getUint16(i * 2, Endian.little);
        byScan![i] = palette.putIfAbsent(id, () => scanColor(id).toARGB32());
      }
    }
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
  Int32List? byScan;
  late final PointRenderer renderer;

  double distance(int i, int j) => sqrt(
    List.generate(
      3,
      (k) => pow(xyz[3 * i + k] - xyz[3 * j + k], 2),
    ).reduce((a, b) => a + b),
  );
}

/// Bounds are in scan coordinates. Center them exactly as the renderer does,
/// then share one visibility mask between painting and measurement picking.
class ClipBox {
  ClipBox(this.cloud, [List<RangeValues>? limits]) {
    bounds = List.generate(3, (i) => RangeValues(cloud.low[i], cloud.high[i]));
    ranges = List.unmodifiable(limits ?? bounds);
    final planes = Float32List(6);
    for (int i = 0; i < 3; i++) {
      final center = (cloud.low[i] + cloud.high[i]) / 2;
      planes[2 * i] = ranges[i].start;
      planes[2 * i + 1] = ranges[i].end;
      planes[2 * i] -= center;
      planes[2 * i + 1] -= center;
    }
    centered = planes;
    final xyz = cloud.xyz;
    if (!active) {
      count = xyz.length ~/ 3;
      mask = null;
      return;
    }
    final keep = Uint8List(xyz.length ~/ 3);
    int total = 0;
    for (int i = 0; i < keep.length; i++) {
      final j = 3 * i;
      if (xyz[j] >= planes[0] &&
          xyz[j] <= planes[1] &&
          xyz[j + 1] >= planes[2] &&
          xyz[j + 1] <= planes[3] &&
          xyz[j + 2] >= planes[4] &&
          xyz[j + 2] <= planes[5]) {
        keep[i] = 1;
        total++;
      }
    }
    count = total;
    mask = keep;
  }

  final Cloud cloud;
  late final List<RangeValues> bounds, ranges;
  late final Float32List centered;
  late final Uint8List? mask;
  late final int count;
  bool get active =>
      ranges[0] != bounds[0] ||
      ranges[1] != bounds[1] ||
      ranges[2] != bounds[2];

  ClipBox change(int axis, RangeValues value) {
    final b = bounds[axis];
    final lo = value.start.clamp(b.start, b.end);
    final hi = value.end.clamp(lo, b.end);
    return ClipBox(cloud, List.of(ranges)..[axis] = RangeValues(lo, hi));
  }

  // An uncut side follows a changed cloud extent on reconstruction.
  ClipBox rebase(Cloud next) {
    final updated = <RangeValues>[];
    for (int i = 0; i < 3; i++) {
      final r = ranges[i], b = bounds[i];
      final lo = r.start == b.start ? next.low[i] : max(next.low[i], r.start);
      final hi = r.end == b.end ? next.high[i] : min(next.high[i], r.end);
      updated.add(
        lo <= hi ? RangeValues(lo, hi) : RangeValues(next.low[i], next.high[i]),
      );
    }
    return ClipBox(next, updated);
  }

  String get exportArgument =>
      '--clip=${ranges.expand((r) => [r.start, r.end]).join(',')}';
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
    double oy, {
    Uint8List? mask,
    bool navigating = false,
  }) {
    final x = cloud.xyz;
    final a = cos(yaw), b = sin(yaw), c = cos(pitch), d = sin(pitch);
    final radius = (scale * cloud.span / 540).clamp(.7, 2.0);
    _starts.fillRange(0, _bins, 0);
    int visible = 0;
    // Both passes must visit the same subset. Restore every point once idle.
    final stride = navigating ? max(1, colors.length ~/ 80000) : 1;
    for (int i = 0; i < colors.length; i += stride) {
      if (mask != null && mask[i] == 0) {
        _depth[i] = _bins;
        continue;
      }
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
    for (int i = 0; i < colors.length; i += stride) {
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
  const Viewer(
    this.cloud, {
    super.key,
    this.touch = false,
    this.clip,
    this.guideAxis,
  });
  final Cloud cloud;
  final bool touch;
  final ClipBox? clip;
  final int? guideAxis;
  @override
  State<Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<Viewer> {
  double yaw = .59, pitch = .43, zoom = 1;
  bool height = false;
  bool byScan = false, measuring = false;
  final picks = <int>[];
  final viewport = GlobalKey();
  Timer? _redraw;

  void _navigating() {
    if (widget.touch || widget.cloud.rgb.length < 160000) return;
    _redraw?.cancel();
    _redraw = Timer(const Duration(milliseconds: 150), () {
      setState(() => _redraw = null);
    });
  }

  @override
  void dispose() {
    _redraw?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(Viewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.cloud != oldWidget.cloud) {
      _redraw?.cancel();
      _redraw = null;
      picks.clear();
      if (widget.cloud.byScan == null) byScan = false;
    } else if (widget.clip != oldWidget.clip) {
      _navigating();
      final mask = widget.clip?.mask;
      if (mask != null && picks.any((i) => mask[i] == 0)) picks.clear();
    }
  }

  Projection get projection => Projection(
    widget.cloud,
    yaw,
    pitch,
    zoom,
    height,
    shift,
    byScan: byScan,
    picks: picks,
    navigating: _redraw != null,
    clip: widget.clip,
    guideAxis: widget.guideAxis,
  );
  void pick(TapUpDetails event) {
    final size = viewport.currentContext!.size!;
    final id = projection.nearest(size, event.localPosition);
    if (id == null) return;
    setState(() {
      if (picks.length == 2) picks.clear();
      picks.add(id);
    });
  }

  Offset shift = Offset.zero;
  double startZoom = 1;

  void orbit(Offset delta) => setState(() {
    _navigating();
    yaw += delta.dx * .008;
    pitch = (pitch + delta.dy * .008).clamp(-pi / 2, pi / 2);
  });

  void touchUpdate(ScaleUpdateDetails event) {
    if (event.pointerCount == 1) {
      orbit(event.focalPointDelta);
      return;
    }
    final size = viewport.currentContext!.size!;
    final center = size.center(shift) + const Offset(0, 8);
    final focal = event.localFocalPoint;
    final next = (startZoom * event.scale).clamp(.24, 10.0);
    // Keep the point between the fingers anchored while pinching and panning.
    setState(() {
      shift +=
          focal -
          center -
          (focal - event.focalPointDelta - center) * (next / zoom);
      zoom = next;
    });
  }

  void adjust(double by) => setState(() {
    _navigating();
    zoom = (zoom * by).clamp(.24, 10.0);
  });
  Widget tool(
    String label,
    IconData icon,
    VoidCallback onTap, {
    bool selected = false,
    String? caption,
  }) {
    if (widget.touch && caption != null) {
      return Expanded(
        child: Tooltip(
          message: label,
          child: TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 10),
              foregroundColor: selected ? mint : Colors.white,
            ),
            onPressed: onTap,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 23),
                const SizedBox(height: 4),
                FittedBox(
                  child: Text(caption, style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return IconButton(
      tooltip: label,
      onPressed: onTap,
      icon: Icon(icon, size: 20, color: selected ? mint : Colors.white),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Button effects must not redraw the whole cloud.
    final canvas = RepaintBoundary(
      child: CustomPaint(key: viewport, painter: projection),
    );
    final controls = <Widget>[
      tool(
        'Orbit view',
        Icons.view_in_ar,
        () => setState(() {
          yaw = .59;
          pitch = .43;
        }),
        selected:
            pitch != pi / 2 && !(pitch == 0 && (yaw == 0 || yaw == pi / 2)),
        caption: 'Orbit',
      ),
      tool(
        'Top view',
        Icons.grid_4x4,
        () => setState(() {
          yaw = 0;
          pitch = pi / 2;
        }),
        selected: pitch == pi / 2,
        caption: 'Top',
      ),
      if (!widget.touch)
        for (final (label, icon, angle) in [
          ('Front view', Icons.view_agenda_outlined, 0.0),
          ('Side view', Icons.view_week_outlined, pi / 2),
        ])
          tool(
            label,
            icon,
            () => setState(() {
              yaw = angle;
              pitch = 0;
            }),
            selected: pitch == 0 && yaw == angle,
          ),
      const SizedBox(width: 8, height: 20, child: VerticalDivider(color: line)),
      tool(
        'Color by height',
        Icons.gradient,
        () => setState(() {
          height = !height;
          byScan = false;
        }),
        selected: height,
        caption: 'Height',
      ),
      if (widget.cloud.byScan != null)
        tool(
          'Color by scan',
          Icons.layers_outlined,
          () => setState(() {
            byScan = !byScan;
            height = false;
          }),
          selected: byScan,
        ),
      tool(
        'Measure distance',
        Icons.straighten,
        () => setState(() {
          measuring = !measuring;
          picks.clear();
        }),
        selected: measuring,
        caption: 'Measure',
      ),
      if (!widget.touch) tool('Zoom out', Icons.remove, () => adjust(.82)),
      if (!widget.touch) tool('Zoom in', Icons.add, () => adjust(1.22)),
      tool(
        'Fit cloud',
        Icons.center_focus_strong,
        () => setState(() {
          zoom = 1;
          shift = Offset.zero;
        }),
        caption: 'Fit',
      ),
    ];
    final instruction = measuring
        ? (picks.length < 2
              ? 'Select ${picks.isEmpty ? "first" : "second"} preview point'
              : '${(widget.cloud.distance(picks.first, picks.last) * 1000).round()} mm  ·  3D preview distance  ·  ${widget.touch ? "Tap" : "Click"} to restart')
        : widget.touch
        ? 'Drag to orbit · Pinch to zoom · Two fingers to pan'
        : 'Drag to orbit   /   Right-drag to pan   /   Scroll to zoom';
    final hint = Text(
      instruction,
      textAlign: widget.touch ? TextAlign.center : TextAlign.start,
      style: TextStyle(
        color: measuring ? mint : muted,
        backgroundColor: ink,
        fontSize: 12,
      ),
    );
    if (widget.touch) {
      return Column(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: measuring ? pick : null,
              onScaleStart: (_) => startZoom = zoom,
              onScaleUpdate: touchUpdate,
              child: SizedBox.expand(child: canvas),
            ),
          ),
          Padding(padding: const EdgeInsets.all(10), child: hint),
          ColoredBox(
            color: panel,
            child: Row(children: controls),
          ),
        ],
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        Listener(
          onPointerMove: (e) {
            if (e.buttons == kSecondaryMouseButton) {
              setState(() {
                _navigating();
                shift += e.delta;
              });
            }
          },
          onPointerSignal: (e) {
            if (e is PointerScrollEvent) {
              adjust(exp(-e.scrollDelta.dy * .0015));
            }
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: measuring ? pick : null,
            onPanUpdate: (d) => orbit(d.delta),
            child: canvas,
          ),
        ),
        if (widget.clip?.count == 0)
          const IgnorePointer(
            child: Center(
              child: Text(
                'No preview points inside clipping planes',
                style: TextStyle(backgroundColor: ink, color: Colors.amber),
              ),
            ),
          ),
        Positioned(
          top: 16,
          left: 16,
          right: 16,
          child: Align(
            alignment: Alignment.centerLeft,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: panel,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: line),
              ),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: controls,
              ),
            ),
          ),
        ),
        Positioned(
          left: 18,
          right: 12,
          bottom: 15,
          child: IgnorePointer(child: hint),
        ),
      ],
    );
  }
}

class Projection extends CustomPainter {
  Projection(
    this.cloud,
    this.yaw,
    this.pitch,
    this.zoom,
    this.height,
    this.shift, {
    this.byScan = false,
    this.navigating = false,
    this.picks = const [],
    this.clip,
    this.guideAxis,
  });
  final ClipBox? clip;
  final int? guideAxis;
  final Cloud cloud;
  final double yaw, pitch, zoom;
  final bool height;
  final bool byScan;
  final bool navigating;
  final List<int> picks;
  final Offset shift;
  double scale(Size size) =>
      min(size.width * .97, size.height * 1.13) / cloud.span * zoom;
  int? nearest(Size size, Offset tap) {
    final s = scale(size);
    final x = cloud.xyz;
    final c = cos(yaw), a = sin(yaw), b = sin(pitch), d = cos(pitch);
    final t = tap - size.center(shift) - const Offset(0, 8);
    double best = 100, depth = double.infinity;
    int? result;
    final mask = clip?.mask;
    for (int i = 0; i < x.length; i += 3) {
      if (mask != null && mask[i ~/ 3] == 0) continue;
      final forward = x[i] * a + x[i + 1] * c;
      final dx = s * (x[i] * c - x[i + 1] * a) - t.dx;
      final dy = -s * (forward * b + x[i + 2] * d) - t.dy;
      final dist = dx * dx + dy * dy;
      final z = forward * d - x[i + 2] * b;
      if (dist < best || (dist == best && z < depth)) {
        best = dist;
        depth = z;
        result = i ~/ 3;
      }
    }
    return result;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final ox = size.width / 2 + shift.dx, oy = size.height / 2 + shift.dy + 8;
    final s = scale(size);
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
      height
          ? cloud.gradient
          : byScan
          ? cloud.byScan ?? cloud.rgb
          : cloud.rgb,
      yaw,
      pitch,
      s,
      ox,
      oy,
      mask: clip?.mask,
      navigating: navigating,
    );
    final axis = guideAxis, planes = clip?.centered;
    // Face-on outlines coincide and can obscure the actual section edges.
    final faceOn = switch (axis) {
      0 => (a * d).abs() > .99999,
      1 => (c * d).abs() > .99999,
      2 => b.abs() > .99999,
      _ => false,
    };
    if (axis != null && planes != null && !faceOn) {
      // Draw the two selected faces of the box in the same world projection.
      final a1 = (axis + 1) % 3, a2 = (axis + 2) % 3;
      for (int side = 0; side < 2; side++) {
        final v = List.filled(3, 0.0);
        v[axis] = planes[axis * 2 + side];
        final face = Path();
        for (final corner in [0, 1, 3, 2]) {
          v[a1] = planes[a1 * 2 + (corner & 1)];
          v[a2] = planes[a2 * 2 + (corner >> 1)];
          final p = at(v[0], v[1], v[2]);
          if (corner == 0) {
            face.moveTo(p.dx, p.dy);
          } else {
            face.lineTo(p.dx, p.dy);
          }
        }
        face.close();
        final color = side == 0 ? mint : Colors.amber;
        canvas.drawPath(face, Paint()..color = color.withValues(alpha: .045));
        canvas.drawPath(
          face,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.3
            ..color = color.withValues(alpha: .85),
        );
      }
    }
    if (picks.isNotEmpty) {
      final brush = Paint()
        ..color = mint
        ..strokeWidth = 2;
      final xyz = cloud.xyz;
      Offset point(int id) => at(xyz[id * 3], xyz[id * 3 + 1], xyz[id * 3 + 2]);
      if (picks.length == 2) {
        canvas.drawLine(point(picks.first), point(picks.last), brush);
      }
      for (final id in picks) {
        canvas.drawCircle(point(id), 6, Paint()..color = ink);
        canvas.drawCircle(point(id), 4, brush);
      }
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
