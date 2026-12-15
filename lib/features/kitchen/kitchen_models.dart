import '../../core/utils/json_utils.dart';

/// Item status values the database uses for the kitchen (`order_items.item_status`).
class ItemStatus {
  const ItemStatus._();

  static const String pending = 'pending';
  static const String preparing = 'preparing';
  static const String ready = 'ready';
  static const String served = 'served';
}

/// One choice made on a dish, such as "Spice: Hot".
class KitchenOption {
  const KitchenOption({this.group, required this.name});

  final String? group;
  final String name;

  String get text => group == null ? name : '$group: $name';

  static KitchenOption? tryParse(Map<String, dynamic> j) {
    final name = j.str('name_en') ?? j.str('name_bn');
    if (name == null) return null;
    return KitchenOption(group: j.str('group_name_en') ?? j.str('group_name_bn'), name: name);
  }
}

class KitchenItem {
  const KitchenItem({
    required this.id,
    this.lineNo = 0,
    this.nameEn,
    this.nameBn,
    this.quantity = 1,
    this.options = const <KitchenOption>[],
    this.note,
    this.itemStatus = ItemStatus.pending,
    this.statusAt,
    this.stationId,
    this.isAddition = false,
  });

  final String id;
  final int lineNo;
  final String? nameEn;
  final String? nameBn;
  final int quantity;
  final List<KitchenOption> options;
  final String? note;
  final String itemStatus;
  final DateTime? statusAt;
  final String? stationId;

  /// Added to a running order after the first send.
  final bool isAddition;

  String get name => nameEn ?? nameBn ?? 'Dish';

  /// Finished by the kitchen (ready, or already served).
  bool get isDone => itemStatus == ItemStatus.ready || itemStatus == ItemStatus.served;

  KitchenItem copyWith({String? itemStatus}) => KitchenItem(
        id: id,
        lineNo: lineNo,
        nameEn: nameEn,
        nameBn: nameBn,
        quantity: quantity,
        options: options,
        note: note,
        itemStatus: itemStatus ?? this.itemStatus,
        statusAt: statusAt,
        stationId: stationId,
        isAddition: isAddition,
      );

  factory KitchenItem.fromJson(Map<String, dynamic> j) => KitchenItem(
        id: j.requireStr('id'),
        lineNo: j.integer('line_no'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        quantity: j.integer('quantity', fallback: 1),
        options: [
          for (final o in j.mapList('options'))
            if (KitchenOption.tryParse(o) case final option?) option,
        ],
        note: j.str('note'),
        itemStatus: j.str('item_status') ?? ItemStatus.pending,
        statusAt: j.date('status_at'),
        stationId: j.str('station_id'),
        isAddition: j.boolean('is_addition'),
      );
}

class KitchenTicket {
  const KitchenTicket({
    required this.id,
    required this.orderNo,
    required this.orderType,
    required this.status,
    this.tableName,
    this.priority = false,
    this.note,
    this.source,
    this.placedAt,
    this.confirmedAt,
    this.preparingAt,
    this.readyAt,
    this.scheduledFor,
    this.estimatedReadyAt,
    this.thresholdMin,
    this.dueAt,
    this.items = const <KitchenItem>[],
  });

  final String id;
  final String orderNo;
  final String orderType;

  /// confirmed, preparing or ready.
  final String status;
  final String? tableName;
  final bool priority;
  final String? note;
  final String? source;
  final DateTime? placedAt;
  final DateTime? confirmedAt;
  final DateTime? preparingAt;
  final DateTime? readyAt;
  final DateTime? scheduledFor;
  final DateTime? estimatedReadyAt;

  /// Minutes the kitchen has before the ticket counts as late.
  final int? thresholdMin;

  /// When the ticket turns late. Null for a ticket that is already ready.
  final DateTime? dueAt;
  final List<KitchenItem> items;

  /// The moment the kitchen got the ticket.
  DateTime? get receivedAt => confirmedAt ?? placedAt;

  bool get isScheduled => scheduledFor != null;

  KitchenTicket copyWith({List<KitchenItem>? items, String? status, bool? priority}) =>
      KitchenTicket(
        id: id,
        orderNo: orderNo,
        orderType: orderType,
        status: status ?? this.status,
        tableName: tableName,
        priority: priority ?? this.priority,
        note: note,
        source: source,
        placedAt: placedAt,
        confirmedAt: confirmedAt,
        preparingAt: preparingAt,
        readyAt: readyAt,
        scheduledFor: scheduledFor,
        estimatedReadyAt: estimatedReadyAt,
        thresholdMin: thresholdMin,
        dueAt: dueAt,
        items: items ?? this.items,
      );

  factory KitchenTicket.fromJson(Map<String, dynamic> j) => KitchenTicket(
        id: j.requireStr('id'),
        orderNo: j.str('order_no') ?? '',
        orderType: j.str('order_type') ?? 'dine_in',
        status: j.str('status') ?? 'confirmed',
        tableName: j.str('table_name'),
        priority: j.boolean('priority'),
        note: j.str('note'),
        source: j.str('source'),
        placedAt: j.date('placed_at'),
        confirmedAt: j.date('confirmed_at'),
        preparingAt: j.date('preparing_at'),
        readyAt: j.date('ready_at'),
        scheduledFor: j.date('scheduled_for'),
        estimatedReadyAt: j.date('estimated_ready_at'),
        thresholdMin: j.intOrNull('threshold_min'),
        dueAt: j.date('due_at'),
        items: [for (final i in j.mapList('items')) KitchenItem.fromJson(i)],
      );
}

class KitchenStation {
  const KitchenStation({
    required this.id,
    this.nameEn,
    this.nameBn,
    this.color = '#166A4C',
    this.sortOrder = 0,
    this.isActive = true,
    this.categoryIds = const <String>[],
  });

  final String id;
  final String? nameEn;
  final String? nameBn;

  /// `#RRGGBB`.
  final String color;
  final int sortOrder;
  final bool isActive;
  final List<String> categoryIds;

  String get name => nameEn ?? nameBn ?? 'Station';

  factory KitchenStation.fromJson(Map<String, dynamic> j) => KitchenStation(
        id: j.requireStr('id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        color: j.str('color') ?? '#166A4C',
        sortOrder: j.integer('sort_order'),
        isActive: j.boolean('is_active', fallback: true),
        categoryIds: j.stringList('category_ids'),
      );
}

class KitchenSettings {
  const KitchenSettings({
    this.itemTracking = true,
    this.partialReady = false,
    this.delayAfterMin = 0,
    this.scheduledLeadMin = 60,
    this.prepTimeMin = 15,
  });

  /// Dishes can be moved one by one.
  final bool itemTracking;

  /// An order may show as partly ready.
  final bool partialReady;

  /// 0 means the late limit follows the preparation time.
  final int delayAfterMin;
  final int scheduledLeadMin;
  final int prepTimeMin;

  factory KitchenSettings.fromJson(Map<String, dynamic> j) => KitchenSettings(
        itemTracking: j.boolean('item_tracking', fallback: true),
        partialReady: j.boolean('partial_ready'),
        delayAfterMin: j.integer('delay_after_min'),
        scheduledLeadMin: j.integer('scheduled_lead_min', fallback: 60),
        prepTimeMin: j.integer('prep_time_min', fallback: 15),
      );
}

/// What the kitchen display shows: the live tickets of one branch.
class KitchenBoard {
  const KitchenBoard({
    this.orders = const <KitchenTicket>[],
    this.stations = const <KitchenStation>[],
    this.upcomingScheduled = 0,
    this.settings = const KitchenSettings(),
    this.canOperate = false,
    this.canAvailability = false,
    this.serverTime,
    this.fetchedAt,
  });

  final List<KitchenTicket> orders;
  final List<KitchenStation> stations;

  /// Scheduled orders that are further away than the lead time, so not on the
  /// board yet.
  final int upcomingScheduled;
  final KitchenSettings settings;
  final bool canOperate;
  final bool canAvailability;
  final DateTime? serverTime;

  /// The device clock when the board was read, to measure clock skew.
  final DateTime? fetchedAt;

  static KitchenBoard? tryParse(Object? data, {DateTime? fetchedAt}) {
    if (data is! Map) return null;
    final j = Map<String, dynamic>.from(data);
    if (j['error'] != null) return null;
    final can = j.jsonMap('can');
    return KitchenBoard(
      orders: [for (final o in j.mapList('orders')) KitchenTicket.fromJson(o)],
      stations: [for (final s in j.mapList('stations')) KitchenStation.fromJson(s)],
      upcomingScheduled: j.integer('upcoming_scheduled'),
      settings: KitchenSettings.fromJson(j.jsonMap('settings')),
      canOperate: can.boolean('operate'),
      canAvailability: can.boolean('availability'),
      serverTime: j.date('server_time'),
      fetchedAt: fetchedAt,
    );
  }
}

/// A dish on the quick sold out board (`get_availability_board`).
class AvailabilityItem {
  const AvailabilityItem({
    required this.id,
    this.nameEn,
    this.nameBn,
    this.categoryId,
    this.categoryName,
    this.soldOut = false,
    this.soldOutUntil,
    this.branchOverride = false,
  });

  final String id;
  final String? nameEn;
  final String? nameBn;
  final String? categoryId;
  final String? categoryName;
  final bool soldOut;
  final DateTime? soldOutUntil;
  final bool branchOverride;

  String get name => nameEn ?? nameBn ?? 'Dish';

  AvailabilityItem copyWith({bool? soldOut, DateTime? soldOutUntil, bool clearUntil = false}) =>
      AvailabilityItem(
        id: id,
        nameEn: nameEn,
        nameBn: nameBn,
        categoryId: categoryId,
        categoryName: categoryName,
        soldOut: soldOut ?? this.soldOut,
        soldOutUntil: clearUntil ? null : (soldOutUntil ?? this.soldOutUntil),
        branchOverride: branchOverride,
      );

  factory AvailabilityItem.fromJson(Map<String, dynamic> j) => AvailabilityItem(
        id: j.requireStr('id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        categoryId: j.str('category_id'),
        categoryName: j.str('category_name_en') ?? j.str('category_name_bn'),
        soldOut: j.boolean('sold_out'),
        soldOutUntil: j.date('sold_out_until'),
        branchOverride: j.boolean('branch_override'),
      );

  static List<AvailabilityItem> listFrom(Object? data) {
    if (data is! Map) return const <AvailabilityItem>[];
    return [
      for (final i in Map<String, dynamic>.from(data).mapList('items')) AvailabilityItem.fromJson(i),
    ];
  }
}

class SetupCategory {
  const SetupCategory({required this.id, this.parentId, this.nameEn, this.nameBn});

  final String id;
  final String? parentId;
  final String? nameEn;
  final String? nameBn;

  String get name => nameEn ?? nameBn ?? 'Category';

  factory SetupCategory.fromJson(Map<String, dynamic> j) => SetupCategory(
        id: j.requireStr('id'),
        parentId: j.str('parent_id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
      );
}

/// Stations and the menu categories that can be given to them.
class KitchenSetup {
  const KitchenSetup({this.stations = const <KitchenStation>[], this.categories = const <SetupCategory>[]});

  final List<KitchenStation> stations;
  final List<SetupCategory> categories;

  static KitchenSetup? tryParse(Object? data) {
    if (data is! Map) return null;
    final j = Map<String, dynamic>.from(data);
    if (j['error'] != null) return null;
    return KitchenSetup(
      stations: [for (final s in j.mapList('stations')) KitchenStation.fromJson(s)],
      categories: [for (final c in j.mapList('categories')) SetupCategory.fromJson(c)],
    );
  }
}

class HourStat {
  const HourStat({required this.hour, required this.orders, this.avgTotalMin});

  final int hour;
  final int orders;
  final double? avgTotalMin;
}

class SlowDish {
  const SlowDish({required this.name, required this.orders, this.avgTotalMin});

  final String name;
  final int orders;
  final double? avgTotalMin;
}

/// `get_kitchen_performance`.
class KitchenPerformance {
  const KitchenPerformance({
    this.orders = 0,
    this.avgWaitMin,
    this.avgPrepMin,
    this.avgTotalMin,
    this.late = 0,
    this.byHour = const <HourStat>[],
    this.slowest = const <SlowDish>[],
  });

  final int orders;
  final double? avgWaitMin;
  final double? avgPrepMin;
  final double? avgTotalMin;
  final int late;
  final List<HourStat> byHour;
  final List<SlowDish> slowest;

  static KitchenPerformance? tryParse(Object? data) {
    if (data is! Map) return null;
    final j = Map<String, dynamic>.from(data);
    if (j['error'] != null) return null;
    final s = j.jsonMap('summary');
    return KitchenPerformance(
      orders: s.integer('orders'),
      avgWaitMin: s.numberOrNull('avg_wait_min'),
      avgPrepMin: s.numberOrNull('avg_prep_min'),
      avgTotalMin: s.numberOrNull('avg_total_min'),
      late: s.integer('late'),
      byHour: [
        for (final h in j.mapList('by_hour'))
          HourStat(hour: h.integer('hour'), orders: h.integer('orders'), avgTotalMin: h.numberOrNull('avg_total_min')),
      ],
      slowest: [
        for (final d in j.mapList('slowest'))
          SlowDish(name: d.str('name') ?? 'Dish', orders: d.integer('orders'), avgTotalMin: d.numberOrNull('avg_total_min')),
      ],
    );
  }
}

/// `#RRGGBB` as an opaque ARGB integer; a green fallback for anything else.
int parseHexColor(String? hex) {
  final text = (hex ?? '').trim();
  final match = RegExp(r'^#?([0-9A-Fa-f]{6})$').firstMatch(text);
  if (match == null) return 0xFF166A4C;
  return 0xFF000000 | int.parse(match.group(1)!, radix: 16);
}

/// The colours a station can be given (all dark enough for white text).
const List<String> stationColors = [
  '#166A4C',
  '#B4551D',
  '#1D5FB4',
  '#8A3FA0',
  '#B02A4B',
  '#6B6B1D',
  '#0F7A7A',
  '#555C66',
];
