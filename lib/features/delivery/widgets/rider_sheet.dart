import 'package:flutter/material.dart';

import '../../../core/logic/bd_phone.dart';
import '../../../core/widgets/widgets.dart';
import '../delivery_logic.dart';
import '../delivery_models.dart';

/// What the person chose in the rider sheet.
class RiderPick {
  const RiderPick({this.riderId, this.name, this.phone, this.reference});

  /// Takes the rider off the order.
  const RiderPick.none() : this();

  final String? riderId;
  final String? name;
  final String? phone;
  final String? reference;

  bool get isNone => riderId == null && (name ?? '').trim().isEmpty;
}

/// Lets the person choose who carries an order: a rider from the list, or a
/// courier given by name. Returns null when dismissed.
Future<RiderPick?> showRiderSheet(
  BuildContext context, {
  required DeliveryOrder order,
  required List<Rider> riders,
  bool sendOut = false,
  String? provider,
}) {
  return showAppSheet<RiderPick>(
    context,
    title: sendOut ? 'Send out with' : 'Choose a rider',
    builder: (sheetContext) => _RiderSheetBody(order: order, riders: riders, sendOut: sendOut, provider: provider),
  );
}

class _RiderSheetBody extends StatefulWidget {
  const _RiderSheetBody({required this.order, required this.riders, required this.sendOut, this.provider});

  final DeliveryOrder order;
  final List<Rider> riders;
  final bool sendOut;
  final String? provider;

  @override
  State<_RiderSheetBody> createState() => _RiderSheetBodyState();
}

class _RiderSheetBodyState extends State<_RiderSheetBody> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _phone = TextEditingController();
  final TextEditingController _ref = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _ref.dispose();
    super.dispose();
  }

  void _useCourier() {
    final name = _name.text.trim();
    final phone = _phone.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter the name of the courier or rider.');
      return;
    }
    if (phone.isNotEmpty && !BdPhone.isValid(phone)) {
      setState(() => _error = 'The mobile number should look like 01XXXXXXXXX.');
      return;
    }
    Navigator.of(context).pop(RiderPick(name: name, phone: phone, reference: _ref.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final riders = chooseableRiders(widget.riders);
    final order = widget.order;
    final canTakeOff = order.hasRider && order.status != 'out_for_delivery' && !widget.sendOut;

    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 0, 2, Sp.md),
            child: Text(
              'Order #${order.orderNo}${order.hasRider ? '. Now with ${order.riderName}.' : ''}',
              style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
            ),
          ),
          if (riders.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Sp.md),
              child: Text(
                'No riders are set up yet. Add them under Riders, or enter a courier below.',
                style: context.textStyles.bodyMedium?.copyWith(color: palette.muted),
              ),
            )
          else
            ListGroup(
              children: [
                for (final rider in riders)
                  ListRow(
                    leading: IconBadge(rider.isThirdParty ? Icons.local_shipping_outlined : Icons.two_wheeler_rounded),
                    title: rider.name,
                    subtitle: [
                      if (rider.isThirdParty && (rider.providerName ?? '').isNotEmpty) rider.providerName!,
                      riderLoadText(rider),
                    ].join(', '),
                    trailing: rider.id == order.riderId
                        ? const StatusPill('Chosen', tone: PillTone.success)
                        : const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).pop(RiderPick(riderId: rider.id)),
                  ),
              ],
            ),
          const SizedBox(height: Sp.lg),
          FormSection(
            title: widget.provider == null ? 'Someone not on the list' : 'Courier (${widget.provider})',
            subtitle: 'Use this for a courier you booked outside the app.',
            children: [
              AppTextField(
                label: 'Name',
                controller: _name,
                textCapitalization: TextCapitalization.words,
                prefixIcon: Icons.person_outline_rounded,
              ),
              AppTextField(
                label: 'Mobile number',
                optional: true,
                controller: _phone,
                keyboardType: TextInputType.phone,
                prefixIcon: Icons.phone_outlined,
                hint: '01XXXXXXXXX',
              ),
              AppTextField(
                label: 'Tracking number',
                optional: true,
                controller: _ref,
                prefixIcon: Icons.confirmation_number_outlined,
              ),
              if (_error != null)
                Text(_error!, style: context.textStyles.bodySmall?.copyWith(color: palette.danger)),
              AppButton(
                label: 'Use this courier',
                kind: AppButtonKind.secondary,
                expand: true,
                onPressed: _useCourier,
              ),
            ],
          ),
          if (canTakeOff) ...[
            const SizedBox(height: Sp.md),
            AppButton(
              label: 'Take the rider off this order',
              kind: AppButtonKind.text,
              expand: true,
              onPressed: () => Navigator.of(context).pop(const RiderPick.none()),
            ),
          ],
        ],
      ),
    );
  }
}
