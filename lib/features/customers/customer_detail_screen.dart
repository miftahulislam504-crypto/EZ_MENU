import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/logic/bd_phone.dart';
import '../../core/logic/money.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/utils/launch.dart';
import '../../core/utils/nav.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import '../growth/growth_providers.dart';
import '../loyalty/loyalty_logic.dart';
import '../loyalty/loyalty_repository.dart';
import 'customer_models.dart';
import 'customers_providers.dart';
import 'customers_repository.dart';

/// One guest: contact, what they ordered, their points, notes and feedback.
class CustomerDetailScreen extends ConsumerWidget {
  const CustomerDetailScreen({super.key, required this.customerId});

  final String customerId;

  Future<void> _reload(WidgetRef ref) async {
    ref.invalidate(customerProfileProvider(customerId));
    try {
      await ref.read(customerProfileProvider(customerId).future);
    } catch (_) {
      // The view shows the error.
    }
  }

  Future<void> _editNote(BuildContext context, WidgetRef ref, CustomerDetail detail) async {
    final saved = await showAppSheet<bool>(
      context,
      title: 'Note about this guest',
      builder: (_) => _NoteForm(customerId: customerId, initial: detail.notes ?? ''),
    );
    if (saved == true) {
      await _reload(ref);
      if (context.mounted) showToast(context, 'Note saved.');
    }
  }

  Future<void> _adjust(BuildContext context, WidgetRef ref, CustomerDetail detail) async {
    final done = await showAppSheet<bool>(
      context,
      title: 'Change points',
      builder: (_) => _AdjustForm(customerId: customerId, balance: detail.points),
    );
    if (done == true) {
      await _reload(ref);
      if (context.mounted) showToast(context, 'Points changed.');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(accessProfileProvider);
    final async = ref.watch(customerProfileProvider(customerId));
    final currency = ref.watch(businessCurrencyProvider);
    final tiers = ref.watch(growthConfigProvider).valueOrNull?.tiers ?? const [];
    final canAdjust = access.has(Perm.discountApprove);

    return AppPage(
      title: async.valueOrNull?.detail.displayName ?? 'Customer',
      subtitle: async.valueOrNull?.detail.phone,
      leading: IconButton(
        tooltip: 'Back',
        icon: const Icon(Icons.arrow_back_rounded),
        onPressed: () => popOrGo(context, AppRoutes.customers),
      ),
      onRefresh: () => _reload(ref),
      body: AsyncValueView<CustomerProfile>(
        value: async,
        onRetry: () => _reload(ref),
        loading: const SkeletonList(rows: 6),
        data: (p) {
          final d = p.detail;
          final next = nextTier(tiers, d.lifetimePoints);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListGroup(
                title: 'Contact',
                children: [
                  ListRow(
                    title: d.phone ?? 'No phone number',
                    subtitle: d.verified ? 'Phone verified by code' : 'Phone not verified',
                    leading: const IconBadge(Icons.phone_outlined),
                    trailing: (d.phone ?? '').isEmpty
                        ? null
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Call',
                                icon: const Icon(Icons.call_outlined),
                                onPressed: () => callPhone(d.phone),
                              ),
                              IconButton(
                                tooltip: 'WhatsApp',
                                icon: const Icon(Icons.chat_outlined),
                                onPressed: () => openUrl(BdPhone.whatsappLink(d.phone!)),
                              ),
                            ],
                          ),
                  ),
                  if ((d.email ?? '').isNotEmpty)
                    ListRow(title: d.email!, leading: const IconBadge(Icons.alternate_email_rounded)),
                  if (d.birthMonth != null && d.birthDay != null)
                    ListRow(
                      title: 'Birthday ${d.birthDay} ${_monthName(d.birthMonth!)}',
                      leading: const IconBadge(Icons.cake_outlined),
                    ),
                  ListRow(
                    title: d.marketingConsent ? 'Agreed to receive offers' : 'Has not agreed to offers',
                    subtitle: d.joinedAt == null ? null : 'Joined ${shortDate(d.joinedAt!)}',
                    leading: const IconBadge(Icons.campaign_outlined),
                  ),
                ],
              ),
              const SizedBox(height: Sp.xl),
              ListGroup(
                title: 'Orders',
                children: [
                  ListRow(title: 'Orders', trailing: Text('${p.stats.orders}')),
                  ListRow(title: 'Total spent', trailing: Text(formatMoney(p.stats.spent, currency: currency))),
                  ListRow(title: 'Average order', trailing: Text(formatMoney(p.stats.average, currency: currency))),
                  if (p.stats.cancelled > 0) ListRow(title: 'Cancelled', trailing: Text('${p.stats.cancelled}')),
                  if (p.stats.firstOrderAt != null)
                    ListRow(title: 'First order', trailing: Text(shortDate(p.stats.firstOrderAt!))),
                  if (p.stats.lastOrderAt != null)
                    ListRow(title: 'Last order', trailing: Text(shortDate(p.stats.lastOrderAt!))),
                ],
              ),
              const SizedBox(height: Sp.xl),
              ListGroup(
                title: 'Points',
                trailing: canAdjust
                    ? TextButton(onPressed: () => _adjust(context, ref, d), child: const Text('Change points'))
                    : null,
                children: [
                  ListRow(
                    title: '${d.points} points',
                    subtitle: '${d.lifetimePoints} earned in all',
                    leading: const IconBadge(Icons.stars_rounded),
                    trailing: d.tierName == null ? null : StatusPill(d.tierName!, tone: PillTone.info),
                  ),
                  if (next != null)
                    ListRow(
                      title: '${next.minPoints - d.lifetimePoints} points to ${next.name}',
                      subtitle: next.earnMultiplier > 1 ? 'Earns ${next.earnMultiplier}x points' : null,
                      leading: const IconBadge(Icons.trending_up_rounded),
                    ),
                  for (final row in p.ledger.take(10))
                    ListRow(
                      title: ledgerKindLabel(row.kind),
                      subtitle: [
                        if (row.note != null) row.note!,
                        if (row.createdAt != null) shortDateTime(row.createdAt!),
                      ].join(', '),
                      dense: true,
                      trailing: Text(
                        row.points > 0 ? '+${row.points}' : '${row.points}',
                        style: context.textStyles.titleSmall,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: Sp.xl),
              ListGroup(
                title: 'Note',
                trailing: TextButton(
                  onPressed: () => _editNote(context, ref, d),
                  child: Text((d.notes ?? '').isEmpty ? 'Add note' : 'Edit'),
                ),
                children: [
                  ListRow(
                    title: (d.notes ?? '').isEmpty ? 'No note yet' : d.notes!,
                    titleColor: (d.notes ?? '').isEmpty ? context.palette.muted : null,
                    leading: const IconBadge(Icons.sticky_note_2_outlined),
                  ),
                ],
              ),
              if (p.favourites.isNotEmpty) ...[
                const SizedBox(height: Sp.xl),
                ListGroup(
                  title: 'Most ordered dishes',
                  children: [
                    for (final f in p.favourites)
                      ListRow(
                        title: f.name,
                        leading: const IconBadge(Icons.restaurant_menu_rounded),
                        trailing: Text('${f.quantity}x'),
                      ),
                  ],
                ),
              ],
              if (p.orders.isNotEmpty) ...[
                const SizedBox(height: Sp.xl),
                ListGroup(
                  title: 'Recent orders',
                  children: [
                    for (final o in p.orders)
                      ListRow(
                        title: 'Order ${o.orderNo ?? ''}'.trim(),
                        subtitle: [
                          humanize(o.status),
                          if (o.branchName.isNotEmpty) o.branchName,
                          if (o.placedAt != null) shortDateTime(o.placedAt!),
                        ].join(', '),
                        leading: const IconBadge(Icons.receipt_long_outlined),
                        trailing: Text(formatMoney(o.total, currency: currency)),
                        showChevron: true,
                        onTap: () => context.push(AppRoutes.orderDetail(o.id)),
                      ),
                  ],
                ),
              ],
              if (p.feedback.isNotEmpty) ...[
                const SizedBox(height: Sp.xl),
                ListGroup(
                  title: 'Feedback',
                  children: [
                    for (final f in p.feedback)
                      ListRow(
                        title: f.rating == null ? humanize(f.kind) : '${f.rating} out of 5',
                        subtitle: [
                          if (f.comment != null) f.comment!,
                          if (f.createdAt != null) shortDate(f.createdAt!),
                        ].join(', '),
                        leading: const IconBadge(Icons.rate_review_outlined),
                        trailing: StatusPill(humanize(f.status)),
                        showChevron: true,
                        onTap: () => context.push(AppRoutes.feedback),
                      ),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

String _monthName(int month) {
  const names = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  return names[(month - 1).clamp(0, 11)];
}

class _NoteForm extends ConsumerStatefulWidget {
  const _NoteForm({required this.customerId, required this.initial});

  final String customerId;
  final String initial;

  @override
  ConsumerState<_NoteForm> createState() => _NoteFormState();
}

class _NoteFormState extends ConsumerState<_NoteForm> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(customersRepositoryProvider).saveNote(widget.customerId, _controller.text);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() => _saving = false);
        showToast(context, friendlyError(error), isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            label: 'Note',
            hint: 'Allergies, favourite table, anything the team should know',
            controller: _controller,
            maxLines: 4,
            maxLength: 500,
            optional: true,
          ),
          const SizedBox(height: Sp.lg),
          AppButton(label: 'Save note', loading: _saving, expand: true, onPressed: _saving ? null : _save),
        ],
      ),
    );
  }
}

class _AdjustForm extends ConsumerStatefulWidget {
  const _AdjustForm({required this.customerId, required this.balance});

  final String customerId;
  final int balance;

  @override
  ConsumerState<_AdjustForm> createState() => _AdjustFormState();
}

class _AdjustFormState extends ConsumerState<_AdjustForm> {
  final TextEditingController _points = TextEditingController();
  final TextEditingController _reason = TextEditingController();
  bool _add = true;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _points.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final n = int.tryParse(_points.text.trim());
    if (n == null || n < 1) {
      setState(() => _error = 'Enter how many points to change.');
      return;
    }
    if (_reason.text.trim().isEmpty) {
      setState(() => _error = 'Give a reason, so the team can see why.');
      return;
    }
    if (!_add && n > widget.balance) {
      setState(() => _error = 'The guest only has ${widget.balance} points.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(customersRepositoryProvider).adjustPoints(widget.customerId, _add ? n : -n, _reason.text.trim());
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('The guest has ${widget.balance} points now.', style: context.textStyles.bodyMedium),
          const SizedBox(height: Sp.md),
          SegmentedChoice<bool>(
            value: _add,
            onChanged: (v) => setState(() => _add = v),
            options: const [
              ChoiceOption(value: true, label: 'Add points'),
              ChoiceOption(value: false, label: 'Take off points'),
            ],
          ),
          const SizedBox(height: Sp.md),
          AppTextField(
            label: 'Points',
            controller: _points,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          ),
          const SizedBox(height: Sp.md),
          AppTextField(label: 'Reason', hint: 'For example: order gift, mistake fixed', controller: _reason, maxLength: 200),
          if (_error != null) ...[
            const SizedBox(height: Sp.sm),
            Text(_error!, style: context.textStyles.bodySmall?.copyWith(color: context.colors.error)),
          ],
          const SizedBox(height: Sp.lg),
          AppButton(label: 'Save', loading: _saving, expand: true, onPressed: _saving ? null : _save),
        ],
      ),
    );
  }
}
