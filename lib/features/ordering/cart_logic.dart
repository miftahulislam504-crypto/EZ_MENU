import 'dart:convert';

import 'growth_models.dart';

/// Largest quantity of one line and most lines per order. The server enforces
/// the same limits; these keep the stepper honest.
const int kMaxLineQuantity = 99;
const int kMaxCartLines = 40;

/// One line of the cart: a dish with its chosen options and an optional note.
///
/// Prices here are only for showing a running total while browsing. The real
/// price (offers, tax, service charge, delivery) always comes from the server.
class CartLine {
  const CartLine({
    required this.id,
    required this.itemId,
    required this.quantity,
    this.optionIds = const <String>[],
    this.note,
    this.nameEn,
    this.nameBn,
    this.optionLabelsEn = const <String>[],
    this.optionLabelsBn = const <String>[],
    this.unitPrice = 0,
    this.comboId,
    this.picks = const <ComboPick>[],
  });

  final String id;
  final String itemId;
  final int quantity;
  final List<String> optionIds;
  final String? note;
  final String? nameEn;
  final String? nameBn;
  final List<String> optionLabelsEn;
  final List<String> optionLabelsBn;
  final double unitPrice;

  /// Set when this line is a combo. [itemId] then holds the combo id too, so a
  /// combo never clashes with a dish, and [picks] holds the dishes chosen.
  final String? comboId;
  final List<ComboPick> picks;

  bool get isCombo => comboId != null;

  double get estimatedTotal => unitPrice * quantity;

  CartLine copyWith({int? quantity, String? note, bool clearNote = false}) => CartLine(
        id: id,
        itemId: itemId,
        quantity: quantity ?? this.quantity,
        optionIds: optionIds,
        note: clearNote ? null : (note ?? this.note),
        nameEn: nameEn,
        nameBn: nameBn,
        optionLabelsEn: optionLabelsEn,
        optionLabelsBn: optionLabelsBn,
        unitPrice: unitPrice,
        comboId: comboId,
        picks: picks,
      );

  /// The shape `quote_order` and `place_order` expect.
  Map<String, dynamic> toRpc() => isCombo
      ? <String, dynamic>{
          'combo_id': comboId,
          'quantity': quantity,
          'picks': [for (final p in picks) p.toRpc()],
          if (note != null && note!.trim().isNotEmpty) 'note': note!.trim(),
        }
      : <String, dynamic>{
          'item_id': itemId,
          'quantity': quantity,
          'option_ids': optionIds,
          if (note != null && note!.trim().isNotEmpty) 'note': note!.trim(),
        };

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'item_id': itemId,
        'quantity': quantity,
        'option_ids': optionIds,
        'note': note,
        'name_en': nameEn,
        'name_bn': nameBn,
        'labels_en': optionLabelsEn,
        'labels_bn': optionLabelsBn,
        'unit_price': unitPrice,
        if (comboId != null) 'combo_id': comboId,
        if (comboId != null) 'picks': [for (final p in picks) p.toRpc()],
      };

  /// Null when [json] is not a usable cart line (old or damaged saved data).
  static CartLine? fromJson(Object? json) {
    if (json is! Map) return null;
    final itemId = json['item_id'];
    final quantity = json['quantity'];
    if (itemId is! String || itemId.isEmpty || quantity is! num) return null;
    final qty = quantity.toInt();
    if (qty < 1 || qty > kMaxLineQuantity) return null;
    final options = _strings(json['option_ids']);
    final note = _cleanNote(json['note'] is String ? json['note'] as String : null);
    final price = json['unit_price'];
    final savedCombo = json['combo_id'];
    final comboId = savedCombo is String && savedCombo.isNotEmpty ? savedCombo : null;
    final picks = comboId == null ? const <ComboPick>[] : _picks(json['picks']);
    return CartLine(
      id: comboId == null ? cartLineKey(itemId, options, note) : cartComboKey(comboId, picks, note),
      itemId: itemId,
      quantity: qty,
      optionIds: options,
      note: note,
      nameEn: json['name_en'] is String ? json['name_en'] as String : null,
      nameBn: json['name_bn'] is String ? json['name_bn'] as String : null,
      optionLabelsEn: _strings(json['labels_en']),
      optionLabelsBn: _strings(json['labels_bn']),
      unitPrice: price is num ? price.toDouble() : 0,
      comboId: comboId,
      picks: picks,
    );
  }
}

List<ComboPick> _picks(Object? value) {
  if (value is! List) return const <ComboPick>[];
  return [
    for (final v in value)
      if (ComboPick.tryParse(v) != null) ComboPick.tryParse(v)!,
  ];
}

List<String> _strings(Object? value) {
  if (value is! List) return const <String>[];
  return [
    for (final v in value)
      if (v is String && v.isNotEmpty) v,
  ];
}

String? _cleanNote(String? note) {
  final trimmed = note?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed.length > 300 ? trimmed.substring(0, 300) : trimmed;
}

/// Two lines are the same line when dish, options and note match; adding the
/// same thing twice raises the quantity instead of making a second line.
String cartLineKey(String itemId, Iterable<String> optionIds, String? note) {
  final sorted = optionIds.toList()..sort();
  return '$itemId|${sorted.join(',')}|${_cleanNote(note) ?? ''}';
}

/// The same combo with the same picks and note is one line.
String cartComboKey(String comboId, Iterable<ComboPick> picks, String? note) {
  final sorted = [for (final p in picks) '${p.slotId}:${p.itemId}']..sort();
  return 'combo:$comboId|${sorted.join(',')}|${_cleanNote(note) ?? ''}';
}

String _lineKey(CartLine line, String? note, List<String> options) => line.isCombo
    ? cartComboKey(line.comboId!, line.picks, note)
    : cartLineKey(line.itemId, options, note);

enum CartAddStatus { added, merged, capped, full }

class CartAddResult {
  const CartAddResult(this.lines, this.status);

  final List<CartLine> lines;
  final CartAddStatus status;
}

/// Adds [line] (its id is recomputed from dish, options and note).
CartAddResult cartAdd(List<CartLine> lines, CartLine line) {
  final note = _cleanNote(line.note);
  final options = line.optionIds.toList()..sort();
  final key = _lineKey(line, note, options);
  final qty = line.quantity < 1 ? 1 : (line.quantity > kMaxLineQuantity ? kMaxLineQuantity : line.quantity);
  final index = lines.indexWhere((l) => l.id == key);
  if (index >= 0) {
    final merged = lines[index].quantity + qty;
    final next = List<CartLine>.of(lines);
    final capped = merged > kMaxLineQuantity;
    next[index] = lines[index].copyWith(quantity: capped ? kMaxLineQuantity : merged);
    return CartAddResult(next, capped ? CartAddStatus.capped : CartAddStatus.merged);
  }
  if (lines.length >= kMaxCartLines) return CartAddResult(lines, CartAddStatus.full);
  final added = CartLine(
    id: key,
    itemId: line.itemId,
    quantity: qty,
    optionIds: options,
    note: note,
    nameEn: line.nameEn,
    nameBn: line.nameBn,
    optionLabelsEn: line.optionLabelsEn,
    optionLabelsBn: line.optionLabelsBn,
    unitPrice: line.unitPrice,
    comboId: line.comboId,
    picks: line.picks,
  );
  return CartAddResult(<CartLine>[...lines, added], CartAddStatus.added);
}

/// Sets a line's quantity; zero or less removes it.
List<CartLine> cartSetQuantity(List<CartLine> lines, String id, int quantity) {
  if (quantity <= 0) return cartRemove(lines, id);
  final capped = quantity > kMaxLineQuantity ? kMaxLineQuantity : quantity;
  return [
    for (final l in lines) l.id == id ? l.copyWith(quantity: capped) : l,
  ];
}

List<CartLine> cartRemove(List<CartLine> lines, String id) =>
    [for (final l in lines) if (l.id != id) l];

/// Changes a line's note. If another line already has the same dish, options
/// and note, the two are merged.
List<CartLine> cartSetNote(List<CartLine> lines, String id, String? note) {
  final index = lines.indexWhere((l) => l.id == id);
  if (index < 0) return lines;
  final cleaned = _cleanNote(note);
  final old = lines[index];
  final newKey = _lineKey(old, cleaned, old.optionIds);
  if (newKey == old.id) return lines;
  final updated = CartLine(
    id: newKey,
    itemId: old.itemId,
    quantity: old.quantity,
    optionIds: old.optionIds,
    note: cleaned,
    nameEn: old.nameEn,
    nameBn: old.nameBn,
    optionLabelsEn: old.optionLabelsEn,
    optionLabelsBn: old.optionLabelsBn,
    unitPrice: old.unitPrice,
    comboId: old.comboId,
    picks: old.picks,
  );
  final without = cartRemove(lines, id);
  final twin = without.indexWhere((l) => l.id == newKey);
  if (twin < 0) {
    final next = List<CartLine>.of(without);
    next.insert(index.clamp(0, next.length), updated);
    return next;
  }
  final merged = without[twin].quantity + updated.quantity;
  return [
    for (var i = 0; i < without.length; i++)
      i == twin
          ? without[i].copyWith(quantity: merged > kMaxLineQuantity ? kMaxLineQuantity : merged)
          : without[i],
  ];
}

/// Number of dishes (sum of quantities), as shown on the cart bar.
int cartCount(List<CartLine> lines) => lines.fold<int>(0, (sum, l) => sum + l.quantity);

/// Running total for display while browsing (not the final price).
double cartEstimate(List<CartLine> lines) =>
    lines.fold<double>(0, (sum, l) => sum + l.estimatedTotal);

List<Map<String, dynamic>> cartToRpc(List<CartLine> lines) => [for (final l in lines) l.toRpc()];

String encodeCart(List<CartLine> lines) =>
    jsonEncode(<String, dynamic>{'v': 1, 'lines': [for (final l in lines) l.toJson()]});

/// Reads a saved cart; anything unreadable gives an empty cart. Duplicate lines
/// are merged and the limits applied.
List<CartLine> decodeCart(String? text) {
  if (text == null || text.isEmpty) return const <CartLine>[];
  try {
    final decoded = jsonDecode(text);
    if (decoded is! Map || decoded['v'] != 1 || decoded['lines'] is! List) {
      return const <CartLine>[];
    }
    var lines = <CartLine>[];
    for (final raw in decoded['lines'] as List) {
      final line = CartLine.fromJson(raw);
      if (line == null) continue;
      lines = cartAdd(lines, line).lines;
    }
    return lines;
  } on FormatException {
    return const <CartLine>[];
  }
}

// ---- what the browser remembers between visits ----------------------------------------

/// Contact and address details kept on this device so the next order is quicker.
class CheckoutProfile {
  const CheckoutProfile({
    this.name = '',
    this.phone = '',
    this.email = '',
    this.district = '',
    this.thana = '',
    this.area = '',
    this.address = '',
    this.instructions = '',
  });

  final String name;
  final String phone;
  final String email;
  final String district;
  final String thana;
  final String area;
  final String address;
  final String instructions;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'phone': phone,
        'email': email,
        'district': district,
        'thana': thana,
        'area': area,
        'address': address,
        'instructions': instructions,
      };

  static CheckoutProfile fromJson(Object? json) {
    if (json is! Map) return const CheckoutProfile();
    String read(String key) => json[key] is String ? json[key] as String : '';
    return CheckoutProfile(
      name: read('name'),
      phone: read('phone'),
      email: read('email'),
      district: read('district'),
      thana: read('thana'),
      area: read('area'),
      address: read('address'),
      instructions: read('instructions'),
    );
  }
}

String encodeProfile(CheckoutProfile profile) => jsonEncode(profile.toJson());

CheckoutProfile decodeProfile(String? text) {
  if (text == null || text.isEmpty) return const CheckoutProfile();
  try {
    return CheckoutProfile.fromJson(jsonDecode(text));
  } on FormatException {
    return const CheckoutProfile();
  }
}

/// An order placed from this device, so the customer can find it again.
class RecentOrder {
  const RecentOrder({
    required this.token,
    required this.orderNo,
    required this.placedAt,
    this.branchId,
    this.total = 0,
    this.currency = 'BDT',
  });

  final String token;
  final String orderNo;
  final DateTime placedAt;
  final String? branchId;
  final double total;
  final String currency;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'token': token,
        'order_no': orderNo,
        'placed_at': placedAt.toIso8601String(),
        'branch_id': branchId,
        'total': total,
        'currency': currency,
      };

  static RecentOrder? fromJson(Object? json) {
    if (json is! Map) return null;
    final token = json['token'];
    final orderNo = json['order_no'];
    final placed = json['placed_at'] is String ? DateTime.tryParse(json['placed_at'] as String) : null;
    if (token is! String || token.isEmpty || orderNo is! String || placed == null) return null;
    final total = json['total'];
    return RecentOrder(
      token: token,
      orderNo: orderNo,
      placedAt: placed,
      branchId: json['branch_id'] is String ? json['branch_id'] as String : null,
      total: total is num ? total.toDouble() : 0,
      currency: json['currency'] is String ? json['currency'] as String : 'BDT',
    );
  }
}

/// How many recent orders are kept, and for how long.
const int kRecentOrderLimit = 8;
const Duration kRecentOrderAge = Duration(days: 3);

/// [existing] with [order] first, duplicates dropped, old ones removed, capped.
List<RecentOrder> rememberOrder(List<RecentOrder> existing, RecentOrder order, {DateTime? now}) {
  final cutoff = (now ?? DateTime.now()).subtract(kRecentOrderAge);
  final merged = <RecentOrder>[
    order,
    for (final o in existing)
      if (o.token != order.token && o.placedAt.isAfter(cutoff)) o,
  ];
  return merged.length > kRecentOrderLimit ? merged.sublist(0, kRecentOrderLimit) : merged;
}

String encodeRecentOrders(List<RecentOrder> orders) =>
    jsonEncode([for (final o in orders) o.toJson()]);

List<RecentOrder> decodeRecentOrders(String? text, {DateTime? now}) {
  if (text == null || text.isEmpty) return const <RecentOrder>[];
  try {
    final decoded = jsonDecode(text);
    if (decoded is! List) return const <RecentOrder>[];
    final cutoff = (now ?? DateTime.now()).subtract(kRecentOrderAge);
    final out = <RecentOrder>[];
    for (final raw in decoded) {
      final order = RecentOrder.fromJson(raw);
      if (order != null && order.placedAt.isAfter(cutoff)) out.add(order);
    }
    return out.length > kRecentOrderLimit ? out.sublist(0, kRecentOrderLimit) : out;
  } on FormatException {
    return const <RecentOrder>[];
  }
}
