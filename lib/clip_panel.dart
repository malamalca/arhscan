import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'cloud.dart';
import 'main.dart';

class ClipPanel extends StatelessWidget {
  const ClipPanel({
    super.key,
    required this.box,
    required this.axis,
    required this.onAxis,
    required this.onChanged,
  });

  final ClipBox box;
  final int axis;
  final ValueChanged<int> onAxis;
  final ValueChanged<ClipBox> onChanged;

  @override
  Widget build(BuildContext context) {
    final bounds = box.bounds[axis], values = box.ranges[axis];
    final span = bounds.end - bounds.start;
    final width = values.end - values.start;
    final name = 'XYZ'[axis];
    void update(RangeValues range) => onChanged(box.change(axis, range));
    void place(double start, double thickness) {
      final lo = start
          .clamp(bounds.start, math.max(bounds.start, bounds.end - thickness))
          .toDouble();
      update(RangeValues(lo, lo + thickness));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: [
            for (int i = 0; i < 3; i++)
              ButtonSegment(
                value: i,
                label: Text(
                  '${"XYZ"[i]}${box.ranges[i] != box.bounds[i] ? " •" : ""}',
                ),
              ),
          ],
          selected: {axis},
          onSelectionChanged: (v) => onAxis(v.first),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _LimitField(
                key: ValueKey('$name-min'),
                label: '$name min',
                color: mint,
                value: values.start,
                min: bounds.start,
                max: values.end,
                onChanged: (v) => update(RangeValues(v, values.end)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _LimitField(
                key: ValueKey('$name-max'),
                label: '$name max',
                color: Colors.amber,
                value: values.end,
                min: values.start,
                max: bounds.end,
                onChanged: (v) => update(RangeValues(values.start, v)),
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(minThumbSeparation: 0),
          child: RangeSlider(
            min: bounds.start,
            max: bounds.end,
            values: values,
            onChanged: span > 0 ? update : null,
            semanticFormatterCallback: (v) => '${v.toStringAsFixed(3)} m',
          ),
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                '${(width * 1000).round()} mm thick',
                style: const TextStyle(fontSize: 13),
              ),
            ),
            TextButton(
              onPressed: span > .1
                  ? () => place((values.start + values.end - .1) / 2, .1)
                  : null,
              child: const Text('100 mm slice'),
            ),
          ],
        ),
        if (span - width > 1e-8) ...[
          Text(
            'Move slice along $name',
            style: const TextStyle(color: muted, fontSize: 12),
          ),
          Slider(
            min: bounds.start,
            max: bounds.end - width,
            value: values.start.clamp(bounds.start, bounds.end - width),
            onChanged: (v) => place(v, width),
            semanticFormatterCallback: (v) =>
                '${(v + width / 2).toStringAsFixed(3)} m',
          ),
        ],
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            TextButton(
              onPressed: bounds == values ? null : () => update(bounds),
              child: Text('Reset $name'),
            ),
            TextButton(
              onPressed: box.active
                  ? () => onChanged(ClipBox(box.cloud))
                  : null,
              child: const Text('Reset all'),
            ),
          ],
        ),
      ],
    );
  }
}

class _LimitField extends StatefulWidget {
  const _LimitField({
    super.key,
    required this.label,
    required this.color,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });
  final String label;
  final Color color;
  final double value, min, max;
  final ValueChanged<double> onChanged;

  @override
  State<_LimitField> createState() => _LimitFieldState();
}

class _LimitFieldState extends State<_LimitField> {
  late final text = TextEditingController(
    text: widget.value.toStringAsFixed(3),
  );
  final focus = FocusNode();

  @override
  void initState() {
    super.initState();
    focus.addListener(_focusChanged);
  }

  void _focusChanged() {
    if (focus.hasFocus) {
      text.selection = TextSelection(
        baseOffset: 0,
        extentOffset: text.text.length,
      );
    } else {
      final v = double.tryParse(text.text.trim().replaceAll(',', '.'));
      if (v != null &&
          v.isFinite &&
          text.text != widget.value.toStringAsFixed(3)) {
        widget.onChanged(v.clamp(widget.min, widget.max));
      }
      text.text = widget.value.toStringAsFixed(3);
    }
  }

  @override
  void didUpdateWidget(_LimitField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!focus.hasFocus) text.text = widget.value.toStringAsFixed(3);
  }

  @override
  void dispose() {
    focus.removeListener(_focusChanged);
    focus.dispose();
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: text,
    focusNode: focus,
    enabled: widget.min < widget.max,
    keyboardType: const TextInputType.numberWithOptions(
      decimal: true,
      signed: true,
    ),
    style: const TextStyle(fontSize: 14),
    onSubmitted: (_) => focus.unfocus(),
    decoration: InputDecoration(
      isDense: true,
      border: const OutlineInputBorder(),
      labelText: widget.label,
      labelStyle: TextStyle(color: widget.color),
      suffixText: 'm',
    ),
  );
}
