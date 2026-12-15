import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/menu_palette.dart';
import '../../core/utils/launch.dart';
import '../ordering/order_labels.dart' show pick;
import '../ordering/widgets/checkout_parts.dart';
import '../public_menu/widgets/menu_scope.dart';
import 'booking_logic.dart';
import 'booking_models.dart';
import 'booking_repository.dart';

String _clock(DateTime t, bool bangla) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  return '$h:$m ${t.hour < 12 ? pick(bangla, 'AM', 'পূর্বাহ্ণ') : pick(bangla, 'PM', 'অপরাহ্ণ')}';
}

/// The guest's page for one table booking, opened by its secret link
/// (`/r/<token>`). It follows the booking as the restaurant answers it, and
/// lets the guest cancel while the restaurant still allows it.
class PublicReservationScreen extends ConsumerStatefulWidget {
  const PublicReservationScreen({super.key, required this.token});

  final String token;

  @override
  ConsumerState<PublicReservationScreen> createState() => _PublicReservationScreenState();
}

class _PublicReservationScreenState extends ConsumerState<PublicReservationScreen> {
  static const String _languageKey = 'public_menu_language';

  BookingView? _view;
  bool _loading = true;
  bool _notFound = false;
  bool? _bangla;
  bool _busy = false;
  String? _actionError;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _loadLanguage();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_view?.reservation.isOpen ?? false) _load(silent: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _loadLanguage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_languageKey);
      if (mounted && _bangla == null) setState(() => _bangla = saved == 'bn' ? true : (saved == 'en' ? false : null));
    } catch (_) {
      // Storage may be unavailable; English is used.
    }
  }

  Future<void> _setLanguage(bool bangla) async {
    setState(() => _bangla = bangla);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_languageKey, bangla ? 'bn' : 'en');
    } catch (_) {}
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent && mounted) setState(() => _loading = _view == null);
    try {
      final view = await ref.read(bookingRepositoryProvider).tracking(widget.token);
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (view == null) {
          if (_view == null) _notFound = true;
        } else {
          _view = view;
          _notFound = false;
        }
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _cancel(MenuLook menu) async {
    final bangla = menu.bangla;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(pick(bangla, 'Cancel this booking?', 'বুকিং বাতিল করবেন?')),
        content: Text(pick(bangla, 'The table will be given to someone else.', 'টেবিলটি অন্য কাউকে দেওয়া হবে।')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(pick(bangla, 'Keep it', 'রেখে দিন'))),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(pick(bangla, 'Cancel booking', 'বাতিল করুন'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      final error = await ref.read(bookingRepositoryProvider).cancel(widget.token);
      if (!mounted) return;
      if (error != null) {
        setState(() => _actionError = error == 'too_late'
            ? pick(bangla, 'It is too late to cancel online. Please call the restaurant.', 'অনলাইনে বাতিল করার সময় শেষ। রেস্টুরেন্টে ফোন করুন।')
            : pick(bangla, 'Could not cancel. Please call the restaurant.', 'বাতিল করা যায়নি। রেস্টুরেন্টে ফোন করুন।'));
      }
      await _load(silent: true);
    } catch (_) {
      if (mounted) setState(() => _actionError = pick(bangla, 'Check your connection and try again.', 'সংযোগ দেখে আবার চেষ্টা করুন।'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  MenuLook _lookFor(BookingView? view, bool bangla) {
    final base = Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
    return MenuLook(
      palette: view == null ? MenuPalette.light : MenuPalette.of(view.business.menuTheme),
      brand: view == null ? AppColors.leaf : hexToColor(view.business.brandColor),
      currency: 'BDT',
      bangla: bangla,
      isGrid: false,
      baseText: base,
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final bangla = _bangla ?? false;
    final look = _lookFor(view, bangla);

    Widget body;
    if (view != null) {
      body = _content(view, look);
    } else if (_loading) {
      body = Center(child: CircularProgressIndicator(color: look.brand));
    } else {
      body = _message(
        look,
        icon: _notFound ? Icons.search_off_rounded : Icons.wifi_off_rounded,
        title: _notFound ? pick(bangla, 'Booking not found', 'বুকিং পাওয়া যায়নি') : pick(bangla, 'Could not load the booking', 'বুকিং লোড করা যায়নি'),
        text: _notFound
            ? pick(bangla, 'Check that you opened the full link you were given.', 'আপনাকে দেওয়া পুরো লিংকটি খুলেছেন কি না দেখুন।')
            : pick(bangla, 'Check your connection and try again.', 'সংযোগ দেখে আবার চেষ্টা করুন।'),
        retry: _notFound ? null : _load,
      );
    }

    return MenuScope(
      style: look,
      child: Scaffold(
        backgroundColor: look.palette.paper,
        body: SafeArea(child: body),
      ),
    );
  }

  Widget _message(MenuLook menu, {required IconData icon, required String title, required String text, VoidCallback? retry}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: menu.palette.muted),
            const SizedBox(height: 14),
            Text(title, style: menu.text(18, weight: FontWeight.w800), textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text(text, style: menu.text(14, color: menu.palette.muted), textAlign: TextAlign.center),
            if (retry != null) ...[
              const SizedBox(height: 18),
              FilledButton(
                onPressed: retry,
                style: FilledButton.styleFrom(
                  backgroundColor: menu.brand,
                  foregroundColor: menu.onBrand,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(pick(menu.bangla, 'Try again', 'আবার চেষ্টা করুন')),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Color _toneColor(MenuLook menu, String tone) => switch (tone) {
        'ok' => menu.palette.open,
        'bad' => menu.palette.closed,
        'wait' => menu.palette.caution,
        _ => menu.palette.muted,
      };

  Widget _content(BookingView view, MenuLook menu) {
    final bangla = menu.bangla;
    final r = view.reservation;
    final status = bookingStatusInfo(r.status, bangla: bangla);
    final color = _toneColor(menu, status.tone);
    final branch = view.branch;
    final place = [branch.address, branch.area].where((s) => (s ?? '').trim().isNotEmpty).join(', ');
    final phone = (branch.phone ?? '').isNotEmpty ? branch.phone : view.business.phone;
    final reason = r.status == 'rejected' ? r.rejectReason : (r.status == 'cancelled' ? r.cancelReason : null);
    final menuPath = (view.business.slug != null && branch.slug != null) ? '/m/${view.business.slug}/${branch.slug}' : null;

    return RefreshIndicator(
      color: menu.brand,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(view.business.name(bangla), style: menu.text(20, weight: FontWeight.w800), maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
              TextButton(
                onPressed: () => _setLanguage(!bangla),
                child: Text(bangla ? 'English' : 'বাংলা', style: menu.text(14, weight: FontWeight.w700, color: menu.brand)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(pick(bangla, 'Table booking #${r.number}', 'টেবিল বুকিং #${r.number}'), style: menu.text(14, color: menu.palette.muted)),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: color.withValues(alpha: 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(status.label, style: menu.text(18, weight: FontWeight.w800, color: color)),
                if (status.text.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(status.text, style: menu.text(14, height: 1.45)),
                ],
                if ((reason ?? '').isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(reason!, style: menu.text(13.5, color: menu.palette.muted)),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: menu.palette.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: menu.palette.line),
            ),
            child: Column(
              children: [
                SummaryRow(label: pick(bangla, 'Day', 'দিন'), value: bookingDayLabel(r.reservedAt, DateTime.now(), bangla: bangla)),
                SummaryRow(label: pick(bangla, 'Time', 'সময়'), value: '${_clock(r.reservedAt, bangla)} - ${_clock(r.endsAt, bangla)}'),
                SummaryRow(label: pick(bangla, 'Guests', 'অতিথি'), value: '${r.guests}'),
                if ((r.tableName ?? '').isNotEmpty && r.isOpen) SummaryRow(label: pick(bangla, 'Table', 'টেবিল'), value: r.tableName!),
                if ((r.customerName ?? '').isNotEmpty) SummaryRow(label: pick(bangla, 'Name', 'নাম'), value: r.customerName!),
                if ((r.note ?? '').isNotEmpty) SummaryRow(label: pick(bangla, 'Note', 'নোট'), value: r.note!),
              ],
            ),
          ),
          if (branch.name(bangla).isNotEmpty || place.isNotEmpty) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: menu.palette.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: menu.palette.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (branch.name(bangla).isNotEmpty) Text(branch.name(bangla), style: menu.text(15, weight: FontWeight.w800)),
                  if (place.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(place, style: menu.text(13.5, color: menu.palette.muted, height: 1.4)),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if ((phone ?? '').isNotEmpty)
                        _LinkChip(icon: Icons.phone_outlined, label: pick(bangla, 'Call', 'ফোন'), onTap: () => callPhone(phone)),
                      if ((branch.mapUrl ?? '').isNotEmpty)
                        _LinkChip(icon: Icons.map_outlined, label: pick(bangla, 'Directions', 'ম্যাপ'), onTap: () => openUrl(branch.mapUrl)),
                    ],
                  ),
                ],
              ),
            ),
          ],
          if (_actionError != null) ...[
            const SizedBox(height: 14),
            CheckoutNotice(messages: [_actionError!], caution: true),
          ],
          if (view.canCancel) ...[
            const SizedBox(height: 18),
            SizedBox(
              height: 50,
              child: OutlinedButton(
                onPressed: _busy ? null : () => _cancel(menu),
                style: OutlinedButton.styleFrom(
                  foregroundColor: menu.palette.closed,
                  side: BorderSide(color: menu.palette.closed.withValues(alpha: 0.5)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: Text(pick(bangla, 'Cancel booking', 'বুকিং বাতিল করুন'), style: menu.text(15, weight: FontWeight.w700, color: menu.palette.closed)),
              ),
            ),
          ] else if (r.isOpen) ...[
            const SizedBox(height: 14),
            Text(
              pick(bangla, 'It is too late to cancel online. Please call the restaurant if your plans change.', 'অনলাইনে বাতিল করার সময় শেষ। পরিকল্পনা বদলালে রেস্টুরেন্টে ফোন করুন।'),
              style: menu.text(13, color: menu.palette.muted, height: 1.45),
            ),
          ],
          if (menuPath != null) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 50,
              child: FilledButton(
                onPressed: () => context.go(menuPath),
                style: FilledButton.styleFrom(
                  backgroundColor: menu.brand,
                  foregroundColor: menu.onBrand,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: Text(pick(bangla, 'See the menu', 'মেনু দেখুন'), style: menu.text(15, weight: FontWeight.w800, color: menu.onBrand)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LinkChip extends StatelessWidget {
  const _LinkChip({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    return ActionChip(
      avatar: Icon(icon, size: 18, color: menu.brand),
      label: Text(label, style: menu.text(13.5, weight: FontWeight.w700)),
      onPressed: onTap,
      backgroundColor: menu.palette.paper,
      side: BorderSide(color: menu.palette.line),
    );
  }
}
