import '../../core/logic/money.dart';
import 'growth_models.dart';
import 'order_labels.dart';
import 'order_models.dart';

/// Wording for the customer menu: offers, combos and their choices. Pure, so it
/// is covered by unit tests. Every text comes in English and Bangla.

String _money(num value, String currency, bool bangla) => formatMoney(value, currency: currency, bangla: bangla);

String _digits(String text, bool bangla) => bangla ? toBanglaDigits(text) : text;

String _number(double value) {
  final whole = value == value.roundToDouble();
  return whole ? value.round().toString() : value.toStringAsFixed(1);
}

// ---- offers ---------------------------------------------------------------------------------

/// The short headline of an offer: "20% off", "BDT 50 off", "Buy one, get one".
String offerBadge(PublicOffer offer, {required bool bangla, String currency = 'BDT'}) {
  switch (offer.kind) {
    case 'percent':
      final n = _digits(_number(offer.value), bangla);
      return pick(bangla, '$n% off', '$n% ছাড়');
    case 'fixed':
      return pick(
        bangla,
        '${_money(offer.value, currency, false)} off',
        '${_money(offer.value, currency, true)} ছাড়',
      );
    case 'bogo':
      return pick(bangla, 'Buy and get free', 'কিনলে ফ্রি');
    case 'bundle':
      return pick(bangla, 'Bundle price', 'বান্ডেল দাম');
  }
  return pick(bangla, 'Special offer', 'বিশেষ অফার');
}

/// The small print under an offer: the minimum order, who can use it and when
/// it ends. Empty when there is nothing to add.
List<String> offerConditions(PublicOffer offer, {required bool bangla, String currency = 'BDT'}) {
  final out = <String>[];
  if (offer.minOrder > 0) {
    out.add(pick(
      bangla,
      'Orders from ${_money(offer.minOrder, currency, false)}',
      '${_money(offer.minOrder, currency, true)} বা বেশি অর্ডারে',
    ));
  }
  if (offer.orderTypes.isNotEmpty && offer.orderTypes.length < 3) {
    out.add(offer.orderTypes.map((t) => orderTypeLabel(t, bangla: bangla)).join(', '));
  }
  switch (offer.audience) {
    case 'new_customers':
      out.add(pick(bangla, 'First order only', 'প্রথম অর্ডারে'));
      break;
    case 'returning':
      out.add(pick(bangla, 'For returning guests', 'যারা আগে অর্ডার করেছেন'));
      break;
    case 'all':
      break;
    default:
      out.add(pick(bangla, 'Sign in to use it', 'ব্যবহার করতে সাইন ইন করুন'));
  }
  final end = offer.endsAt;
  if (end != null) {
    const months = <String>['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final local = end.toLocal();
    final day = _digits('${local.day} ${months[local.month - 1]}', bangla);
    out.add(pick(bangla, 'Until $day', '$day পর্যন্ত'));
  }
  return out;
}

/// Offers that apply without an account come first, then the ones that need one.
List<PublicOffer> sortOffers(List<PublicOffer> offers) {
  final list = [...offers];
  list.sort((a, b) {
    final byAccount = (a.needsAccount ? 1 : 0).compareTo(b.needsAccount ? 1 : 0);
    if (byAccount != 0) return byAccount;
    return b.value.compareTo(a.value);
  });
  return list;
}

// ---- combos ---------------------------------------------------------------------------------

/// "Save BDT 120" for a combo that costs less than its dishes one by one.
String comboSavingText(PublicCombo combo, {required bool bangla, String currency = 'BDT'}) {
  if (!combo.hasSaving) return '';
  return pick(
    bangla,
    'Save ${_money(combo.saving, currency, false)}',
    '${_money(combo.saving, currency, true)} সাশ্রয়',
  );
}

/// "Serves 2" for a combo that feeds a group.
String comboServesText(PublicCombo combo, {required bool bangla}) {
  final n = combo.serves;
  if (n == null || n < 1) return '';
  return pick(bangla, n == 1 ? 'Serves 1' : 'Serves $n', '${toBanglaDigits('$n')} জনের জন্য');
}

/// What a slot asks for: "Choose 1", "Choose up to 3", "Choose 2 to 3".
String slotRuleText(ComboSlot slot, {required bool bangla}) {
  final min = slot.minSelect;
  final max = slot.maxSelect < 1 ? 1 : slot.maxSelect;
  String n(int v) => _digits('$v', bangla);
  if (min == max) {
    return pick(bangla, 'Choose ${n(max)}', '${n(max)}টি বেছে নিন');
  }
  if (min <= 0) {
    return pick(bangla, 'Choose up to ${n(max)}', 'সর্বোচ্চ ${n(max)}টি বেছে নিন');
  }
  return pick(bangla, 'Choose ${n(min)} to ${n(max)}', '${n(min)} থেকে ${n(max)}টি বেছে নিন');
}

/// Why a combo cannot be added yet, in the customer's language. Null when the
/// picks are complete.
String? comboProblemText(PublicCombo combo, ComboPickCheck check, {required bool bangla}) {
  if (check.ok) return null;
  final slot = check.slotId == null ? null : combo.slotById(check.slotId!);
  final name = slot == null ? '' : slot.name(bangla: bangla);
  switch (check.problem) {
    case ComboPickProblem.tooFew:
      final n = _digits('${slot?.minSelect ?? 1}', bangla);
      return name.isEmpty
          ? pick(bangla, 'Choose $n more to continue', 'চালিয়ে যেতে আরও বেছে নিন')
          : pick(bangla, '$name: choose at least $n', '$name: কমপক্ষে $nটি বেছে নিন');
    case ComboPickProblem.tooMany:
      final n = _digits('${slot?.maxSelect ?? 1}', bangla);
      return name.isEmpty
          ? pick(bangla, 'Too many dishes chosen', 'অনেক বেশি খাবার বেছে নেওয়া হয়েছে')
          : pick(bangla, '$name: choose at most $n', '$name: সর্বোচ্চ $nটি বেছে নিন');
    case ComboPickProblem.unavailable:
      return pick(bangla, 'A chosen dish is not available now', 'বেছে নেওয়া একটি খাবার এখন নেই');
    case ComboPickProblem.unknown:
      return pick(bangla, 'This choice is no longer part of the combo', 'এই পছন্দটি আর কম্বোতে নেই');
    case ComboPickProblem.none:
      return null;
  }
}

/// The price shown on a dish row inside a combo: nothing when it costs nothing
/// extra, otherwise "+BDT 30".
String slotItemExtraText(ComboSlotItem item, {required bool bangla, String currency = 'BDT'}) {
  if (item.extraPrice <= 0.004) return '';
  return '+${_money(item.extraPrice, currency, bangla)}';
}

/// How many of [picks] sit in [slot].
int picksInSlot(ComboSlot slot, List<ComboPick> picks) {
  var n = 0;
  for (final p in picks) {
    if (p.slotId == slot.id) n++;
  }
  return n;
}

/// Combos that can be ordered now, best saving first.
List<PublicCombo> orderableCombos(List<PublicCombo> combos) {
  final list = [
    for (final c in combos)
      if (c.orderable) c,
  ];
  list.sort((a, b) => b.saving.compareTo(a.saving));
  return list;
}

// ---- discounts on an order --------------------------------------------------------------------

/// One line of the discount part of an order summary.
class DiscountRow {
  const DiscountRow(this.label, this.amount);

  final String label;
  final double amount;
}

/// The discounts of a quote as separate lines: every offer or code that was
/// applied, the points spent, and anything else (a discount given by the
/// restaurant) so the lines always add up to the quote's discount total. A
/// staff screen passes [manualLabel] to show the discount staff gave on a line
/// of its own.
List<DiscountRow> discountRows(OrderQuote quote, {required bool bangla, String? manualLabel}) {
  final rows = <DiscountRow>[];
  var shown = 0.0;
  for (final p in quote.promotions) {
    if (p.amount <= 0.004) continue;
    final name = p.name(bangla: bangla);
    final code = p.code;
    final label = name.isNotEmpty
        ? (code != null && code.isNotEmpty ? '$name ($code)' : name)
        : (code != null && code.isNotEmpty
            ? pick(bangla, 'Code $code', 'কোড $code')
            : pick(bangla, 'Offer', 'অফার'));
    rows.add(DiscountRow(label, p.amount));
    shown += p.amount;
  }
  if (shown < 0.004 && quote.promoDiscount > 0.004) {
    rows.add(DiscountRow(pick(bangla, 'Offer', 'অফার'), quote.promoDiscount));
    shown += quote.promoDiscount;
  }
  if (quote.loyaltyDiscount > 0.004) {
    rows.add(DiscountRow(pick(bangla, 'Points used', 'পয়েন্ট ব্যবহার'), quote.loyaltyDiscount));
    shown += quote.loyaltyDiscount;
  }
  if (manualLabel != null && quote.manualDiscount > 0.004) {
    rows.add(DiscountRow(manualLabel, quote.manualDiscount));
    shown += quote.manualDiscount;
  }
  final rest = quote.discountTotal - shown;
  if (rest > 0.004) {
    rows.add(DiscountRow(pick(bangla, 'Discount', 'ডিসকাউন্ট'), rest));
  }
  return rows;
}

/// The discounts of a placed order as separate lines: the offer or code, the
/// points spent, and a discount given by the restaurant, with its reason. The
/// reason is for staff; a printed or shared receipt passes `showReason: false`.
List<DiscountRow> orderDiscountRows(OrderHeader order, {required bool bangla, bool showReason = true}) {
  final rows = <DiscountRow>[];
  var shown = 0.0;
  if (order.promoDiscount > 0.004) {
    final label = (order.promoLabel ?? '').trim();
    final code = (order.promoCode ?? '').trim();
    final text = label.isNotEmpty
        ? (code.isNotEmpty && !label.contains(code) ? '$label ($code)' : label)
        : (code.isNotEmpty ? pick(bangla, 'Code $code', 'কোড $code') : pick(bangla, 'Offer', 'অফার'));
    rows.add(DiscountRow(text, order.promoDiscount));
    shown += order.promoDiscount;
  }
  if (order.loyaltyDiscount > 0.004) {
    final n = order.loyaltyPointsRedeemed;
    final label = n > 0
        ? pick(bangla, 'Points used ($n)', 'পয়েন্ট ব্যবহার (${toBanglaDigits('$n')})')
        : pick(bangla, 'Points used', 'পয়েন্ট ব্যবহার');
    rows.add(DiscountRow(label, order.loyaltyDiscount));
    shown += order.loyaltyDiscount;
  }
  if (order.manualDiscount > 0.004) {
    final reason = showReason ? (order.manualDiscountReason ?? '').trim() : '';
    final label = reason.isEmpty
        ? pick(bangla, 'Discount from the restaurant', 'রেস্টুরেন্টের ডিসকাউন্ট')
        : pick(bangla, 'Discount: $reason', 'ডিসকাউন্ট: $reason');
    rows.add(DiscountRow(label, order.manualDiscount));
    shown += order.manualDiscount;
  }
  final rest = order.discountTotal - shown;
  if (rest > 0.004) {
    rows.add(DiscountRow(pick(bangla, 'Discount', 'ডিসকাউন্ট'), rest));
  }
  return rows;
}

// ---- combos on a placed order -----------------------------------------------------------------

/// The lines of an order shown as the guest ordered them: a plain dish on its
/// own, and the dishes of one combo together under the combo's name.
class OrderItemGroup {
  const OrderItemGroup({required this.items, this.combo});

  final ComboLineMeta? combo;
  final List<OrderItemView> items;

  bool get isCombo => combo != null;

  double get total => items.fold<double>(0, (sum, i) => sum + i.lineTotal);
}

/// Groups the dishes that came from the same combo (same combo and instance).
/// The order of the lines is kept; a combo sits where its first dish was.
List<OrderItemGroup> groupOrderItems(List<OrderItemView> items) {
  final groups = <OrderItemGroup>[];
  final byKey = <String, List<OrderItemView>>{};
  for (final item in items) {
    final combo = item.combo;
    if (combo == null) {
      groups.add(OrderItemGroup(items: [item]));
      continue;
    }
    final key = '${combo.comboId}#${combo.instance}';
    final existing = byKey[key];
    if (existing != null) {
      existing.add(item);
    } else {
      final list = <OrderItemView>[item];
      byKey[key] = list;
      groups.add(OrderItemGroup(combo: combo, items: list));
    }
  }
  return groups;
}

// ---- reviews and complaints -------------------------------------------------------------------

/// What the guest reads when a review or a complaint was not accepted.
String feedbackErrorText(String? code, {required bool bangla}) {
  switch (code) {
    case 'already_reviewed':
      return pick(bangla, 'You have already reviewed this order.', 'এই অর্ডারের রিভিউ আপনি আগেই দিয়েছেন।');
    case 'too_early':
      return pick(
        bangla,
        'You can review once the order is served.',
        'অর্ডার পরিবেশনের পর রিভিউ দিতে পারবেন।',
      );
    case 'rating_invalid':
      return pick(bangla, 'Choose a rating from 1 to 5 stars.', '১ থেকে ৫ তারা বেছে নিন।');
    case 'comment_required':
      return pick(bangla, 'Please write a few words about the problem.', 'সমস্যাটি সম্পর্কে কয়েকটি কথা লিখুন।');
    case 'too_many':
      return pick(
        bangla,
        'You have sent several messages already. The restaurant will get back to you.',
        'আপনি ইতিমধ্যে কয়েকটি বার্তা পাঠিয়েছেন। রেস্টুরেন্ট আপনার সাথে যোগাযোগ করবে।',
      );
    case 'feedback_disabled':
      return pick(bangla, 'Feedback is not open for this restaurant.', 'এই রেস্টুরেন্টে ফিডব্যাক চালু নেই।');
    case 'not_found':
      return pick(bangla, 'This order was not found.', 'অর্ডারটি পাওয়া যায়নি।');
  }
  return pick(bangla, 'Something went wrong. Please try again.', 'কিছু একটা ঠিক হয়নি। আবার চেষ্টা করুন।');
}

/// A short word for the stars: 1 poor, 5 excellent.
String ratingWord(int rating, {required bool bangla}) {
  switch (rating) {
    case 1:
      return pick(bangla, 'Poor', 'খারাপ');
    case 2:
      return pick(bangla, 'Fair', 'মোটামুটি');
    case 3:
      return pick(bangla, 'Good', 'ভালো');
    case 4:
      return pick(bangla, 'Very good', 'খুব ভালো');
    case 5:
      return pick(bangla, 'Excellent', 'চমৎকার');
  }
  return '';
}

/// What a review's state means to the guest.
String reviewStatusText(String? status, {required bool bangla}) {
  switch (status) {
    case 'published':
      return pick(bangla, 'Shown on the menu page', 'মেনু পেজে দেখানো হচ্ছে');
    case 'hidden':
      return pick(bangla, 'Not shown publicly', 'সবার জন্য দেখানো হচ্ছে না');
    case 'pending':
    case null:
      return pick(bangla, 'Waiting for the restaurant to look at it', 'রেস্টুরেন্টের দেখার অপেক্ষায়');
  }
  return '';
}

/// Cleans the optional comment of a review: trimmed, empty becomes null.
String? cleanComment(String? text, {int max = 1000}) {
  final t = text?.trim() ?? '';
  if (t.isEmpty) return null;
  return t.length > max ? t.substring(0, max) : t;
}
