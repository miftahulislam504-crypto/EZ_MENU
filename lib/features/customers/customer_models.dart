import '../../core/logic/localized.dart';
import '../../core/utils/json_utils.dart';

/// One row of the customer list (`list_customers`).
class CustomerRow {
  const CustomerRow({
    required this.id,
    this.name,
    this.phone,
    this.email,
    this.orders = 0,
    this.spent = 0,
    this.lastOrderAt,
    this.points = 0,
    this.lifetimePoints = 0,
    this.tier,
    this.verified = false,
    this.marketingConsent = false,
    this.joinedAt,
  });

  final String id;
  final String? name;
  final String? phone;
  final String? email;
  final int orders;
  final double spent;
  final DateTime? lastOrderAt;
  final int points;
  final int lifetimePoints;
  final String? tier;
  final bool verified;
  final bool marketingConsent;
  final DateTime? joinedAt;

  /// The name, else the phone number, else a plain word.
  String get displayName {
    final n = name?.trim() ?? '';
    if (n.isNotEmpty) return n;
    final p = phone?.trim() ?? '';
    return p.isNotEmpty ? p : 'Guest';
  }

  bool get isReturning => orders >= 2;

  factory CustomerRow.fromJson(Map<String, dynamic> j) => CustomerRow(
        id: j.requireStr('id'),
        name: j.str('name'),
        phone: j.str('phone'),
        email: j.str('email'),
        orders: j.integer('orders'),
        spent: j.number('spent'),
        lastOrderAt: j.date('last_order_at'),
        points: j.integer('points'),
        lifetimePoints: j.integer('lifetime_points'),
        tier: j.str('tier'),
        verified: j.boolean('verified'),
        marketingConsent: j.boolean('marketing_consent'),
        joinedAt: j.date('joined_at'),
      );
}

/// A page of customers and how many match in all.
class CustomerPage {
  const CustomerPage({this.total = 0, this.customers = const []});

  final int total;
  final List<CustomerRow> customers;

  static CustomerPage parse(Object? data) {
    if (data is! Map) return const CustomerPage();
    final map = Map<String, dynamic>.from(data);
    return CustomerPage(
      total: map.integer('total'),
      customers: [for (final row in map.mapList('customers')) CustomerRow.fromJson(row)],
    );
  }
}

class CustomerDetail {
  const CustomerDetail({
    required this.id,
    this.name,
    this.phone,
    this.email,
    this.language,
    this.birthMonth,
    this.birthDay,
    this.marketingConsent = false,
    this.verified = false,
    this.notes,
    this.joinedAt,
    this.points = 0,
    this.lifetimePoints = 0,
    this.tierNameEn,
    this.tierNameBn,
  });

  final String id;
  final String? name;
  final String? phone;
  final String? email;
  final String? language;
  final int? birthMonth;
  final int? birthDay;
  final bool marketingConsent;
  final bool verified;
  final String? notes;
  final DateTime? joinedAt;
  final int points;
  final int lifetimePoints;
  final String? tierNameEn;
  final String? tierNameBn;

  String get displayName {
    final n = name?.trim() ?? '';
    if (n.isNotEmpty) return n;
    final p = phone?.trim() ?? '';
    return p.isNotEmpty ? p : 'Guest';
  }

  String? get tierName {
    if ((tierNameEn ?? '').isEmpty && (tierNameBn ?? '').isEmpty) return null;
    return dashboardName(tierNameEn, tierNameBn);
  }

  factory CustomerDetail.fromJson(Map<String, dynamic> j) => CustomerDetail(
        id: j.requireStr('id'),
        name: j.str('name'),
        phone: j.str('phone'),
        email: j.str('email'),
        language: j.str('language'),
        birthMonth: j.intOrNull('birth_month'),
        birthDay: j.intOrNull('birth_day'),
        marketingConsent: j.boolean('marketing_consent'),
        verified: j.boolean('verified'),
        notes: j.str('notes'),
        joinedAt: j.date('joined_at'),
        points: j.integer('points'),
        lifetimePoints: j.integer('lifetime_points'),
        tierNameEn: j.str('tier_name_en'),
        tierNameBn: j.str('tier_name_bn'),
      );
}

class CustomerStats {
  const CustomerStats({
    this.orders = 0,
    this.cancelled = 0,
    this.spent = 0,
    this.average = 0,
    this.firstOrderAt,
    this.lastOrderAt,
  });

  final int orders;
  final int cancelled;
  final double spent;
  final double average;
  final DateTime? firstOrderAt;
  final DateTime? lastOrderAt;

  factory CustomerStats.fromJson(Map<String, dynamic> j) => CustomerStats(
        orders: j.integer('orders'),
        cancelled: j.integer('cancelled'),
        spent: j.number('spent'),
        average: j.number('average'),
        firstOrderAt: j.date('first_order_at'),
        lastOrderAt: j.date('last_order_at'),
      );
}

class FavouriteDishRow {
  const FavouriteDishRow({required this.itemId, this.nameEn, this.nameBn, this.quantity = 0});

  final String itemId;
  final String? nameEn;
  final String? nameBn;
  final int quantity;

  String get name => dashboardName(nameEn, nameBn);

  factory FavouriteDishRow.fromJson(Map<String, dynamic> j) => FavouriteDishRow(
        itemId: j.requireStr('item_id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        quantity: j.integer('quantity'),
      );
}

class CustomerOrderRow {
  const CustomerOrderRow({
    required this.id,
    this.orderNo,
    this.status = '',
    this.orderType = '',
    this.total = 0,
    this.placedAt,
    this.branchNameEn,
    this.branchNameBn,
  });

  final String id;
  final String? orderNo;
  final String status;
  final String orderType;
  final double total;
  final DateTime? placedAt;
  final String? branchNameEn;
  final String? branchNameBn;

  String get branchName => dashboardName(branchNameEn, branchNameBn, fallback: '');

  factory CustomerOrderRow.fromJson(Map<String, dynamic> j) => CustomerOrderRow(
        id: j.requireStr('id'),
        orderNo: j.str('order_no'),
        status: j.requireStr('status'),
        orderType: j.requireStr('order_type'),
        total: j.number('total'),
        placedAt: j.date('placed_at'),
        branchNameEn: j.str('branch_name_en'),
        branchNameBn: j.str('branch_name_bn'),
      );
}

/// One line of the points ledger.
class LedgerRow {
  const LedgerRow({
    required this.kind,
    this.points = 0,
    this.balanceAfter = 0,
    this.note,
    this.orderId,
    this.createdAt,
  });

  final String kind;
  final int points;
  final int balanceAfter;
  final String? note;
  final String? orderId;
  final DateTime? createdAt;

  factory LedgerRow.fromJson(Map<String, dynamic> j) => LedgerRow(
        kind: j.requireStr('kind'),
        points: j.integer('points'),
        balanceAfter: j.integer('balance_after'),
        note: j.str('note'),
        orderId: j.str('order_id'),
        createdAt: j.date('created_at'),
      );
}

class CustomerFeedbackRow {
  const CustomerFeedbackRow({
    required this.id,
    this.kind = 'review',
    this.rating,
    this.comment,
    this.status = '',
    this.createdAt,
  });

  final String id;
  final String kind;
  final int? rating;
  final String? comment;
  final String status;
  final DateTime? createdAt;

  factory CustomerFeedbackRow.fromJson(Map<String, dynamic> j) => CustomerFeedbackRow(
        id: j.requireStr('id'),
        kind: j.requireStr('kind'),
        rating: j.intOrNull('rating'),
        comment: j.str('comment'),
        status: j.requireStr('status'),
        createdAt: j.date('created_at'),
      );
}

/// Everything `get_customer_profile` returns.
class CustomerProfile {
  const CustomerProfile({
    required this.detail,
    this.stats = const CustomerStats(),
    this.favourites = const [],
    this.orders = const [],
    this.ledger = const [],
    this.feedback = const [],
  });

  final CustomerDetail detail;
  final CustomerStats stats;
  final List<FavouriteDishRow> favourites;
  final List<CustomerOrderRow> orders;
  final List<LedgerRow> ledger;
  final List<CustomerFeedbackRow> feedback;

  /// Null when the answer is an error (not found, or no permission).
  static CustomerProfile? tryParse(Object? data) {
    if (data is! Map) return null;
    final map = Map<String, dynamic>.from(data);
    if (map['error'] != null) return null;
    final customer = map.jsonMap('customer');
    if (customer.str('id') == null) return null;
    return CustomerProfile(
      detail: CustomerDetail.fromJson(customer),
      stats: CustomerStats.fromJson(map.jsonMap('stats')),
      favourites: [for (final r in map.mapList('favourite_dishes')) FavouriteDishRow.fromJson(r)],
      orders: [for (final r in map.mapList('recent_orders')) CustomerOrderRow.fromJson(r)],
      ledger: [for (final r in map.mapList('loyalty')) LedgerRow.fromJson(r)],
      feedback: [for (final r in map.mapList('feedback')) CustomerFeedbackRow.fromJson(r)],
    );
  }
}
