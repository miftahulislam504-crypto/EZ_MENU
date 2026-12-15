import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/widgets/widgets.dart';
import '../report_logic.dart';

/// One bar of a [BarChartView].
class ChartBar {
  const ChartBar({required this.label, required this.value, this.caption});

  /// Short text under the bar, such as "6 Dec" or "7 PM".
  final String label;
  final double value;

  /// What a tap shows, such as "6 Dec: 12,400". Defaults to the label.
  final String? caption;
}

/// A column chart that fits its width. Tapping a bar shows its figure.
class BarChartView extends StatefulWidget {
  const BarChartView({super.key, required this.bars, required this.format, this.height = 160, this.semanticsLabel});

  final List<ChartBar> bars;
  final String Function(double) format;
  final double height;
  final String? semanticsLabel;

  @override
  State<BarChartView> createState() => _BarChartViewState();
}

class _BarChartViewState extends State<BarChartView> {
  int? _selected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = context.textStyles;
    final bars = widget.bars;
    if (bars.isEmpty) return const SizedBox.shrink();
    final max = niceMax(bars.map((b) => b.value).fold<double>(0, math.max));
    final step = (bars.length / 6).ceil().clamp(1, bars.length);
    final selected = _selected != null && _selected! < bars.length ? bars[_selected!] : null;

    return Semantics(
      label: widget.semanticsLabel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 20,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  selected == null ? 'Tap a bar for the figure' : '${selected.caption ?? selected.label}: ${widget.format(selected.value)}',
                  style: text.bodySmall?.copyWith(color: palette.muted),
                ),
                Text(widget.format(max), style: text.bodySmall?.copyWith(color: palette.muted)),
              ],
            ),
          ),
          const SizedBox(height: Sp.xs),
          LayoutBuilder(
            builder: (context, box) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) {
                final i = (d.localPosition.dx / (box.maxWidth / bars.length)).floor().clamp(0, bars.length - 1);
                setState(() => _selected = _selected == i ? null : i);
              },
              child: CustomPaint(
                size: Size(box.maxWidth, widget.height),
                painter: _BarPainter(
                  values: [for (final b in bars) b.value],
                  max: max,
                  selected: _selected,
                  bar: palette.accent,
                  dim: palette.accent.withValues(alpha: 0.35),
                  grid: palette.line,
                ),
              ),
            ),
          ),
          const SizedBox(height: Sp.xs),
          Row(
            children: [
              for (var i = 0; i < bars.length; i++)
                Expanded(
                  child: i % step == 0
                      ? Text(
                          bars[i].label,
                          maxLines: 1,
                          overflow: TextOverflow.visible,
                          softWrap: false,
                          textAlign: TextAlign.center,
                          style: text.labelSmall?.copyWith(color: palette.muted),
                        )
                      : const SizedBox.shrink(),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter({
    required this.values,
    required this.max,
    required this.selected,
    required this.bar,
    required this.dim,
    required this.grid,
  });

  final List<double> values;
  final double max;
  final int? selected;
  final Color bar;
  final Color dim;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final f in [0.0, 0.5, 1.0]) {
      final y = size.height - size.height * f;
      canvas.drawLine(Offset(0, y.clamp(0.5, size.height - 0.5)), Offset(size.width, y.clamp(0.5, size.height - 0.5)), line);
    }
    final slot = size.width / values.length;
    final w = math.min(slot * 0.62, 28.0);
    for (var i = 0; i < values.length; i++) {
      final h = max <= 0 ? 0.0 : (values[i] / max * size.height).clamp(0.0, size.height);
      if (h <= 0) continue;
      final paint = Paint()..color = selected == null || selected == i ? bar : dim;
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(slot * i + (slot - w) / 2, size.height - h, w, h),
        topLeft: const Radius.circular(4),
        topRight: const Radius.circular(4),
      );
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.values != values || old.max != max || old.selected != selected || old.bar != bar;
}

/// A small line of values without axes, for cards.
class SparkLine extends StatelessWidget {
  const SparkLine({super.key, required this.values, this.height = 48, this.color});

  final List<double> values;
  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? context.palette.accent;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(painter: _SparkPainter(values, c)),
    );
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.values, this.color);

  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final max = values.fold<double>(0, math.max);
    final top = max <= 0 ? 1.0 : max;
    const pad = 3.0;
    final points = <Offset>[
      for (var i = 0; i < values.length; i++)
        Offset(pad + (size.width - 2 * pad) * i / (values.length - 1), size.height - pad - (size.height - 2 * pad) * (values[i] / top)),
    ];
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    final fill = Path.from(path)
      ..lineTo(points.last.dx, size.height)
      ..lineTo(points.first.dx, size.height)
      ..close();
    canvas.drawPath(fill, Paint()..color = color.withValues(alpha: 0.12));
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(points.last, 3.5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SparkPainter old) => old.values != values || old.color != color;
}

/// A row of a ranked list: label, a bar that shows its share, and a figure.
class ShareRow {
  const ShareRow({required this.label, required this.value, required this.share, this.detail});

  final String label;
  final String value;

  /// From 0 to 1, against the biggest row.
  final double share;
  final String? detail;
}

class ShareBars extends StatelessWidget {
  const ShareBars({super.key, required this.rows});

  final List<ShareRow> rows;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = context.textStyles;
    return Column(
      children: [
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: Sp.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(r.label, style: text.bodyMedium, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    const SizedBox(width: Sp.sm),
                    Text(r.value, style: text.titleSmall),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: r.share.clamp(0, 1).toDouble(),
                    minHeight: 6,
                    backgroundColor: palette.line,
                    color: palette.accent,
                  ),
                ),
                if ((r.detail ?? '').isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(r.detail!, style: text.bodySmall?.copyWith(color: palette.muted)),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// Builds [ShareRow]s from values, scaled to the largest one.
List<ShareRow> shareRows<T>(
  List<T> items, {
  required String Function(T) label,
  required double Function(T) amount,
  required String Function(T) value,
  String? Function(T)? detail,
}) {
  final top = items.fold<double>(0, (m, i) => math.max(m, amount(i)));
  return [
    for (final i in items)
      ShareRow(label: label(i), value: value(i), share: top <= 0 ? 0 : amount(i) / top, detail: detail?.call(i)),
  ];
}
