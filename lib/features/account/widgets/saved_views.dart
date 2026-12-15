import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logic/money.dart';
import '../../ordering/order_labels.dart';
import '../../ordering/widgets/checkout_parts.dart';
import '../../public_menu/public_menu_models.dart';
import '../../public_menu/widgets/menu_scope.dart';
import '../account_logic.dart';
import '../account_models.dart';
import '../account_providers.dart';
import '../account_repository.dart';
import 'account_views.dart';

// ---- saved dishes and addresses -------------------------------------------------------------

class SavedTab extends ConsumerStatefulWidget {
  const SavedTab({
    super.key,
    required this.data,
    required this.token,
    required this.account,
    required this.onOpenItem,
  });

  final PublicMenuData data;
  final String token;
  final CustomerAccount account;
  final ValueChanged<PublicItem> onOpenItem;

  @override
  ConsumerState<SavedTab> createState() => _SavedTabState();
}

class _SavedTabState extends ConsumerState<SavedTab> {
  SavedAddress? _editing;
  bool _adding = false;
  String? _error;
  String? _busy;

  String get _businessId => widget.data.business.id;

  void _refresh() => ref.invalidate(customerAccountProvider(_businessId));

  Future<void> _removeFavourite(FavouriteDish dish) async {
    setState(() => _busy = dish.itemId);
    try {
      await ref.read(accountRepositoryProvider).toggleFavourite(_businessId, widget.token, dish.itemId);
      _refresh();
    } catch (_) {
      if (mounted) setState(() => _error = accountErrorText(null, bangla: context.menu.bangla));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _delete(SavedAddress address) async {
    final bangla = context.menu.bangla;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(pick(bangla, 'Delete this address?', 'ঠিকানাটি মুছবেন?')),
        content: Text(address.summary),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(pick(bangla, 'Keep', 'রাখুন')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(pick(bangla, 'Delete', 'মুছুন')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = address.id);
    try {
      final error = await ref.read(accountRepositoryProvider).deleteAddress(_businessId, widget.token, address.id);
      if (!mounted) return;
      setState(() => _error = error == null ? null : accountErrorText(error, bangla: bangla));
      _refresh();
    } catch (_) {
      if (mounted) setState(() => _error = accountErrorText(null, bangla: bangla));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  void _finishEdit() {
    setState(() {
      _editing = null;
      _adding = false;
    });
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final account = widget.account;

    if (_editing != null || _adding) {
      return AddressForm(
        businessId: _businessId,
        token: widget.token,
        initial: _editing,
        onDone: _finishEdit,
        onCancel: () => setState(() {
          _editing = null;
          _adding = false;
        }),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) ...[
          CheckoutNotice(messages: [_error!], caution: true),
          const SizedBox(height: 10),
        ],
        Text(pick(bangla, 'Favourite dishes', 'প্রিয় খাবার'), style: menu.text(15, weight: FontWeight.w800)),
        const SizedBox(height: 8),
        if (account.favourites.isEmpty)
          AccountCard(
            child: Text(
              pick(
                bangla,
                'Tap the heart on a dish to save it here.',
                'কোনো খাবারের হার্টে ট্যাপ করলে এখানে সংরক্ষণ হবে।',
              ),
              style: menu.text(13.5, color: menu.palette.muted, height: 1.4),
            ),
          )
        else
          AccountCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Column(
              children: [
                for (final dish in account.favourites)
                  _FavouriteRow(
                    dish: dish,
                    busy: _busy == dish.itemId,
                    currency: menu.currency,
                    onOpen: () {
                      for (final item in widget.data.items) {
                        if (item.id == dish.itemId) {
                          widget.onOpenItem(item);
                          return;
                        }
                      }
                    },
                    onRemove: () => _removeFavourite(dish),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 22),
        Row(
          children: [
            Expanded(
              child: Text(pick(bangla, 'Saved addresses', 'সংরক্ষিত ঠিকানা'), style: menu.text(15, weight: FontWeight.w800)),
            ),
            TextButton.icon(
              onPressed: () => setState(() => _adding = true),
              icon: Icon(Icons.add_rounded, size: 18, color: menu.accent),
              label: Text(
                pick(bangla, 'Add', 'যোগ করুন'),
                style: menu.text(13.5, weight: FontWeight.w800, color: menu.accent),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (account.addresses.isEmpty)
          AccountCard(
            child: Text(
              pick(
                bangla,
                'Save a delivery address once and use it at checkout.',
                'ডেলিভারির ঠিকানা একবার সংরক্ষণ করুন, চেকআউটে ব্যবহার করুন।',
              ),
              style: menu.text(13.5, color: menu.palette.muted, height: 1.4),
            ),
          )
        else
          for (final address in account.addresses)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: AccountCard(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  (address.label ?? '').trim().isEmpty
                                      ? pick(bangla, 'Address', 'ঠিকানা')
                                      : address.label!.trim(),
                                  style: menu.text(14.5, weight: FontWeight.w800),
                                ),
                              ),
                              if (address.isDefault) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: menu.accent.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    pick(bangla, 'Default', 'ডিফল্ট'),
                                    style: menu.text(11, weight: FontWeight.w800, color: menu.accent),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(address.summary, style: menu.text(13.5, color: menu.palette.muted, height: 1.4)),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: pick(bangla, 'Edit', 'সম্পাদনা'),
                      icon: const Icon(Icons.edit_outlined, size: 20),
                      onPressed: _busy == address.id ? null : () => setState(() => _editing = address),
                    ),
                    IconButton(
                      tooltip: pick(bangla, 'Delete', 'মুছুন'),
                      icon: const Icon(Icons.delete_outline_rounded, size: 20),
                      onPressed: _busy == address.id ? null : () => _delete(address),
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

class _FavouriteRow extends StatelessWidget {
  const _FavouriteRow({
    required this.dish,
    required this.busy,
    required this.currency,
    required this.onOpen,
    required this.onRemove,
  });

  final FavouriteDish dish;
  final bool busy;
  final String currency;
  final VoidCallback onOpen;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(dish.name(bangla: bangla), style: menu.text(14.5, weight: FontWeight.w700)),
                  if (dish.price > 0)
                    Text(
                      formatMoney(dish.price, currency: currency, bangla: bangla),
                      style: menu.text(12.5, color: menu.palette.muted),
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: pick(bangla, 'Remove from favourites', 'প্রিয় থেকে সরান'),
              icon: Icon(Icons.favorite_rounded, color: menu.accent),
              onPressed: busy ? null : onRemove,
            ),
          ],
        ),
      ),
    );
  }
}

/// Add or change one saved address.
class AddressForm extends ConsumerStatefulWidget {
  const AddressForm({
    super.key,
    required this.businessId,
    required this.token,
    required this.onDone,
    required this.onCancel,
    this.initial,
  });

  final String businessId;
  final String token;
  final SavedAddress? initial;
  final VoidCallback onDone;
  final VoidCallback onCancel;

  @override
  ConsumerState<AddressForm> createState() => _AddressFormState();
}

class _AddressFormState extends ConsumerState<AddressForm> {
  late final TextEditingController _label = TextEditingController(text: widget.initial?.label ?? '');
  late final TextEditingController _district = TextEditingController(text: widget.initial?.district ?? '');
  late final TextEditingController _thana = TextEditingController(text: widget.initial?.thana ?? '');
  late final TextEditingController _area = TextEditingController(text: widget.initial?.area ?? '');
  late final TextEditingController _address = TextEditingController(text: widget.initial?.address ?? '');
  late final TextEditingController _notes = TextEditingController(text: widget.initial?.instructions ?? '');
  late bool _default = widget.initial?.isDefault ?? false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _label.dispose();
    _district.dispose();
    _thana.dispose();
    _area.dispose();
    _address.dispose();
    _notes.dispose();
    super.dispose();
  }

  String? _clean(TextEditingController c) {
    final t = c.text.trim();
    return t.isEmpty ? null : t;
  }

  Future<void> _save() async {
    final bangla = context.menu.bangla;
    if (_address.text.trim().isEmpty) {
      setState(() => _error = accountErrorText('address_required', bangla: bangla));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final initial = widget.initial;
    final address = SavedAddress(
      id: initial?.id ?? '',
      label: _clean(_label),
      district: _clean(_district),
      thana: _clean(_thana),
      area: _clean(_area),
      address: _address.text.trim(),
      instructions: _clean(_notes),
      isDefault: _default,
    );
    try {
      final error = await ref
          .read(accountRepositoryProvider)
          .saveAddress(widget.businessId, widget.token, address, isNew: initial == null);
      if (!mounted) return;
      if (error == null) {
        widget.onDone();
      } else {
        setState(() {
          _busy = false;
          _error = accountErrorText(error, bangla: bangla);
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = accountErrorText(null, bangla: bangla);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.initial == null
              ? pick(bangla, 'New address', 'নতুন ঠিকানা')
              : pick(bangla, 'Edit address', 'ঠিকানা সম্পাদনা'),
          style: menu.text(18, weight: FontWeight.w800),
        ),
        const SizedBox(height: 12),
        CheckoutField(
          label: pick(bangla, 'Name of the place (Home, Office)', 'জায়গার নাম (বাসা, অফিস)'),
          controller: _label,
          optional: true,
          maxLength: 40,
        ),
        CheckoutField(
          label: pick(bangla, 'Full address', 'পূর্ণ ঠিকানা'),
          controller: _address,
          maxLines: 2,
          maxLength: 240,
        ),
        CheckoutField(label: pick(bangla, 'Area', 'এলাকা'), controller: _area, optional: true, maxLength: 80),
        CheckoutField(label: pick(bangla, 'Thana', 'থানা'), controller: _thana, optional: true, maxLength: 80),
        CheckoutField(label: pick(bangla, 'District', 'জেলা'), controller: _district, optional: true, maxLength: 80),
        CheckoutField(
          label: pick(bangla, 'Note for the rider', 'রাইডারের জন্য নোট'),
          controller: _notes,
          optional: true,
          maxLines: 2,
          maxLength: 200,
          textInputAction: TextInputAction.done,
        ),
        SwitchListTile(
          value: _default,
          onChanged: _busy ? null : (v) => setState(() => _default = v),
          contentPadding: EdgeInsets.zero,
          activeThumbColor: menu.accent,
          title: Text(pick(bangla, 'Use as my default address', 'ডিফল্ট ঠিকানা হিসেবে রাখুন'), style: menu.text(14)),
        ),
        if (_error != null) ...[
          CheckoutNotice(messages: [_error!], caution: true),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _busy ? null : widget.onCancel,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  side: BorderSide(color: menu.palette.line),
                  foregroundColor: menu.palette.muted,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: Text(pick(bangla, 'Cancel', 'বাতিল')),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                onPressed: _busy ? null : _save,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  backgroundColor: menu.brand,
                  foregroundColor: menu.onBrand,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: _busy
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2.2, color: menu.onBrand),
                      )
                    : Text(pick(bangla, 'Save', 'সংরক্ষণ')),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ---- profile --------------------------------------------------------------------------------

class ProfileTab extends ConsumerStatefulWidget {
  const ProfileTab({super.key, required this.data, required this.token, required this.customer});

  final PublicMenuData data;
  final String token;
  final CustomerInfo customer;

  @override
  ConsumerState<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends ConsumerState<ProfileTab> {
  late final TextEditingController _name = TextEditingController(text: widget.customer.name ?? '');
  late final TextEditingController _email = TextEditingController(text: widget.customer.email ?? '');
  late int? _month = widget.customer.birthMonth;
  late int? _day = widget.customer.birthDay;
  late String _language = widget.customer.language == 'en' ? 'en' : 'bn';
  late bool _consent = widget.customer.marketingConsent;
  bool _busy = false;
  bool _saved = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final bangla = context.menu.bangla;
    final problem = validateProfile(birthMonth: _month, birthDay: _day);
    if (problem != null) {
      setState(() {
        _saved = false;
        _error = accountErrorText(problem, bangla: bangla);
      });
      return;
    }
    setState(() {
      _busy = true;
      _saved = false;
      _error = null;
    });
    try {
      final error = await ref.read(accountRepositoryProvider).updateProfile(
            widget.data.business.id,
            widget.token,
            profileToRpc(
              name: _name.text,
              email: _email.text,
              language: _language,
              marketingConsent: _consent,
              birthMonth: _month,
              birthDay: _day,
            ),
          );
      if (!mounted) return;
      if (error == null) {
        ref.invalidate(customerAccountProvider(widget.data.business.id));
        setState(() {
          _busy = false;
          _saved = true;
        });
      } else {
        setState(() {
          _busy = false;
          _error = accountErrorText(error, bangla: bangla);
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = accountErrorText(null, bangla: bangla);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final maxDay = _month == null ? 31 : daysInBirthMonth(_month!);
    final months = <int>[for (var i = 1; i <= 12; i++) i];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CheckoutField(
          label: pick(bangla, 'Name', 'নাম'),
          controller: _name,
          optional: true,
          maxLength: 120,
          autofillHints: const [AutofillHints.name],
        ),
        CheckoutField(
          label: pick(bangla, 'Email', 'ইমেইল'),
          controller: _email,
          optional: true,
          maxLength: 160,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          textInputAction: TextInputAction.done,
        ),
        const SizedBox(height: 4),
        Text(pick(bangla, 'Birthday', 'জন্মদিন'), style: menu.text(14, weight: FontWeight.w800)),
        const SizedBox(height: 2),
        Text(
          pick(bangla, 'Some restaurants send a gift on your birthday.', 'কিছু রেস্টুরেন্ট জন্মদিনে উপহার দেয়।'),
          style: menu.text(12.5, color: menu.palette.muted),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: DropdownButtonFormField<int?>(
                key: ValueKey('month-$_month'),
                initialValue: _month,
                isExpanded: true,
                decoration: _decoration(menu, pick(bangla, 'Month', 'মাস')),
                items: [
                  DropdownMenuItem<int?>(value: null, child: Text(pick(bangla, 'Not set', 'দেওয়া নেই'))),
                  for (final m in months) DropdownMenuItem<int?>(value: m, child: Text(monthName(m, bangla: bangla))),
                ],
                onChanged: _busy
                    ? null
                    : (v) => setState(() {
                          _month = v;
                          if (v == null) {
                            _day = null;
                          } else if (_day != null && _day! > daysInBirthMonth(v)) {
                            _day = daysInBirthMonth(v);
                          }
                        }),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: DropdownButtonFormField<int?>(
                key: ValueKey('day-$_month-$_day'),
                initialValue: _day,
                isExpanded: true,
                decoration: _decoration(menu, pick(bangla, 'Day', 'তারিখ')),
                items: [
                  const DropdownMenuItem<int?>(value: null, child: Text('-')),
                  for (var d = 1; d <= maxDay; d++)
                    DropdownMenuItem<int?>(value: d, child: Text(bangla ? toBanglaDigits('$d') : '$d')),
                ],
                onChanged: _busy ? null : (v) => setState(() => _day = v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(pick(bangla, 'Messages language', 'বার্তার ভাষা'), style: menu.text(14, weight: FontWeight.w800)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            PickChip(label: 'বাংলা', selected: _language == 'bn', onTap: () => setState(() => _language = 'bn')),
            PickChip(label: 'English', selected: _language == 'en', onTap: () => setState(() => _language = 'en')),
          ],
        ),
        SwitchListTile(
          value: _consent,
          onChanged: _busy ? null : (v) => setState(() => _consent = v),
          contentPadding: EdgeInsets.zero,
          activeThumbColor: menu.accent,
          title: Text(
            pick(bangla, 'Send me offers and news', 'আমাকে অফার ও খবর পাঠান'),
            style: menu.text(14),
          ),
        ),
        if (_error != null) ...[
          CheckoutNotice(messages: [_error!], caution: true),
          const SizedBox(height: 8),
        ],
        if (_saved)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              pick(bangla, 'Saved.', 'সংরক্ষণ হয়েছে।'),
              style: menu.text(13.5, weight: FontWeight.w700, color: menu.palette.open),
            ),
          ),
        FilledButton(
          onPressed: _busy ? null : _save,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(50),
            backgroundColor: menu.brand,
            foregroundColor: menu.onBrand,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          child: _busy
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2.4, color: menu.onBrand),
                )
              : Text(pick(bangla, 'Save changes', 'পরিবর্তন সংরক্ষণ')),
        ),
      ],
    );
  }

  InputDecoration _decoration(MenuLook menu, String label) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: menu.palette.line),
    );
    return InputDecoration(
      labelText: label,
      filled: true,
      fillColor: menu.palette.surface,
      border: border,
      enabledBorder: border,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: menu.accent, width: 1.6),
      ),
    );
  }
}
