import 'package:flutter/material.dart';

import '../../../core/session/models.dart';
import '../../../core/widgets/widgets.dart';

/// Chooses where a person works: every branch, or only some of them.
class BranchAccess extends StatelessWidget {
  const BranchAccess({
    super.key,
    required this.branches,
    required this.selected,
    required this.onChanged,
    this.enabled = true,
  });

  final List<Branch> branches;

  /// Branch ids the person is limited to. Empty means every branch.
  final List<String> selected;
  final ValueChanged<List<String>> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (branches.length < 2) {
      return Text(
        'This restaurant has one branch, so everyone works there.',
        style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
      );
    }
    final everywhere = selected.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchRow(
          title: 'Works in every branch',
          subtitle: everywhere ? 'Turn off to pick the branches.' : 'Limited to the branches below.',
          value: everywhere,
          onChanged: enabled
              ? (on) => onChanged(on ? const <String>[] : [for (final b in branches) b.id].take(1).toList())
              : null,
        ),
        if (!everywhere)
          for (final branch in branches)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              title: Text(branch.name),
              value: selected.contains(branch.id),
              onChanged: enabled
                  ? (on) {
                      final next = [...selected];
                      on == true ? next.add(branch.id) : next.remove(branch.id);
                      // At least one branch stays ticked; to allow all, turn the switch on.
                      if (next.isNotEmpty) onChanged(next);
                    }
                  : null,
            ),
      ],
    );
  }
}
