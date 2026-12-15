import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/widgets/widgets.dart';
import '../segments/segment_widgets.dart' show pillToneFromName;
import 'integrations_logic.dart';
import 'integration_models.dart';

/// Small pieces the integration screens share.

/// The icon of a kind of system.
IconData providerIcon(String key) {
  switch (key) {
    case 'ez_pos':
      return Icons.point_of_sale_rounded;
    case 'ez_erp':
      return Icons.account_tree_outlined;
    case 'webhook':
      return Icons.webhook_rounded;
  }
  return Icons.hub_outlined;
}

/// The pill that shows whether a connection works.
class HealthPill extends StatelessWidget {
  const HealthPill(this.health, {super.key});

  final String health;

  @override
  Widget build(BuildContext context) {
    return StatusPill(healthLabel(health), tone: pillToneFromName(healthTone(health)));
  }
}

/// A pill for the status of one event.
class EventStatusPill extends StatelessWidget {
  const EventStatusPill(this.status, {super.key});

  final String status;

  @override
  Widget build(BuildContext context) {
    return StatusPill(eventStatusLabel(status), tone: pillToneFromName(eventStatusTone(status)));
  }
}

/// A pill for the result of one sync log entry.
class SyncStatusPill extends StatelessWidget {
  const SyncStatusPill(this.status, {super.key});

  final String status;

  @override
  Widget build(BuildContext context) {
    return StatusPill(syncStatusLabel(status), tone: pillToneFromName(syncStatusTone(status)));
  }
}

/// A row of figures: waiting, failed, skipped, sent in the last day.
class EventCountStrip extends StatelessWidget {
  const EventCountStrip(this.counts, {super.key});

  final EventCounts counts;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _Figure(value: counts.pending, label: 'Waiting'),
        _Figure(value: counts.failed, label: 'Failed', alert: counts.failed > 0),
        _Figure(value: counts.skipped, label: 'Skipped', alert: counts.skipped > 0),
        _Figure(value: counts.sent24h, label: 'Sent in 24 hours'),
      ],
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.value, required this.label, this.alert = false});

  final int value;
  final String label;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$value',
            style: context.textStyles.headlineSmall?.copyWith(color: alert ? palette.danger : null),
          ),
          const SizedBox(height: 2),
          Text(label, style: context.textStyles.bodySmall?.copyWith(color: palette.muted)),
        ],
      ),
    );
  }
}

/// Copies text and says so.
Future<void> copyText(BuildContext context, String text, String message) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) showToast(context, message);
}

/// Shows a new inbound key once. The key cannot be read again, so the dialog says so and offers to
/// copy it. Returns when the dialog is closed.
Future<void> showInboundKeyDialog(BuildContext context, String key) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Your new inbound key'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Copy it now and give it to the other system. For your safety it is shown only once. '
            'If you lose it, create a new key, which stops the old one.',
            style: dialogContext.textStyles.bodyMedium,
          ),
          const SizedBox(height: Sp.lg),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(Sp.md),
            decoration: BoxDecoration(
              color: dialogContext.palette.paper,
              borderRadius: BorderRadius.circular(Rad.control),
              border: Border.all(color: dialogContext.palette.line),
            ),
            child: SelectableText(
              key,
              style: dialogContext.textStyles.bodyMedium?.copyWith(fontFamily: 'monospace'),
            ),
          ),
        ],
      ),
      actions: [
        AppButton(
          label: 'Copy key',
          icon: Icons.copy_rounded,
          kind: AppButtonKind.secondary,
          onPressed: () => copyText(dialogContext, key, 'Key copied'),
        ),
        AppButton(label: 'I have saved it', onPressed: () => Navigator.of(dialogContext).pop()),
      ],
    ),
  );
}

/// A label and a value on one line, with a copy button when [copyable] is set.
class InfoLine extends StatelessWidget {
  const InfoLine({super.key, required this.label, required this.value, this.copyable = false});

  final String label;
  final String value;
  final bool copyable;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Sp.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(label, style: context.textStyles.bodySmall?.copyWith(color: palette.muted)),
          ),
          Expanded(child: SelectableText(value, style: context.textStyles.bodyMedium)),
          if (copyable)
            IconButton(
              tooltip: 'Copy $label',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.copy_rounded, size: 18),
              onPressed: () => copyText(context, value, 'Copied'),
            ),
        ],
      ),
    );
  }
}
