import '../../core/logic/money.dart';
import '../../core/utils/json_utils.dart';

/// The order types a branch can offer, as stored in the database.
const List<String> orderTypeKeys = ['dine_in', 'takeaway', 'delivery'];

String orderTypeName(String key) {
  switch (key) {
    case 'dine_in':
      return 'Dine-in';
    case 'takeaway':
      return 'Takeaway';
    case 'delivery':
      return 'Delivery';
  }
  return key;
}

/// Errors of a form, by field key. Empty means the form can be saved.
typedef FieldErrors = Map<String, String>;

// ---- reading the form --------------------------------------------------------------------

/// A whole number, or null when empty or not a number.
int? _wholeNumber(String text) {
  final value = parseMoneyText(text);
  if (value == null || value != value.roundToDouble()) return null;
  return value.toInt();
}

double _round2(double value) => (value * 100).roundToDouble() / 100;

List<String> _types(List<String> keys) => [
      for (final key in orderTypeKeys)
        if (keys.contains(key)) key,
    ];

String _text(String? value) => value?.trim() ?? '';

String? _emptyToNull(String value) {
  final text = value.trim();
  return text.isEmpty ? null : text;
}

String _numberText(num value) {
  final v = value.toDouble();
  if (v == v.roundToDouble()) return v.toStringAsFixed(0);
  var text = v.toStringAsFixed(2);
  if (text.endsWith('0')) text = text.substring(0, text.length - 1);
  return text;
}

// ---- order rules (Order settings screen) ---------------------------------------------------

/// What a branch accepts and how it treats an order. The screen keeps text
/// fields as text; this class checks them and turns them into the columns of
/// `order_settings`.
class OrderRulesInput {
  const OrderRulesInput({
    this.orderingEnabled = true,
    this.dineIn = true,
    this.takeaway = true,
    this.delivery = false,
    this.acceptanceMode = 'manual',
    this.prepTime = '20',
    this.minOrder = '0',
    this.requireNameDineIn = false,
    this.requirePhoneDineIn = false,
    this.taxLabel = 'VAT',
    this.taxRate = '0',
    this.taxMode = 'exclusive',
    this.taxRegistration = '',
    this.serviceRate = '0',
    this.serviceTypes = const ['dine_in'],
    this.allowScheduled = true,
    this.scheduleLead = '30',
    this.scheduleMaxDays = '2',
    this.customerCanCancel = true,
    this.pendingAlertMin = '5',
    this.notifySms = false,
    this.notifyEmail = false,
    this.headerEn = '',
    this.headerBn = '',
    this.footerEn = '',
    this.footerBn = '',
  });

  final bool orderingEnabled;
  final bool dineIn;
  final bool takeaway;
  final bool delivery;
  final String acceptanceMode;
  final String prepTime;
  final String minOrder;
  final bool requireNameDineIn;
  final bool requirePhoneDineIn;
  final String taxLabel;
  final String taxRate;
  final String taxMode;
  final String taxRegistration;
  final String serviceRate;
  final List<String> serviceTypes;
  final bool allowScheduled;
  final String scheduleLead;
  final String scheduleMaxDays;
  final bool customerCanCancel;
  final String pendingAlertMin;
  final bool notifySms;
  final bool notifyEmail;
  final String headerEn;
  final String headerBn;
  final String footerEn;
  final String footerBn;

  /// Columns this screen reads and writes (nothing else is touched).
  static const String selectColumns = 'branch_id, ordering_enabled, dine_in_enabled, '
      'takeaway_enabled, delivery_enabled, acceptance_mode, prep_time_min, min_order_amount, '
      'require_name_dine_in, require_phone_dine_in, tax_label, tax_rate, tax_mode, '
      'tax_registration_no, service_charge_rate, service_charge_types, allow_scheduled, '
      'schedule_lead_min, schedule_max_days, customer_can_cancel, pending_alert_min, '
      'notify_sms, notify_email, receipt_header_en, receipt_header_bn, receipt_footer_en, '
      'receipt_footer_bn';

  factory OrderRulesInput.fromRow(Map<String, dynamic> j) => OrderRulesInput(
        orderingEnabled: j.boolean('ordering_enabled', fallback: true),
        dineIn: j.boolean('dine_in_enabled', fallback: true),
        takeaway: j.boolean('takeaway_enabled', fallback: true),
        delivery: j.boolean('delivery_enabled'),
        acceptanceMode: j.str('acceptance_mode') ?? 'manual',
        prepTime: _numberText(j.integer('prep_time_min', fallback: 20)),
        minOrder: _numberText(j.number('min_order_amount')),
        requireNameDineIn: j.boolean('require_name_dine_in'),
        requirePhoneDineIn: j.boolean('require_phone_dine_in'),
        taxLabel: j.str('tax_label') ?? 'VAT',
        taxRate: _numberText(j.number('tax_rate')),
        taxMode: j.str('tax_mode') ?? 'exclusive',
        taxRegistration: j.str('tax_registration_no') ?? '',
        serviceRate: _numberText(j.number('service_charge_rate')),
        serviceTypes: _types(j.stringList('service_charge_types')),
        allowScheduled: j.boolean('allow_scheduled', fallback: true),
        scheduleLead: _numberText(j.integer('schedule_lead_min', fallback: 30)),
        scheduleMaxDays: _numberText(j.integer('schedule_max_days', fallback: 2)),
        customerCanCancel: j.boolean('customer_can_cancel', fallback: true),
        pendingAlertMin: _numberText(j.integer('pending_alert_min', fallback: 5)),
        notifySms: j.boolean('notify_sms'),
        notifyEmail: j.boolean('notify_email'),
        headerEn: j.str('receipt_header_en') ?? '',
        headerBn: j.str('receipt_header_bn') ?? '',
        footerEn: j.str('receipt_footer_en') ?? '',
        footerBn: j.str('receipt_footer_bn') ?? '',
      );

  /// Order types switched on, in a fixed order.
  List<String> get enabledTypes => [
        if (dineIn) 'dine_in',
        if (takeaway) 'takeaway',
        if (delivery) 'delivery',
      ];

  FieldErrors validate() {
    final errors = <String, String>{};

    if (orderingEnabled && enabledTypes.isEmpty) {
      errors['types'] = 'Turn on at least one order type, or switch ordering off.';
    }

    final prep = _wholeNumber(prepTime);
    if (prep == null || prep < 0 || prep > 600) {
      errors['prepTime'] = 'Enter minutes from 0 to 600.';
    }

    final min = parseMoneyText(minOrder);
    if (min == null || min < 0 || min > 1000000) {
      errors['minOrder'] = 'Enter an amount of 0 or more.';
    }

    final label = _text(taxLabel);
    if (label.isEmpty || label.length > 20) {
      errors['taxLabel'] = 'Use 1 to 20 characters, for example VAT.';
    }
    final tax = parseMoneyText(taxRate);
    if (tax == null || tax < 0 || tax > 100) errors['taxRate'] = 'Enter a rate from 0 to 100.';
    if (_text(taxRegistration).length > 60) {
      errors['taxRegistration'] = 'Keep it under 60 characters.';
    }

    final service = parseMoneyText(serviceRate);
    if (service == null || service < 0 || service > 100) {
      errors['serviceRate'] = 'Enter a rate from 0 to 100.';
    }

    final lead = _wholeNumber(scheduleLead);
    if (lead == null || lead < 0 || lead > 1440) {
      errors['scheduleLead'] = 'Enter minutes from 0 to 1440.';
    }
    final days = _wholeNumber(scheduleMaxDays);
    if (days == null || days < 1 || days > 14) {
      errors['scheduleMaxDays'] = 'Enter days from 1 to 14.';
    }

    final alert = _wholeNumber(pendingAlertMin);
    if (alert == null || alert < 1 || alert > 120) {
      errors['pendingAlertMin'] = 'Enter minutes from 1 to 120.';
    }

    if (headerEn.trim().length > 200) errors['headerEn'] = 'Keep it under 200 characters.';
    if (headerBn.trim().length > 200) errors['headerBn'] = 'Keep it under 200 characters.';
    if (footerEn.trim().length > 300) errors['footerEn'] = 'Keep it under 300 characters.';
    if (footerBn.trim().length > 300) errors['footerBn'] = 'Keep it under 300 characters.';
    return errors;
  }

  /// The columns to update. Call only when [validate] found nothing.
  Map<String, dynamic> toUpdate() => {
        'ordering_enabled': orderingEnabled,
        'dine_in_enabled': dineIn,
        'takeaway_enabled': takeaway,
        'delivery_enabled': delivery,
        'acceptance_mode': acceptanceMode == 'auto' ? 'auto' : 'manual',
        'prep_time_min': _wholeNumber(prepTime) ?? 20,
        'min_order_amount': _round2(parseMoneyText(minOrder) ?? 0),
        'require_name_dine_in': requireNameDineIn,
        'require_phone_dine_in': requirePhoneDineIn,
        'tax_label': _text(taxLabel),
        'tax_rate': _round2(parseMoneyText(taxRate) ?? 0),
        'tax_mode': taxMode == 'inclusive' ? 'inclusive' : 'exclusive',
        'tax_registration_no': _emptyToNull(taxRegistration),
        'service_charge_rate': _round2(parseMoneyText(serviceRate) ?? 0),
        'service_charge_types': _types(serviceTypes),
        'allow_scheduled': allowScheduled,
        'schedule_lead_min': _wholeNumber(scheduleLead) ?? 30,
        'schedule_max_days': _wholeNumber(scheduleMaxDays) ?? 2,
        'customer_can_cancel': customerCanCancel,
        'pending_alert_min': _wholeNumber(pendingAlertMin) ?? 5,
        'notify_sms': notifySms,
        'notify_email': notifyEmail,
        'receipt_header_en': _emptyToNull(headerEn),
        'receipt_header_bn': _emptyToNull(headerBn),
        'receipt_footer_en': _emptyToNull(footerEn),
        'receipt_footer_bn': _emptyToNull(footerBn),
      };
}

// ---- payment rules (Payment settings screen) --------------------------------------------------

class PaymentRulesInput {
  const PaymentRulesInput({
    this.cashTypes = const ['dine_in', 'takeaway', 'delivery'],
    this.onlineEnabled = false,
    this.onlineRequiredTypes = const <String>[],
    this.advancePercent = '0',
  });

  final List<String> cashTypes;
  final bool onlineEnabled;
  final List<String> onlineRequiredTypes;
  final String advancePercent;

  static const String selectColumns = 'branch_id, cash_types, online_payment_enabled, '
      'online_required_types, advance_percent, dine_in_enabled, takeaway_enabled, delivery_enabled';

  factory PaymentRulesInput.fromRow(Map<String, dynamic> j) => PaymentRulesInput(
        cashTypes: _types(j.stringList('cash_types')),
        onlineEnabled: j.boolean('online_payment_enabled'),
        onlineRequiredTypes: _types(j.stringList('online_required_types')),
        advancePercent: _numberText(j.integer('advance_percent')),
      );

  /// Order types that are on, read from the same row.
  static List<String> enabledTypesOf(Map<String, dynamic> j) => [
        if (j.boolean('dine_in_enabled', fallback: true)) 'dine_in',
        if (j.boolean('takeaway_enabled', fallback: true)) 'takeaway',
        if (j.boolean('delivery_enabled')) 'delivery',
      ];

  bool cashAvailableFor(String type) =>
      cashTypes.contains(type) && !(onlineEnabled && onlineRequiredTypes.contains(type));

  /// A type can be paid for when cash is allowed for it or online payment is on.
  bool payableFor(String type) => cashAvailableFor(type) || onlineEnabled;

  /// [enabledTypes] are the order types the branch has switched on.
  FieldErrors validate({required List<String> enabledTypes}) {
    final errors = <String, String>{};
    final advance = _wholeNumber(advancePercent);
    if (advance == null || advance < 0 || advance > 99) {
      errors['advancePercent'] = 'Enter a percentage from 0 to 99.';
    }
    final missing = [
      for (final type in enabledTypes)
        if (!payableFor(type)) orderTypeName(type),
    ];
    if (missing.isNotEmpty) {
      errors['methods'] = '${missing.join(', ')} ${missing.length == 1 ? 'has' : 'have'} no payment '
          'method, so customers could not order. Allow cash for '
          '${missing.length == 1 ? 'it' : 'them'} or turn on online payments.';
    }
    return errors;
  }

  /// Things worth knowing that do not stop saving.
  List<String> warnings({required bool gatewayReady}) {
    final notes = <String>[];
    if (onlineEnabled && !gatewayReady) {
      notes.add('Online payments are on, but no payment gateway is connected. Customers will only '
          'see online payments after you connect one.');
      final required = _types(onlineRequiredTypes);
      if (required.isNotEmpty) {
        notes.add('${required.map(orderTypeName).join(', ')} must be paid online, so those orders '
            'cannot be placed until a gateway is connected.');
      }
    }
    final advance = _wholeNumber(advancePercent) ?? 0;
    if (!onlineEnabled && advance > 0) {
      notes.add('The advance share is ignored while online payments are off.');
    }
    return notes;
  }

  Map<String, dynamic> toUpdate() {
    final advance = _wholeNumber(advancePercent) ?? 0;
    return {
      'cash_types': _types(cashTypes),
      'online_payment_enabled': onlineEnabled,
      'online_required_types': onlineEnabled ? _types(onlineRequiredTypes) : <String>[],
      'advance_percent': onlineEnabled ? advance : 0,
    };
  }
}

// ---- delivery rules and zones -----------------------------------------------------------------------

class DeliveryRulesInput {
  const DeliveryRulesInput({
    this.provider = 'restaurant',
    this.defaultCharge = '0',
    this.outOfZone = 'block',
    this.etaMin = '45',
  });

  final String provider;
  final String defaultCharge;

  /// `block` refuses addresses outside every zone; `default_charge` accepts
  /// them and charges the default amount.
  final String outOfZone;
  final String etaMin;

  static const String selectColumns = 'branch_id, delivery_enabled, delivery_provider, '
      'delivery_default_charge, delivery_out_of_zone, delivery_eta_min';

  factory DeliveryRulesInput.fromRow(Map<String, dynamic> j) => DeliveryRulesInput(
        provider: j.str('delivery_provider') ?? 'restaurant',
        defaultCharge: _numberText(j.number('delivery_default_charge')),
        outOfZone: j.str('delivery_out_of_zone') ?? 'block',
        etaMin: _numberText(j.integer('delivery_eta_min', fallback: 45)),
      );

  FieldErrors validate() {
    final errors = <String, String>{};
    final charge = parseMoneyText(defaultCharge);
    if (charge == null || charge < 0 || charge > 1000000) {
      errors['defaultCharge'] = 'Enter an amount of 0 or more.';
    }
    final eta = _wholeNumber(etaMin);
    if (eta == null || eta < 5 || eta > 600) errors['etaMin'] = 'Enter minutes from 5 to 600.';
    return errors;
  }

  Map<String, dynamic> toUpdate() => {
        'delivery_provider': provider == 'third_party' ? 'third_party' : 'restaurant',
        'delivery_default_charge': _round2(parseMoneyText(defaultCharge) ?? 0),
        'delivery_out_of_zone': outOfZone == 'default_charge' ? 'default_charge' : 'block',
        'delivery_eta_min': _wholeNumber(etaMin) ?? 45,
      };
}

/// A delivery zone as stored.
class DeliveryZoneRow {
  const DeliveryZoneRow({
    required this.id,
    this.nameEn,
    this.nameBn,
    this.charge = 0,
    this.minOrder = 0,
    this.freeDeliveryOver,
    this.etaMin,
    this.isActive = true,
    this.sortOrder = 0,
  });

  final String id;
  final String? nameEn;
  final String? nameBn;
  final double charge;
  final double minOrder;
  final double? freeDeliveryOver;
  final int? etaMin;
  final bool isActive;
  final int sortOrder;

  static const String selectColumns =
      'id, name_en, name_bn, charge, min_order, free_delivery_over, eta_min, is_active, sort_order';

  String get displayName {
    final en = nameEn?.trim() ?? '';
    final bn = nameBn?.trim() ?? '';
    if (en.isNotEmpty && bn.isNotEmpty) return '$en / $bn';
    return en.isNotEmpty ? en : bn;
  }

  factory DeliveryZoneRow.fromRow(Map<String, dynamic> j) => DeliveryZoneRow(
        id: j.requireStr('id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        charge: j.number('charge'),
        minOrder: j.number('min_order'),
        freeDeliveryOver: j.numberOrNull('free_delivery_over'),
        etaMin: j.intOrNull('eta_min'),
        isActive: j.boolean('is_active', fallback: true),
        sortOrder: j.integer('sort_order'),
      );
}

class DeliveryZoneInput {
  const DeliveryZoneInput({
    this.nameEn = '',
    this.nameBn = '',
    this.charge = '0',
    this.minOrder = '0',
    this.freeOver = '',
    this.eta = '',
    this.isActive = true,
  });

  final String nameEn;
  final String nameBn;
  final String charge;
  final String minOrder;

  /// Empty means delivery is never free.
  final String freeOver;

  /// Empty means the branch's usual delivery time.
  final String eta;
  final bool isActive;

  factory DeliveryZoneInput.fromRow(DeliveryZoneRow zone) => DeliveryZoneInput(
        nameEn: zone.nameEn ?? '',
        nameBn: zone.nameBn ?? '',
        charge: _numberText(zone.charge),
        minOrder: _numberText(zone.minOrder),
        freeOver: zone.freeDeliveryOver == null ? '' : _numberText(zone.freeDeliveryOver!),
        eta: zone.etaMin == null ? '' : _numberText(zone.etaMin!),
        isActive: zone.isActive,
      );

  FieldErrors validate() {
    final errors = <String, String>{};
    if (nameEn.trim().isEmpty && nameBn.trim().isEmpty) {
      errors['name'] = 'Give the zone a name in English or Bangla.';
    }
    if (nameEn.trim().length > 120) errors['nameEn'] = 'Keep it under 120 characters.';
    if (nameBn.trim().length > 120) errors['nameBn'] = 'Keep it under 120 characters.';

    final c = parseMoneyText(charge);
    if (c == null || c < 0 || c > 1000000) errors['charge'] = 'Enter an amount of 0 or more.';
    final m = parseMoneyText(minOrder);
    if (m == null || m < 0 || m > 1000000) errors['minOrder'] = 'Enter an amount of 0 or more.';

    if (freeOver.trim().isNotEmpty) {
      final f = parseMoneyText(freeOver);
      if (f == null || f <= 0 || f > 10000000) {
        errors['freeOver'] = 'Enter an amount above 0, or leave it empty.';
      }
    }
    if (eta.trim().isNotEmpty) {
      final e = _wholeNumber(eta);
      if (e == null || e < 5 || e > 600) {
        errors['eta'] = 'Enter minutes from 5 to 600, or leave it empty.';
      }
    }
    return errors;
  }

  /// The row to write. [sortOrder] is kept as it is when editing.
  Map<String, dynamic> toRow({required String branchId, required int sortOrder}) => {
        'branch_id': branchId,
        'name_en': _emptyToNull(nameEn),
        'name_bn': _emptyToNull(nameBn),
        'charge': _round2(parseMoneyText(charge) ?? 0),
        'min_order': _round2(parseMoneyText(minOrder) ?? 0),
        'free_delivery_over': freeOver.trim().isEmpty ? null : _round2(parseMoneyText(freeOver) ?? 0),
        'eta_min': eta.trim().isEmpty ? null : _wholeNumber(eta),
        'is_active': isActive,
        'sort_order': sortOrder,
      };
}

/// New sort positions after dragging a zone from [oldIndex] to [newIndex]
/// (the index convention of `ReorderableListView`: [newIndex] is counted
/// before the item is removed). Only zones whose position changed are returned.
List<({String id, int sortOrder})> zoneOrderUpdates(
  List<DeliveryZoneRow> zones,
  int oldIndex,
  int newIndex,
) {
  if (oldIndex < 0 || oldIndex >= zones.length) return const [];
  var target = newIndex;
  if (target > oldIndex) target -= 1;
  target = target.clamp(0, zones.length - 1);
  if (target == oldIndex) return const [];
  final moved = List<DeliveryZoneRow>.of(zones);
  final item = moved.removeAt(oldIndex);
  moved.insert(target, item);
  final updates = <({String id, int sortOrder})>[];
  for (var i = 0; i < moved.length; i++) {
    final position = (i + 1) * 10;
    if (moved[i].sortOrder != position) updates.add((id: moved[i].id, sortOrder: position));
  }
  return updates;
}

/// The sort position for a zone added at the end.
int nextZoneSortOrder(List<DeliveryZoneRow> zones) {
  var max = 0;
  for (final zone in zones) {
    if (zone.sortOrder > max) max = zone.sortOrder;
  }
  return max + 10;
}

/// Things worth knowing about delivery that do not stop saving.
List<String> deliveryWarnings({
  required bool deliveryEnabled,
  required DeliveryRulesInput rules,
  required List<DeliveryZoneRow> zones,
}) {
  final notes = <String>[];
  if (!deliveryEnabled) return notes;
  final active = zones.where((z) => z.isActive).length;
  if (active == 0 && rules.outOfZone == 'block') {
    notes.add('There are no active zones and addresses outside a zone are refused, so customers '
        'cannot order delivery. Add a zone, or accept other addresses with the default charge.');
  }
  return notes;
}

// ---- payment gateway ------------------------------------------------------------------------------

class GatewayStatus {
  const GatewayStatus({
    this.configured = false,
    this.mode = 'sandbox',
    this.isActive = false,
    this.storeId,
    this.updatedAt,
  });

  final bool configured;

  /// `sandbox` or `live`.
  final String mode;
  final bool isActive;
  final String? storeId;
  final DateTime? updatedAt;

  bool get isLive => mode == 'live';

  static GatewayStatus parse(Object? json) {
    if (json is! Map) return const GatewayStatus();
    final j = Map<String, dynamic>.from(json);
    if (!j.boolean('configured')) return const GatewayStatus();
    return GatewayStatus(
      configured: true,
      mode: j.str('mode') ?? 'sandbox',
      isActive: j.boolean('is_active'),
      storeId: j.str('store_id'),
      updatedAt: j.date('updated_at'),
    );
  }
}

class GatewayInput {
  const GatewayInput({this.mode = 'sandbox', this.storeId = '', this.secret = ''});

  final String mode;
  final String storeId;
  final String secret;

  /// The password is only needed the first time. Leaving it empty later keeps
  /// the saved one.
  FieldErrors validate({required bool alreadyConfigured}) {
    final errors = <String, String>{};
    if (storeId.trim().isEmpty) errors['storeId'] = 'Enter the store ID.';
    if (storeId.trim().length > 80) errors['storeId'] = 'That store ID looks too long.';
    if (!alreadyConfigured && secret.trim().isEmpty) {
      errors['secret'] = 'Enter the store password.';
    }
    return errors;
  }
}

/// Where SSLCommerz should send its server notices (IPN). Empty when the
/// project address is unknown.
String gatewayIpnUrl(String supabaseUrl) {
  final base = supabaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  if (base.isEmpty) return '';
  return '$base/functions/v1/payments-callback?result=ipn';
}
