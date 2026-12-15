import 'package:flutter/material.dart';

import '../../../core/widgets/widgets.dart';
import '../staff_logic.dart';

/// One row per role that can be given, with what it is for. Roles the person
/// choosing may not give are shown dimmed and cannot be picked.
class RolePicker extends StatelessWidget {
  const RolePicker({
    super.key,
    required this.choices,
    required this.selectedKey,
    required this.onChanged,
    this.enabled = true,
  });

  final List<RoleChoice> choices;
  final String? selectedKey;
  final ValueChanged<RoleChoice> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = context.colors;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(Rad.control),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        children: [
          for (var i = 0; i < choices.length; i++) ...[
            if (i > 0) Divider(height: 1, color: palette.line),
            _RoleRow(
              choice: choices[i],
              selected: choices[i].key == selectedKey,
              enabled: enabled && choices[i].allowed,
              onTap: () => onChanged(choices[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _RoleRow extends StatelessWidget {
  const _RoleRow({required this.choice, required this.selected, required this.enabled, required this.onTap});

  final RoleChoice choice;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = context.colors;
    final muted = context.textStyles.bodySmall?.copyWith(color: palette.muted);
    return InkWell(
      onTap: enabled ? onTap : null,
      child: Opacity(
        opacity: enabled || selected ? 1 : 0.55,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
          child: Row(
            children: [
              Icon(
                selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                color: selected ? scheme.primary : palette.muted,
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(child: Text(choice.label, style: context.textStyles.titleSmall)),
                        if (choice.custom != null) ...[
                          const SizedBox(width: Sp.sm),
                          const StatusPill('Custom', tone: PillTone.info),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(choice.blurb, style: muted),
                    if (!choice.allowed)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          'You cannot give a role that can do more than you can.',
                          style: context.textStyles.bodySmall?.copyWith(color: palette.warning),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
