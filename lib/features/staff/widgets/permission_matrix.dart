import 'package:flutter/material.dart';

import '../../../core/logic/access.dart';
import '../../../core/widgets/widgets.dart';

/// One column of the matrix: a role and what it may do.
class MatrixColumn {
  const MatrixColumn(this.label, this.permissions);

  final String label;
  final Set<String> permissions;
}

/// Every permission down the side and the roles across the top, with a mark
/// where a role has the permission. Read only; it scrolls sideways on a phone.
class PermissionMatrix extends StatelessWidget {
  const PermissionMatrix({super.key, required this.columns});

  final List<MatrixColumn> columns;

  static const double _labelWidth = 190;
  static const double _cellWidth = 84;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = context.colors;
    final head = context.textStyles.labelMedium?.copyWith(color: palette.muted, fontWeight: FontWeight.w700);

    Widget cell(Widget child) => SizedBox(width: _cellWidth, child: Center(child: child));

    final rows = <Widget>[
      Padding(
        padding: const EdgeInsets.symmetric(vertical: Sp.sm),
        child: Row(
          children: [
            const SizedBox(width: _labelWidth),
            for (final c in columns)
              cell(Text(c.label, style: head, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis)),
          ],
        ),
      ),
      Divider(height: 1, color: palette.line),
    ];
    for (final group in Perm.groups) {
      rows.add(Padding(
        padding: const EdgeInsets.fromLTRB(0, Sp.md, 0, Sp.xs),
        child: Text(group.title, style: context.textStyles.titleSmall),
      ));
      for (final key in group.keys) {
        rows.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              SizedBox(
                width: _labelWidth,
                child: Text(Perm.label(key), style: context.textStyles.bodyMedium),
              ),
              for (final c in columns)
                cell(
                  c.permissions.contains(key)
                      ? Icon(Icons.check_circle_rounded, size: 20, color: scheme.primary)
                      : Icon(Icons.remove_rounded, size: 18, color: palette.line),
                ),
            ],
          ),
        ));
      }
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.sm),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: _labelWidth + _cellWidth * columns.length,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows),
        ),
      ),
    );
  }
}
