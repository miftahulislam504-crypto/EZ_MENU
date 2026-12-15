import 'package:flutter/material.dart';

import '../../../core/widgets/widgets.dart';
import '../table_logic.dart';
import '../table_models.dart';

/// A floor as a grid with its tables standing on it.
///
/// Read only by default: the tile from [tileBuilder] handles its own taps.
/// When [editable], tapping a table calls [onTapTable], a tap on an empty cell
/// calls [onTapCell], and tables can be dragged (press and hold) to an empty
/// cell; every cell shows where the table would land.
class FloorPlanView extends StatelessWidget {
  const FloorPlanView({
    super.key,
    required this.floor,
    required this.tables,
    required this.tileBuilder,
    this.placements,
    this.editable = false,
    this.selectedId,
    this.onTapTable,
    this.onTapCell,
    this.onDropTable,
    this.canDrop,
  });

  final FloorInfo floor;

  /// The tables to draw (the ones on this floor).
  final List<TableInfo> tables;

  /// Draws one table into the box the plan gives it.
  final Widget Function(TableInfo table, bool compact) tileBuilder;

  /// Overrides where a table stands (the editor keeps unsaved places here).
  final Map<String, Placement>? placements;
  final bool editable;
  final String? selectedId;
  final ValueChanged<TableInfo>? onTapTable;
  final void Function(int x, int y)? onTapCell;
  final void Function(String tableId, int x, int y)? onDropTable;

  /// Whether the dragged table may land on a cell.
  final bool Function(String tableId, int x, int y)? canDrop;

  Placement _placeOf(TableInfo t) => placements?[t.id] ?? placementOf(t);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return LayoutBuilder(
      builder: (context, box) {
        final available = box.maxWidth.isFinite ? box.maxWidth : 640.0;
        final cell = (available / floor.gridCols).clamp(56.0, 96.0);
        final width = cell * floor.gridCols;
        final height = cell * floor.gridRows;

        final plan = SizedBox(
          width: width,
          height: height,
          child: Stack(
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.colors.surfaceContainerHigh.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(Rad.panel),
                    border: Border.all(color: palette.line),
                  ),
                  child: CustomPaint(
                    painter: _GridPainter(
                      cols: floor.gridCols,
                      rows: floor.gridRows,
                      color: palette.line,
                    ),
                  ),
                ),
              ),
              if (editable)
                for (var y = 0; y < floor.gridRows; y++)
                  for (var x = 0; x < floor.gridCols; x++)
                    Positioned(
                      left: x * cell,
                      top: y * cell,
                      width: cell,
                      height: cell,
                      child: _Cell(
                        x: x,
                        y: y,
                        canDrop: canDrop,
                        onTap: onTapCell,
                        onDrop: onDropTable,
                      ),
                    ),
              for (final t in tables)
                if (_placeOf(t).isPlaced && _placeOf(t).floorId == floor.id)
                  Positioned(
                    left: _placeOf(t).x! * cell,
                    top: _placeOf(t).y! * cell,
                    width: _placeOf(t).w * cell,
                    height: _placeOf(t).h * cell,
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: _tile(t, cell),
                    ),
                  ),
            ],
          ),
        );

        if (width > available) {
          return SingleChildScrollView(scrollDirection: Axis.horizontal, child: plan);
        }
        return Center(child: plan);
      },
    );
  }

  Widget _tile(TableInfo t, double cell) {
    final tile = tileBuilder(t, true);
    if (!editable) return tile;
    return LongPressDraggable<String>(
      data: t.id,
      feedback: Material(
        color: Colors.transparent,
        child: SizedBox(
          width: _placeOf(t).w * cell - 6,
          height: _placeOf(t).h * cell - 6,
          child: Opacity(opacity: 0.85, child: tile),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: tile),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTapTable == null ? null : () => onTapTable!(t),
        child: tile,
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({
    required this.x,
    required this.y,
    required this.canDrop,
    required this.onTap,
    required this.onDrop,
  });

  final int x;
  final int y;
  final bool Function(String tableId, int x, int y)? canDrop;
  final void Function(int x, int y)? onTap;
  final void Function(String tableId, int x, int y)? onDrop;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => canDrop == null || canDrop!(details.data, x, y),
      onAcceptWithDetails: (details) => onDrop?.call(details.data, x, y),
      builder: (context, candidates, rejected) {
        final over = candidates.isNotEmpty;
        final blocked = rejected.isNotEmpty;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap == null ? null : () => onTap!(x, y),
          child: Container(
            margin: const EdgeInsets.all(1),
            decoration: BoxDecoration(
              color: over
                  ? palette.successSoft
                  : blocked
                      ? palette.dangerSoft
                      : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
          ),
        );
      },
    );
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter({required this.cols, required this.rows, required this.color});

  final int cols;
  final int rows;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    final cw = size.width / cols;
    final ch = size.height / rows;
    for (var i = 1; i < cols; i++) {
      canvas.drawLine(Offset(i * cw, 0), Offset(i * cw, size.height), paint);
    }
    for (var j = 1; j < rows; j++) {
      canvas.drawLine(Offset(0, j * ch), Offset(size.width, j * ch), paint);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.cols != cols || old.rows != rows || old.color != color;
}
