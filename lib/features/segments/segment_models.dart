import '../../core/utils/json_utils.dart';

/// Models of the customer segment screens. They read the JSON of the database
/// functions `list_segments`, `get_segment_overview`, `preview_segment` and
/// `get_segment_members`, and ignore rows that do not parse.

/// The error code of an answer such as `{error: not_allowed}`, or null when the
/// answer is not an error.
String? segmentErrorCode(Object? raw) {
  if (raw is! Map) return null;
  final error = raw['error'];
  return error is String && error.isNotEmpty ? error : null;
}

/// The sentence for an error code of the segment and campaign functions.
String segmentErrorText(String code) {
  switch (code) {
    case 'not_allowed':
      return 'You do not have permission to work with customer segments and campaigns.';
  }
  return 'Something went wrong. Try again.';
}

/// The keys of the segment rules, as the database knows them.
class RuleKeys {
  const RuleKeys._();

  static const minOrders = 'min_orders';
  static const maxOrders = 'max_orders';
  static const minSpend = 'min_spend';
  static const maxSpend = 'max_spend';
  static const lastOrderWithinDays = 'last_order_within_days';
  static const lastOrderBeforeDays = 'last_order_before_days';
  static const firstOrderWithinDays = 'first_order_within_days';
  static const neverOrdered = 'never_ordered';
  static const tierIds = 'tier_ids';
  static const birthdayInDays = 'birthday_in_days';
  static const birthdayMonth = 'birthday_month';
  static const branchIds = 'branch_ids';
  static const orderTypes = 'order_types';
  static const minRating = 'min_rating';
  static const maxRating = 'max_rating';
  static const hasAccount = 'has_account';
  static const minPoints = 'min_points';
  static const consentedOnly = 'consented_only';

  static const all = <String>[
    minOrders, maxOrders, minSpend, maxSpend, lastOrderWithinDays, lastOrderBeforeDays,
    firstOrderWithinDays, neverOrdered, tierIds, birthdayInDays, birthdayMonth, branchIds,
    orderTypes, minRating, maxRating, hasAccount, minPoints, consentedOnly,
  ];

  static const _flags = <String>{neverOrdered, hasAccount, consentedOnly};
  static const _lists = <String>{tierIds, branchIds, orderTypes};
  static const _numbers = <String>{minSpend, maxSpend, minRating, maxRating};
}

/// The rules of a segment: everything is ANDed. Immutable; [set] gives a changed copy.
/// A rule that is empty (null, an empty list) is dropped, so [toJson] holds only real rules.
class SegmentRules {
  const SegmentRules([this.values = const <String, Object>{}]);

  final Map<String, Object> values;

  bool get isEmpty => values.isEmpty;
  bool get isNotEmpty => values.isNotEmpty;

  int? _int(String key) {
    final v = values[key];
    return v is num ? v.toInt() : null;
  }

  double? _num(String key) {
    final v = values[key];
    return v is num ? v.toDouble() : null;
  }

  bool? _bool(String key) {
    final v = values[key];
    return v is bool ? v : null;
  }

  List<String> _list(String key) {
    final v = values[key];
    return v is List ? v.map((e) => e.toString()).toList() : const <String>[];
  }

  int? get minOrders => _int(RuleKeys.minOrders);
  int? get maxOrders => _int(RuleKeys.maxOrders);
  double? get minSpend => _num(RuleKeys.minSpend);
  double? get maxSpend => _num(RuleKeys.maxSpend);
  int? get lastOrderWithinDays => _int(RuleKeys.lastOrderWithinDays);
  int? get lastOrderBeforeDays => _int(RuleKeys.lastOrderBeforeDays);
  int? get firstOrderWithinDays => _int(RuleKeys.firstOrderWithinDays);
  bool? get neverOrdered => _bool(RuleKeys.neverOrdered);
  List<String> get tierIds => _list(RuleKeys.tierIds);
  int? get birthdayInDays => _int(RuleKeys.birthdayInDays);
  int? get birthdayMonth => _int(RuleKeys.birthdayMonth);
  List<String> get branchIds => _list(RuleKeys.branchIds);
  List<String> get orderTypes => _list(RuleKeys.orderTypes);
  double? get minRating => _num(RuleKeys.minRating);
  double? get maxRating => _num(RuleKeys.maxRating);
  bool? get hasAccount => _bool(RuleKeys.hasAccount);
  int? get minPoints => _int(RuleKeys.minPoints);
  bool get consentedOnly => _bool(RuleKeys.consentedOnly) ?? false;

  /// A copy with [key] set to [value]. Null, an empty list, an empty text and a
  /// flag set to false (for the "only" flags) remove the rule.
  SegmentRules set(String key, Object? value) {
    final next = Map<String, Object>.from(values);
    final drop = value == null ||
        (value is List && value.isEmpty) ||
        (value is String && value.trim().isEmpty) ||
        (key == RuleKeys.consentedOnly && value == false);
    if (drop) {
      next.remove(key);
    } else {
      next[key] = value is List ? List<String>.from(value.map((e) => e.toString())) : value;
    }
    return SegmentRules(next);
  }

  Map<String, dynamic> toJson() => Map<String, dynamic>.from(values);

  static SegmentRules fromJson(Object? raw) {
    if (raw is! Map) return const SegmentRules();
    final out = <String, Object>{};
    for (final key in RuleKeys.all) {
      final v = raw[key];
      if (v == null) continue;
      if (RuleKeys._lists.contains(key)) {
        if (v is List && v.isNotEmpty) out[key] = v.map((e) => e.toString()).toList();
      } else if (RuleKeys._flags.contains(key)) {
        if (v is bool) out[key] = v;
      } else if (v is num) {
        out[key] = RuleKeys._numbers.contains(key) ? v.toDouble() : v.toInt();
      } else if (v is String) {
        final parsed = num.tryParse(v);
        if (parsed != null) out[key] = RuleKeys._numbers.contains(key) ? parsed.toDouble() : parsed.toInt();
      }
    }
    return SegmentRules(out);
  }

  @override
  bool operator ==(Object other) {
    if (other is! SegmentRules || other.values.length != values.length) return false;
    for (final e in values.entries) {
      final o = other.values[e.key];
      if (e.value is List) {
        if (o is! List || o.join('|') != (e.value as List).join('|')) return false;
      } else if (o != e.value) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAllUnordered(values.entries.map((e) => Object.hash(e.key, e.value is List ? (e.value as List).join('|') : e.value)));
}

/// A saved segment with its size.
class Segment {
  const Segment({
    required this.id,
    required this.name,
    this.description,
    this.presetKey,
    this.rules = const SegmentRules(),
    this.isActive = true,
    this.members = 0,
    this.consented = 0,
    this.campaigns = 0,
  });

  final String id;
  final String name;
  final String? description;
  final String? presetKey;
  final SegmentRules rules;
  final bool isActive;
  final int members;
  final int consented;
  final int campaigns;

  static Segment? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    final name = j.str('name');
    if (id == null || name == null) return null;
    return Segment(
      id: id,
      name: name,
      description: j.str('description'),
      presetKey: j.str('preset_key'),
      rules: SegmentRules.fromJson(j['rules']),
      isActive: j.boolean('is_active', fallback: true),
      members: j.integer('members'),
      consented: j.integer('consented'),
      campaigns: j.integer('campaigns'),
    );
  }
}

/// The answer of `list_segments`.
class SegmentList {
  const SegmentList(this.segments);

  final List<Segment> segments;

  static SegmentList? tryParse(Object? raw) {
    if (raw is! Map || segmentErrorCode(raw) != null) return null;
    final rows = Map<String, dynamic>.from(raw).mapList('segments');
    return SegmentList([for (final r in rows) ?Segment.tryParse(r)]);
  }
}

/// One group (a preset or an RFM group) with how many customers are in it.
class GroupCount {
  const GroupCount({required this.key, required this.count, required this.consented});

  final String key;
  final int count;
  final int consented;

  static GroupCount? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final key = j.str('key');
    if (key == null) return null;
    return GroupCount(key: key, count: j.integer('count'), consented: j.integer('consented'));
  }
}

/// The answer of `get_segment_overview`.
class SegmentOverview {
  const SegmentOverview({
    required this.total,
    required this.consented,
    required this.withOrders,
    required this.presets,
    required this.rfm,
  });

  final int total;
  final int consented;
  final int withOrders;
  final List<GroupCount> presets;
  final List<GroupCount> rfm;

  static SegmentOverview? tryParse(Object? raw) {
    if (raw is! Map || segmentErrorCode(raw) != null) return null;
    final j = Map<String, dynamic>.from(raw);
    return SegmentOverview(
      total: j.integer('total'),
      consented: j.integer('consented'),
      withOrders: j.integer('with_orders'),
      presets: [for (final r in j.mapList('presets')) ?GroupCount.tryParse(r)],
      rfm: [for (final r in j.mapList('rfm')) ?GroupCount.tryParse(r)],
    );
  }
}

/// A customer in the sample of a preview.
class SegmentSample {
  const SegmentSample({required this.id, this.name, this.phone, this.consent = false});

  final String id;
  final String? name;
  final String? phone;
  final bool consent;

  static SegmentSample? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    if (id == null) return null;
    return SegmentSample(id: id, name: j.str('name'), phone: j.str('phone'), consent: j.boolean('consent'));
  }
}

/// The answer of `preview_segment`: how big an audience is, before it is saved.
class SegmentPreview {
  const SegmentPreview({
    required this.count,
    required this.consented,
    required this.notConsented,
    required this.averageSpend,
    required this.averageOrders,
    required this.sample,
  });

  final int count;
  final int consented;
  final int notConsented;
  final double averageSpend;
  final double averageOrders;
  final List<SegmentSample> sample;

  static SegmentPreview? tryParse(Object? raw) {
    if (raw is! Map || segmentErrorCode(raw) != null) return null;
    final j = Map<String, dynamic>.from(raw);
    return SegmentPreview(
      count: j.integer('count'),
      consented: j.integer('consented'),
      notConsented: j.integer('not_consented'),
      averageSpend: j.number('average_spend'),
      averageOrders: j.number('average_orders'),
      sample: [for (final r in j.mapList('sample')) ?SegmentSample.tryParse(r)],
    );
  }
}

/// A customer in the member list of a segment.
class SegmentMember {
  const SegmentMember({
    required this.id,
    this.name,
    this.phone,
    this.consent = false,
    this.orders = 0,
    this.spend = 0,
    this.lastOrderAt,
  });

  final String id;
  final String? name;
  final String? phone;
  final bool consent;
  final int orders;
  final double spend;
  final DateTime? lastOrderAt;

  static SegmentMember? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    if (id == null) return null;
    return SegmentMember(
      id: id,
      name: j.str('name'),
      phone: j.str('phone'),
      consent: j.boolean('consent'),
      orders: j.integer('orders'),
      spend: j.number('spend'),
      lastOrderAt: j.date('last_order_at'),
    );
  }
}

/// The answer of `get_segment_members`.
class SegmentMembersPage {
  const SegmentMembersPage({required this.total, required this.members});

  final int total;
  final List<SegmentMember> members;

  static SegmentMembersPage? tryParse(Object? raw) {
    if (raw is! Map || segmentErrorCode(raw) != null) return null;
    final j = Map<String, dynamic>.from(raw);
    return SegmentMembersPage(
      total: j.integer('total'),
      members: [for (final r in j.mapList('members')) ?SegmentMember.tryParse(r)],
    );
  }
}
