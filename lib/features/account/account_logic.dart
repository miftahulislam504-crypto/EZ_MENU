import '../../core/logic/bd_phone.dart';
import '../../core/logic/money.dart';
import '../ordering/cart_builders.dart';
import '../ordering/cart_logic.dart';
import '../ordering/growth_models.dart';
import '../ordering/order_labels.dart';
import '../public_menu/public_menu_logic.dart';
import '../public_menu/public_menu_models.dart';
import 'account_models.dart';

/// Pure rules of the customer account on the menu: the sign in form, how a
/// loyalty tier is shown, and how an earlier order becomes cart lines again.

const int kCodeLength = 6;

/// The mobile number as the database wants it (`01XXXXXXXXX`), or null.
String? signInPhone(String input) => BdPhone.normalize(input);

/// Keeps only the digits of a code typed or pasted (Bangla digits included)
/// and cuts it to [kCodeLength].
String cleanCode(String input) {
  final digits = BdPhone.asciiDigits(input).replaceAll(RegExp(r'[^0-9]'), '');
  return digits.length > kCodeLength ? digits.substring(0, kCodeLength) : digits;
}

bool isCompleteCode(String input) => cleanCode(input).length == kCodeLength;

/// What the "send code" button says while the customer has to wait.
String resendText(int secondsLeft, {required bool bangla}) {
  if (secondsLeft <= 0) return pick(bangla, 'Send the code again', 'কোড আবার পাঠান');
  final n = bangla ? toBanglaDigits('$secondsLeft') : '$secondsLeft';
  return pick(bangla, 'Send again in ${n}s', '$n সেকেন্ড পরে আবার পাঠান');
}

/// "1,250 points" / "১,২৫০ পয়েন্ট".
String pointsText(int points, {required bool bangla}) {
  final n = formatAmount(points, bangla: bangla);
  if (bangla) return '$n পয়েন্ট';
  return points == 1 ? '$n point' : '$n points';
}

/// 0 to 1: how far the customer is towards the next tier. 1 at the top tier.
double tierProgress(LoyaltyAccount account) {
  final need = account.nextTierPoints;
  if (need == null) return 1;
  if (need <= 0) return 1;
  final total = account.lifetime + need;
  if (total <= 0) return 0;
  final value = account.lifetime / total;
  if (value < 0) return 0;
  if (value > 1) return 1;
  return value;
}

/// "250 more points to Gold", or an empty text at the top tier.
String tierProgressText(LoyaltyAccount account, {required bool bangla}) {
  final need = account.nextTierPoints;
  final next = account.nextTierName(bangla: bangla);
  if (need == null || need <= 0 || next == null) return '';
  final points = pointsText(need, bangla: bangla);
  return pick(bangla, '$points more to reach $next', '$next পেতে আরও $points');
}

/// The value of a balance in money: 500 points at 0.5 each is worth 250.
double pointsValue(int points, double redeemValue) => points <= 0 || redeemValue <= 0 ? 0 : points * redeemValue;

const List<String> _monthsEn = <String>[
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

const List<String> _monthsBn = <String>[
  'জানুয়ারি',
  'ফেব্রুয়ারি',
  'মার্চ',
  'এপ্রিল',
  'মে',
  'জুন',
  'জুলাই',
  'আগস্ট',
  'সেপ্টেম্বর',
  'অক্টোবর',
  'নভেম্বর',
  'ডিসেম্বর',
];

/// The name of month 1 to 12, or an empty text for anything else.
String monthName(int month, {required bool bangla}) {
  if (month < 1 || month > 12) return '';
  return bangla ? _monthsBn[month - 1] : _monthsEn[month - 1];
}

/// Birthday as "14 March", or an empty text when it is not set.
String birthdayText(CustomerInfo customer, {required bool bangla}) {
  final month = customer.birthMonth;
  final day = customer.birthDay;
  if (month == null || day == null || month < 1 || month > 12 || day < 1 || day > 31) return '';
  return '${bangla ? toBanglaDigits('$day') : '$day'} ${monthName(month, bangla: bangla)}';
}

/// The days in a month the form can offer (February takes 29 for leap years).
int daysInBirthMonth(int month) {
  switch (month) {
    case 2:
      return 29;
    case 4:
    case 6:
    case 9:
    case 11:
      return 30;
    default:
      return 31;
  }
}

/// Checks the profile form. Returns the error code the database would give,
/// so the same [accountErrorText] words are used, or null when it is fine.
String? validateProfile({int? birthMonth, int? birthDay}) {
  if ((birthMonth == null) != (birthDay == null)) return 'birthday_incomplete';
  if (birthMonth == null || birthDay == null) return null;
  if (birthMonth < 1 || birthMonth > 12) return 'birthday_invalid';
  if (birthDay < 1 || birthDay > daysInBirthMonth(birthMonth)) return 'birthday_invalid';
  return null;
}

/// The body for `update_customer_profile`.
Map<String, dynamic> profileToRpc({
  required String name,
  required String email,
  required String language,
  required bool marketingConsent,
  int? birthMonth,
  int? birthDay,
}) =>
    <String, dynamic>{
      'name': name.trim(),
      'email': email.trim(),
      'language': language,
      'marketing_consent': marketingConsent,
      'birth_month': birthMonth,
      'birth_day': birthDay,
    };

// ---- order again ----------------------------------------------------------------------------

/// The cart lines rebuilt from an earlier order, and the names of the lines
/// that could not be added again (sold out, removed or changed since).
class ReorderOutcome {
  const ReorderOutcome({this.lines = const <CartLine>[], this.skipped = const <String>[]});

  final List<CartLine> lines;
  final List<String> skipped;

  bool get isEmpty => lines.isEmpty;
  bool get hasSkipped => skipped.isNotEmpty;
}

/// Rebuilds the cart lines of [plan] from the menu as it is now. A dish that
/// is not on sale, an option that is gone or a combo that cannot be completed
/// is left out and named in [ReorderOutcome.skipped]. Prices always come from
/// today's menu.
ReorderOutcome buildReorder(
  ReorderPlan plan,
  PublicMenuData data,
  List<PublicCombo> combos, {
  required bool bangla,
}) {
  final skipped = <String>[];
  var cart = const <CartLine>[];

  for (final line in plan.lines) {
    final label = line.name(bangla: bangla);
    CartLine? built;
    if (line.isCombo) {
      built = _comboLine(line, combos);
    } else {
      built = _dishLine(line, data.items);
    }
    if (built == null) {
      skipped.add(label.isEmpty ? pick(bangla, 'A dish', 'একটি খাবার') : label);
      continue;
    }
    final result = cartAdd(cart, built);
    if (result.status == CartAddStatus.full) {
      skipped.add(label.isEmpty ? cartLineName(built, bangla: bangla) : label);
      continue;
    }
    cart = result.lines;
  }
  return ReorderOutcome(lines: cart, skipped: skipped);
}

CartLine? _comboLine(ReorderLine line, List<PublicCombo> combos) {
  PublicCombo? combo;
  for (final c in combos) {
    if (c.id == line.comboId) combo = c;
  }
  if (combo == null || !combo.orderable) return null;
  if (!combo.check(line.picks).ok) return null;
  return cartLineForCombo(combo, line.picks, quantity: line.quantity, note: line.note);
}

CartLine? _dishLine(ReorderLine line, List<PublicItem> items) {
  PublicItem? item;
  for (final i in items) {
    if (i.id == line.itemId) item = i;
  }
  if (item == null || !item.availability.canOrder) return null;
  final chosen = line.optionIds.toSet();
  final selections = <String, Set<String>>{};
  for (final group in item.optionGroups) {
    final ids = <String>{
      for (final option in group.options)
        if (chosen.contains(option.id)) option.id,
    };
    if (ids.isNotEmpty) selections[group.id] = ids;
  }
  // Options the dish no longer has would silently change what is ordered.
  var found = 0;
  for (final ids in selections.values) {
    found += ids.length;
  }
  if (found != chosen.length) return null;
  final price = priceFor(item, selections);
  if (!price.isValid) return null;
  return cartLineFor(item, selections, quantity: line.quantity, note: line.note);
}
