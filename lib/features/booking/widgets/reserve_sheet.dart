import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../app/routes.dart';
import '../../../core/logic/bd_phone.dart';
import '../../account/customer_token.dart';
import '../../ordering/order_labels.dart' show pick;
import '../../ordering/widgets/checkout_parts.dart';
import '../../public_menu/widgets/menu_scope.dart';
import '../../public_menu/widgets/menu_sheet.dart';
import '../../reservations/reservation_models.dart' show ReservationSlot;
import '../booking_logic.dart';
import '../booking_memory.dart';
import '../booking_models.dart';
import '../booking_repository.dart';

String _clock(DateTime t, bool bangla) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  return '$h:$m ${t.hour < 12 ? pick(bangla, 'AM', 'পূর্বাহ্ণ') : pick(bangla, 'PM', 'অপরাহ্ণ')}';
}

/// The reserve a table sheet of the customer menu.
class ReserveSheet extends ConsumerStatefulWidget {
  const ReserveSheet({super.key, required this.businessId, required this.branchId, required this.onClose});

  final String businessId;
  final String branchId;
  final VoidCallback onClose;

  @override
  ConsumerState<ReserveSheet> createState() => _ReserveSheetState();
}

class _ReserveSheetState extends ConsumerState<ReserveSheet> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _note = TextEditingController();
  final String _requestId = const Uuid().v4();

  int _guests = 2;
  DateTime? _day;
  DateTime? _time;
  bool _sending = false;
  String? _error;
  BookingView? _done;
  bool _duplicate = false;

  @override
  void initState() {
    super.initState();
    BookingMemory.read(widget.businessId).then((m) {
      if (!mounted) return;
      if (_name.text.isEmpty) _name.text = m.name;
      if (_phone.text.isEmpty) _phone.text = m.phone;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickOtherDay(BookingInfo info) async {
    final now = DateTime.now();
    final first = firstBookableDay(now, info);
    final picked = await showDatePicker(
      context: context,
      initialDate: _day ?? first,
      firstDate: first,
      lastDate: DateTime(now.year, now.month, now.day + info.maxDaysAhead),
    );
    if (picked != null) {
      setState(() {
        _day = picked;
        _time = null;
        _error = null;
      });
    }
  }

  Future<void> _send(BookingInfo info, bool bangla) async {
    final problem = validateBookingForm(name: _name.text, phone: _phone.text, guests: '$_guests', info: info, bangla: bangla);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    if (_time == null) {
      setState(() => _error = pick(bangla, 'Choose a day and a time.', 'দিন ও সময় বেছে নিন।'));
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final phone = BdPhone.normalize(_phone.text) ?? _phone.text.trim();
      final result = await ref.read(bookingRepositoryProvider).create(
            widget.branchId,
            at: _time!,
            guests: _guests,
            name: _name.text.trim(),
            phone: phone,
            note: _note.text,
            bangla: bangla,
            customerToken: ref.read(customerTokenProvider(widget.businessId)),
            requestId: _requestId,
          );
      if (!mounted) return;
      if (result.ok && result.view != null) {
        await BookingMemory.remember(widget.businessId, name: _name.text.trim(), phone: phone, token: result.view!.reservation.token);
        if (!mounted) return;
        setState(() {
          _done = result.view;
          _duplicate = result.duplicate;
        });
      } else {
        ref.invalidate(bookingSlotsProvider);
        setState(() => _error = bookingErrorText(result.error, bangla: bangla));
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = pick(bangla, 'Check your connection and try again.', 'সংযোগ দেখে আবার চেষ্টা করুন।'));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final info = ref.watch(bookingInfoProvider(widget.branchId));
    final title = pick(bangla, 'Reserve a table', 'টেবিল বুক করুন');

    return MenuSheetFrame(
      title: title,
      onClose: widget.onClose,
      body: info.when(
        loading: () => SizedBox(height: 180, child: Center(child: CircularProgressIndicator(color: menu.brand))),
        error: (_, __) => _message(menu, pick(bangla, 'Could not load. Please try again.', 'লোড করা যায়নি। আবার চেষ্টা করুন।')),
        data: (i) {
          if (!i.enabled) {
            return _message(menu, pick(bangla, 'This restaurant is not taking online bookings right now.', 'এই রেস্টুরেন্ট এখন অনলাইনে বুকিং নিচ্ছে না।'));
          }
          if (_done != null) return _success(menu, _done!);
          return _form(menu, i);
        },
      ),
      footer: _done != null || info.valueOrNull?.enabled != true ? null : _footer(menu, info.value!),
    );
  }

  Widget _message(MenuLook menu, String text) => Padding(
        padding: const EdgeInsets.all(24),
        child: Text(text, style: menu.text(14, color: menu.palette.muted), textAlign: TextAlign.center),
      );

  Widget _form(MenuLook menu, BookingInfo info) {
    final bangla = menu.bangla;
    final now = DateTime.now();
    final days = bookingDays(now, info);
    final day = _day;
    final slotsAsync = day == null ? null : ref.watch(bookingSlotsProvider((branchId: widget.branchId, day: day, guests: _guests)));
    final note = info.note(bangla);

    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            info.autoConfirm
                ? pick(bangla, 'Your table is confirmed at once when one is free.', 'টেবিল খালি থাকলে সঙ্গে সঙ্গে নিশ্চিত হবে।')
                : pick(bangla, 'The restaurant will confirm your request and send you a message.', 'রেস্টুরেন্ট আপনার অনুরোধ নিশ্চিত করে বার্তা পাঠাবে।'),
            style: menu.text(13.5, color: menu.palette.muted, height: 1.45),
          ),
          if (note != null) ...[
            const SizedBox(height: 10),
            CheckoutNotice(messages: [note]),
          ],
          CheckoutSection(
            title: pick(bangla, 'Guests', 'অতিথি'),
            child: Row(
              children: [
                _RoundStep(icon: Icons.remove_rounded, onTap: _guests > info.minGuests ? () => setState(() {
                      _guests--;
                      _time = null;
                    }) : null),
                SizedBox(
                  width: 64,
                  child: Center(child: Text('$_guests', style: menu.text(20, weight: FontWeight.w800))),
                ),
                _RoundStep(icon: Icons.add_rounded, onTap: _guests < info.maxGuests ? () => setState(() {
                      _guests++;
                      _time = null;
                    }) : null),
              ],
            ),
          ),
          CheckoutSection(
            title: pick(bangla, 'Day', 'দিন'),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final d in days)
                  PickChip(
                    label: bookingDayLabel(d, now, bangla: bangla),
                    selected: day != null && day.year == d.year && day.month == d.month && day.day == d.day,
                    onTap: () => setState(() {
                      _day = d;
                      _time = null;
                      _error = null;
                    }),
                  ),
                PickChip(
                  label: pick(bangla, 'Other date', 'অন্য তারিখ'),
                  selected: day != null && !days.any((d) => d.year == day.year && d.month == day.month && d.day == day.day),
                  onTap: () => _pickOtherDay(info),
                ),
              ],
            ),
          ),
          if (slotsAsync != null)
            CheckoutSection(
              title: pick(bangla, 'Time', 'সময়'),
              child: slotsAsync.when(
                loading: () => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Center(child: CircularProgressIndicator(color: menu.brand, strokeWidth: 2.5)),
                ),
                error: (_, __) => Text(
                  pick(bangla, 'Could not load the times. Try again.', 'সময়গুলো লোড করা যায়নি। আবার চেষ্টা করুন।'),
                  style: menu.text(13.5, color: menu.palette.muted),
                ),
                data: (slots) => _timeChips(menu, slots),
              ),
            ),
          CheckoutSection(
            title: pick(bangla, 'Your details', 'আপনার তথ্য'),
            child: Column(
              children: [
                CheckoutField(
                  label: pick(bangla, 'Name', 'নাম'),
                  controller: _name,
                  autofillHints: const [AutofillHints.name],
                  onChanged: (_) => setState(() => _error = null),
                ),
                const SizedBox(height: 12),
                CheckoutField(
                  label: pick(bangla, 'Mobile number', 'মোবাইল নম্বর'),
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  autofillHints: const [AutofillHints.telephoneNumber],
                  hint: '01XXXXXXXXX',
                  onChanged: (_) => setState(() => _error = null),
                ),
                const SizedBox(height: 12),
                CheckoutField(
                  label: pick(bangla, 'Note for the restaurant', 'রেস্টুরেন্টের জন্য নোট'),
                  controller: _note,
                  optional: true,
                  maxLines: 2,
                  maxLength: 300,
                  textInputAction: TextInputAction.done,
                  hint: pick(bangla, 'Birthday, high chair, quiet corner', 'জন্মদিন, বাচ্চার চেয়ার, শান্ত কোণ'),
                ),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 14),
            CheckoutNotice(messages: [_error!], caution: true),
          ],
        ],
      ),
    );
  }

  Widget _timeChips(MenuLook menu, List<ReservationSlot> slots) {
    final bangla = menu.bangla;
    if (slots.isEmpty) {
      return Text(
        pick(bangla, 'No times to book on this day. Try another day.', 'এই দিনে বুক করার সময় নেই। অন্য দিন দেখুন।'),
        style: menu.text(13.5, color: menu.palette.muted),
      );
    }
    final open = [for (final s in slots) if (s.available) s];
    if (open.isEmpty) {
      return Text(
        pick(bangla, 'Every time of this day is full. Try another day.', 'এই দিনের সব সময় পূর্ণ। অন্য দিন দেখুন।'),
        style: menu.text(13.5, color: menu.palette.muted),
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final s in open)
          PickChip(
            label: _clock(s.at, bangla),
            selected: _time == s.at,
            onTap: () => setState(() {
              _time = s.at;
              _error = null;
            }),
          ),
      ],
    );
  }

  Widget _footer(MenuLook menu, BookingInfo info) {
    final bangla = menu.bangla;
    return Container(
      decoration: BoxDecoration(color: menu.palette.paper, border: Border(top: BorderSide(color: menu.palette.line))),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 52,
          child: FilledButton(
            onPressed: _sending ? null : () => _send(info, bangla),
            style: FilledButton.styleFrom(
              backgroundColor: menu.brand,
              foregroundColor: menu.onBrand,
              disabledBackgroundColor: menu.brand.withValues(alpha: 0.5),
              disabledForegroundColor: menu.onBrand.withValues(alpha: 0.85),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            child: Text(
              _sending
                  ? pick(bangla, 'Sending...', 'পাঠানো হচ্ছে...')
                  : (info.autoConfirm ? pick(bangla, 'Book the table', 'টেবিল বুক করুন') : pick(bangla, 'Send request', 'অনুরোধ পাঠান')),
              style: menu.text(16, weight: FontWeight.w800, color: menu.onBrand),
            ),
          ),
        ),
      ),
    );
  }

  Widget _success(MenuLook menu, BookingView view) {
    final bangla = menu.bangla;
    final r = view.reservation;
    final status = bookingStatusInfo(r.status, bangla: bangla);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.event_available_rounded, size: 52, color: menu.brand),
          const SizedBox(height: 12),
          Text(status.label, style: menu.text(20, weight: FontWeight.w800), textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Text(status.text, style: menu.text(14, color: menu.palette.muted, height: 1.45), textAlign: TextAlign.center),
          if (_duplicate) ...[
            const SizedBox(height: 8),
            Text(
              pick(bangla, 'This booking was already made, nothing was added twice.', 'এই বুকিং আগেই হয়েছে, দ্বিতীয়বার যোগ হয়নি।'),
              style: menu.text(12.5, color: menu.palette.muted),
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: menu.palette.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: menu.palette.line),
            ),
            child: Column(
              children: [
                SummaryRow(label: pick(bangla, 'Booking', 'বুকিং'), value: '#${r.number}'),
                SummaryRow(label: pick(bangla, 'Day', 'দিন'), value: bookingDayLabel(r.reservedAt, DateTime.now(), bangla: bangla)),
                SummaryRow(label: pick(bangla, 'Time', 'সময়'), value: _clock(r.reservedAt, bangla)),
                SummaryRow(label: pick(bangla, 'Guests', 'অতিথি'), value: '${r.guests}'),
              ],
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            height: 50,
            child: FilledButton(
              onPressed: () {
                widget.onClose();
                context.push(AppRoutes.publicReservation(r.token));
              },
              style: FilledButton.styleFrom(
                backgroundColor: menu.brand,
                foregroundColor: menu.onBrand,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: Text(pick(bangla, 'View my booking', 'আমার বুকিং দেখুন'), style: menu.text(15, weight: FontWeight.w800, color: menu.onBrand)),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(onPressed: widget.onClose, child: Text(pick(bangla, 'Done', 'ঠিক আছে'), style: menu.text(14.5, weight: FontWeight.w700, color: menu.brand))),
        ],
      ),
    );
  }
}

class _RoundStep extends StatelessWidget {
  const _RoundStep({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final enabled = onTap != null;
    return Material(
      color: menu.palette.surface,
      shape: CircleBorder(side: BorderSide(color: menu.palette.line)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(icon, color: enabled ? menu.palette.ink : menu.palette.muted.withValues(alpha: 0.5)),
        ),
      ),
    );
  }
}
