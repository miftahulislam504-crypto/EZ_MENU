import '../../core/utils/json_utils.dart';
import '../ordering/cart_logic.dart';
import '../ordering/growth_models.dart';
import '../ordering/order_models.dart';

/// The customer account of one restaurant (phone number plus SMS code). These
/// models are plain Dart so they can be tested without the Flutter SDK.

String _bilingual(bool bangla, String? en, String? bn) {
  final primary = bangla ? bn : en;
  final fallback = bangla ? en : bn;
  if (primary != null && primary.trim().isNotEmpty) return primary;
  return fallback ?? '';
}

class CustomerInfo {
  const CustomerInfo({
    required this.id,
    this.name,
    this.phone,
    this.email,
    this.language = 'bn',
    this.birthMonth,
    this.birthDay,
    this.marketingConsent = false,
  });

  final String id;
  final String? name;
  final String? phone;
  final String? email;
  final String language;
  final int? birthMonth;
  final int? birthDay;
  final bool marketingConsent;

  bool get hasBirthday => birthMonth != null && birthDay != null;

  /// First name, for "Hello, Rafi".
  String? get firstName {
    final n = name?.trim();
    if (n == null || n.isEmpty) return null;
    return n.split(RegExp(r'\s+')).first;
  }

  factory CustomerInfo.fromJson(Map<String, dynamic> j) => CustomerInfo(
        id: j.requireStr('id'),
        name: j.str('name'),
        phone: j.str('phone'),
        email: j.str('email'),
        language: j.str('language') ?? 'bn',
        birthMonth: j.intOrNull('birth_month'),
        birthDay: j.intOrNull('birth_day'),
        marketingConsent: j.boolean('marketing_consent'),
      );

  static CustomerInfo? tryParse(Object? json) {
    if (json is! Map) return null;
    final j = Map<String, dynamic>.from(json);
    if (j.requireStr('id').isEmpty) return null;
    return CustomerInfo.fromJson(j);
  }
}

class LoyaltyTransaction {
  const LoyaltyTransaction({
    required this.kind,
    required this.points,
    this.balanceAfter = 0,
    this.note,
    this.createdAt,
  });

  /// earn, redeem, adjust, refund, bonus, expire... (shown through [kindLabel]).
  final String kind;
  final int points;
  final int balanceAfter;
  final String? note;
  final DateTime? createdAt;

  bool get isGain => points > 0;

  factory LoyaltyTransaction.fromJson(Map<String, dynamic> j) => LoyaltyTransaction(
        kind: j.str('kind') ?? 'adjust',
        points: j.integer('points'),
        balanceAfter: j.integer('balance_after'),
        note: j.str('note'),
        createdAt: j.date('created_at'),
      );
}

String loyaltyKindLabel(String kind, {required bool bangla}) {
  switch (kind) {
    case 'earn':
      return bangla ? 'অর্ডার থেকে পয়েন্ট' : 'Points earned';
    case 'redeem':
      return bangla ? 'পয়েন্ট ব্যবহার' : 'Points used';
    case 'refund':
    case 'return':
      return bangla ? 'পয়েন্ট ফেরত' : 'Points returned';
    case 'reverse':
      return bangla ? 'পয়েন্ট সমন্বয়' : 'Points reversed';
    case 'bonus':
    case 'birthday':
      return bangla ? 'বোনাস পয়েন্ট' : 'Bonus points';
    case 'adjust':
      return bangla ? 'রেস্টুরেন্টের সমন্বয়' : 'Adjusted by the restaurant';
  }
  return bangla ? 'পয়েন্ট' : 'Points';
}

class LoyaltyAccount {
  const LoyaltyAccount({
    this.enabled = false,
    this.balance = 0,
    this.lifetime = 0,
    this.tierNameEn,
    this.tierNameBn,
    this.nextTierNameEn,
    this.nextTierNameBn,
    this.nextTierPoints,
    this.transactions = const <LoyaltyTransaction>[],
  });

  static const LoyaltyAccount off = LoyaltyAccount();

  final bool enabled;
  final int balance;
  final int lifetime;
  final String? tierNameEn;
  final String? tierNameBn;
  final String? nextTierNameEn;
  final String? nextTierNameBn;

  /// Points still needed for the next tier, null at the top tier.
  final int? nextTierPoints;
  final List<LoyaltyTransaction> transactions;

  String? tierName({required bool bangla}) {
    final v = _bilingual(bangla, tierNameEn, tierNameBn);
    return v.isEmpty ? null : v;
  }

  String? nextTierName({required bool bangla}) {
    final v = _bilingual(bangla, nextTierNameEn, nextTierNameBn);
    return v.isEmpty ? null : v;
  }

  factory LoyaltyAccount.fromJson(Map<String, dynamic> j) => LoyaltyAccount(
        enabled: j.boolean('enabled'),
        balance: j.integer('balance'),
        lifetime: j.integer('lifetime'),
        tierNameEn: j.str('tier_name_en'),
        tierNameBn: j.str('tier_name_bn'),
        nextTierNameEn: j.str('next_tier_name_en'),
        nextTierNameBn: j.str('next_tier_name_bn'),
        nextTierPoints: j.intOrNull('next_tier_points'),
        transactions: [for (final t in j.mapList('transactions')) LoyaltyTransaction.fromJson(t)],
      );
}

class SavedAddress {
  const SavedAddress({
    required this.id,
    this.label,
    this.district,
    this.thana,
    this.area,
    this.address = '',
    this.instructions,
    this.isDefault = false,
  });

  final String id;
  final String? label;
  final String? district;
  final String? thana;
  final String? area;
  final String address;
  final String? instructions;
  final bool isDefault;

  /// One line for lists: "Home - House 4, Road 2, Dhanmondi".
  String get summary {
    final parts = <String>[
      address,
      if (area != null && area!.trim().isNotEmpty) area!.trim(),
      if (thana != null && thana!.trim().isNotEmpty) thana!.trim(),
      if (district != null && district!.trim().isNotEmpty) district!.trim(),
    ];
    return parts.where((p) => p.trim().isNotEmpty).join(', ');
  }

  /// The checkout fields this address fills in.
  CheckoutProfile applyTo(CheckoutProfile profile) => CheckoutProfile(
        name: profile.name,
        phone: profile.phone,
        email: profile.email,
        district: district ?? '',
        thana: thana ?? '',
        area: area ?? '',
        address: address,
        instructions: instructions ?? profile.instructions,
      );

  Map<String, dynamic> toRpc() => <String, dynamic>{
        'label': label,
        'district': district,
        'thana': thana,
        'area': area,
        'address': address,
        'instructions': instructions,
        'is_default': isDefault,
      };

  factory SavedAddress.fromJson(Map<String, dynamic> j) => SavedAddress(
        id: j.requireStr('id'),
        label: j.str('label'),
        district: j.str('district'),
        thana: j.str('thana'),
        area: j.str('area'),
        address: j.str('address') ?? '',
        instructions: j.str('instructions'),
        isDefault: j.boolean('is_default'),
      );
}

class FavouriteDish {
  const FavouriteDish({required this.itemId, this.nameEn, this.nameBn, this.price = 0});

  final String itemId;
  final String? nameEn;
  final String? nameBn;
  final double price;

  String name({required bool bangla}) => _bilingual(bangla, nameEn, nameBn);

  factory FavouriteDish.fromJson(Map<String, dynamic> j) => FavouriteDish(
        itemId: j.requireStr('item_id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        price: j.number('price'),
      );
}

/// What `get_customer_account` returns.
class CustomerAccount {
  const CustomerAccount({
    required this.customer,
    this.loyalty = LoyaltyAccount.off,
    this.addresses = const <SavedAddress>[],
    this.favourites = const <FavouriteDish>[],
  });

  final CustomerInfo customer;
  final LoyaltyAccount loyalty;
  final List<SavedAddress> addresses;
  final List<FavouriteDish> favourites;

  SavedAddress? get defaultAddress {
    for (final a in addresses) {
      if (a.isDefault) return a;
    }
    return addresses.isEmpty ? null : addresses.first;
  }

  bool isFavourite(String itemId) => favourites.any((f) => f.itemId == itemId);

  CustomerAccount copyWith({
    CustomerInfo? customer,
    LoyaltyAccount? loyalty,
    List<SavedAddress>? addresses,
    List<FavouriteDish>? favourites,
  }) =>
      CustomerAccount(
        customer: customer ?? this.customer,
        loyalty: loyalty ?? this.loyalty,
        addresses: addresses ?? this.addresses,
        favourites: favourites ?? this.favourites,
      );

  /// Null when the server said the customer is not signed in (or sent nothing usable).
  static CustomerAccount? tryParse(Object? json) {
    if (json is! Map) return null;
    final j = Map<String, dynamic>.from(json);
    if (j.containsKey('error')) return null;
    final customer = CustomerInfo.tryParse(j['customer']);
    if (customer == null) return null;
    return CustomerAccount(
      customer: customer,
      loyalty: LoyaltyAccount.fromJson(j.jsonMap('loyalty')),
      addresses: [for (final a in j.mapList('addresses')) SavedAddress.fromJson(a)],
      favourites: [for (final f in j.mapList('favourites')) FavouriteDish.fromJson(f)],
    );
  }
}

/// One row of "My orders".
class CustomerOrderSummary {
  const CustomerOrderSummary({
    required this.orderNo,
    required this.publicToken,
    this.status = OrderStatus.fresh,
    this.orderType,
    this.total = 0,
    this.currency = 'BDT',
    this.placedAt,
    this.branchNameEn,
    this.branchNameBn,
    this.branchSlug,
    this.items = const <String>[],
    this.reviewed = false,
  });

  final String orderNo;
  final String publicToken;
  final String status;
  final String? orderType;
  final double total;
  final String currency;
  final DateTime? placedAt;
  final String? branchNameEn;
  final String? branchNameBn;
  final String? branchSlug;
  final List<String> items;
  final bool reviewed;

  String branchName({required bool bangla}) => _bilingual(bangla, branchNameEn, branchNameBn);

  bool get isDone => status == OrderStatus.served || status == OrderStatus.completed;

  /// "Burger, Fries and 2 more".
  String itemsSummary({required bool bangla, int max = 3}) {
    if (items.isEmpty) return '';
    if (items.length <= max) return items.join(', ');
    final rest = items.length - max;
    final head = items.take(max).join(', ');
    return bangla ? '$head এবং আরও $rest টি' : '$head and $rest more';
  }

  factory CustomerOrderSummary.fromJson(Map<String, dynamic> j) => CustomerOrderSummary(
        orderNo: j.requireStr('order_no'),
        publicToken: j.requireStr('public_token'),
        status: j.str('status') ?? OrderStatus.fresh,
        orderType: j.str('order_type'),
        total: j.number('total'),
        currency: j.str('currency') ?? 'BDT',
        placedAt: j.date('placed_at'),
        branchNameEn: j.str('branch_name_en'),
        branchNameBn: j.str('branch_name_bn'),
        branchSlug: j.str('branch_slug'),
        items: j.stringList('items'),
        reviewed: j.boolean('reviewed'),
      );

  static List<CustomerOrderSummary> listFrom(Object? json) {
    if (json is! Map) return const <CustomerOrderSummary>[];
    final j = Map<String, dynamic>.from(json);
    return [
      for (final o in j.mapList('orders'))
        if (o.requireStr('public_token').isNotEmpty) CustomerOrderSummary.fromJson(o),
    ];
  }
}

/// The lines of an earlier order (`get_customer_reorder`), ready for the cart.
class ReorderPlan {
  const ReorderPlan({this.orderType, this.branchId, this.lines = const <ReorderLine>[]});

  final OrderType? orderType;
  final String? branchId;
  final List<ReorderLine> lines;

  static ReorderPlan? tryParse(Object? json) {
    if (json is! Map) return null;
    final j = Map<String, dynamic>.from(json);
    if (j.containsKey('error')) return null;
    final lines = <ReorderLine>[];
    for (final raw in j.mapList('lines')) {
      final line = ReorderLine.tryParse(raw);
      if (line != null) lines.add(line);
    }
    return ReorderPlan(orderType: orderTypeFromWire(j.str('order_type')), branchId: j.str('branch_id'), lines: lines);
  }
}

/// A dish (or a combo with its picks) to put in the cart again.
class ReorderLine {
  const ReorderLine({
    this.itemId,
    this.comboId,
    this.quantity = 1,
    this.optionIds = const <String>[],
    this.picks = const <ComboPick>[],
    this.note,
    this.nameEn,
    this.nameBn,
  });

  final String? itemId;
  final String? comboId;
  final int quantity;
  final List<String> optionIds;
  final List<ComboPick> picks;
  final String? note;
  final String? nameEn;
  final String? nameBn;

  bool get isCombo => comboId != null;

  String name({required bool bangla}) => _bilingual(bangla, nameEn, nameBn);

  static ReorderLine? tryParse(Map<String, dynamic> j) {
    final combo = j.str('combo_id');
    final item = j.str('item_id');
    final qty = j.integer('quantity', fallback: 1);
    final q = qty < 1 ? 1 : (qty > kMaxLineQuantity ? kMaxLineQuantity : qty);
    if (combo != null && combo.isNotEmpty) {
      final picks = <ComboPick>[];
      for (final p in j.mapList('picks')) {
        final pick = ComboPick.tryParse(p);
        if (pick != null) picks.add(pick);
      }
      return ReorderLine(
        comboId: combo,
        quantity: q,
        picks: picks,
        note: j.str('note'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
      );
    }
    if (item == null || item.isEmpty) return null;
    return ReorderLine(
      itemId: item,
      quantity: q,
      optionIds: j.stringList('option_ids'),
      note: j.str('note'),
      nameEn: j.str('name_en'),
      nameBn: j.str('name_bn'),
    );
  }

  /// A cart line for this order line. [unitPrice] is for display only (the
  /// server prices the cart again).
  CartLine toCartLine({double unitPrice = 0}) => CartLine(
        id: '',
        itemId: isCombo ? comboId! : itemId!,
        quantity: quantity,
        optionIds: optionIds,
        note: note,
        nameEn: nameEn,
        nameBn: nameBn,
        unitPrice: unitPrice,
        comboId: comboId,
        picks: picks,
      );
}

// ---- sign in ---------------------------------------------------------------------------------

class CodeRequestResult {
  const CodeRequestResult({this.ok = false, this.error, this.retryAfterSec, this.resendAfterSec = 30});

  final bool ok;
  final String? error;
  final int? retryAfterSec;
  final int resendAfterSec;

  factory CodeRequestResult.parse(Object? json) {
    if (json is! Map) return const CodeRequestResult(error: 'unknown');
    final j = Map<String, dynamic>.from(json);
    return CodeRequestResult(
      ok: j.boolean('ok'),
      error: j.str('error'),
      retryAfterSec: j.intOrNull('retry_after_sec'),
      resendAfterSec: j.integer('resend_after_sec', fallback: 30),
    );
  }
}

class SignInResult {
  const SignInResult({this.ok = false, this.token, this.customer, this.error});

  final bool ok;
  final String? token;
  final CustomerInfo? customer;
  final String? error;

  factory SignInResult.parse(Object? json) {
    if (json is! Map) return const SignInResult(error: 'unknown');
    final j = Map<String, dynamic>.from(json);
    final token = j.str('token');
    final ok = j.boolean('ok') && token != null && token.isNotEmpty;
    return SignInResult(
      ok: ok,
      token: ok ? token : null,
      customer: CustomerInfo.tryParse(j['customer']),
      error: ok ? null : (j.str('error') ?? 'unknown'),
    );
  }
}

/// What the customer should read for an account error code.
String accountErrorText(String? code, {required bool bangla, int? retryAfterSec}) {
  switch (code) {
    case 'accounts_disabled':
      return bangla ? 'এই রেস্টুরেন্টে এখন সাইন ইন চালু নেই।' : 'Sign in is not available at this restaurant.';
    case 'phone_invalid':
      return bangla ? 'মোবাইল নম্বরটি সঠিক নয় (01XXXXXXXXX)।' : 'That mobile number does not look right (01XXXXXXXXX).';
    case 'wait':
      final s = retryAfterSec ?? 30;
      return bangla ? '$s সেকেন্ড পরে আবার কোড চান।' : 'Please wait $s seconds before asking for another code.';
    case 'too_many_codes':
      return bangla ? 'অনেকবার কোড চাওয়া হয়েছে। এক ঘণ্টা পরে চেষ্টা করুন।' : 'Too many codes were requested. Try again in an hour.';
    case 'invalid_code':
      return bangla ? 'কোডটি ঠিক নয়। আবার দেখুন।' : 'That code is not right. Please check it.';
    case 'expired':
      return bangla ? 'কোডের সময় শেষ। নতুন কোড চান।' : 'This code has expired. Ask for a new one.';
    case 'too_many_attempts':
      return bangla ? 'অনেকবার ভুল কোড দেওয়া হয়েছে। নতুন কোড চান।' : 'Too many wrong tries. Ask for a new code.';
    case 'not_signed_in':
      return bangla ? 'আপনার সাইন ইনের সময় শেষ। আবার সাইন ইন করুন।' : 'Your sign in has ended. Please sign in again.';
    case 'address_required':
      return bangla ? 'ঠিকানা লিখুন।' : 'Please enter the address.';
    case 'too_many_addresses':
      return bangla ? 'সর্বোচ্চ ১০টি ঠিকানা রাখা যায়।' : 'You can save up to 10 addresses.';
    case 'birthday_incomplete':
      return bangla ? 'জন্মদিনের মাস ও তারিখ দুটোই দিন।' : 'Give both the month and the day of your birthday.';
    case 'birthday_invalid':
      return bangla ? 'জন্মদিনের তারিখ সঠিক নয়।' : 'That birthday is not valid.';
    case 'not_found':
      return bangla ? 'পাওয়া যায়নি।' : 'Not found.';
  }
  return bangla ? 'কিছু একটা ঠিক হয়নি। আবার চেষ্টা করুন।' : 'Something went wrong. Please try again.';
}
