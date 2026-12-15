import '../../core/utils/json_utils.dart';

/// Models of the integration screens. They read the JSON of the database functions
/// `list_integrations`, `get_integration`, `list_item_map`, `list_integration_events`,
/// `list_sync_log`, `import_item_map` and friends, and ignore rows that do not parse.

/// The error code of a function that answers `{error: ...}`, or null.
String? integrationErrorCode(Object? raw) {
  if (raw is! Map) return null;
  final error = raw['error'];
  return error is String && error.isNotEmpty ? error : null;
}

/// The sentence for an error code of the integration functions.
String integrationErrorText(String code) {
  switch (code) {
    case 'not_allowed':
      return 'You do not have permission to manage integrations. Ask the owner.';
  }
  return 'Something went wrong. Try again.';
}

/// How many events of a connection are in each state.
class EventCounts {
  const EventCounts({
    this.pending = 0,
    this.failed = 0,
    this.skipped = 0,
    this.sent24h = 0,
    this.sent = 0,
  });

  /// Waiting or being sent now.
  final int pending;
  final int failed;
  final int skipped;
  final int sent24h;
  final int sent;

  /// Events that need a person: failed ones and ones skipped by the system.
  int get needAttention => failed + skipped;

  static EventCounts fromJson(Object? raw) {
    if (raw is! Map) return const EventCounts();
    final j = Map<String, dynamic>.from(raw);
    return EventCounts(
      pending: j.integer('pending'),
      failed: j.integer('failed'),
      skipped: j.integer('skipped'),
      sent24h: j.integer('sent_24h'),
      sent: j.integer('sent'),
    );
  }
}

/// One connection to another system.
class Integration {
  const Integration({
    required this.id,
    required this.provider,
    required this.name,
    this.baseUrl,
    this.status = 'draft',
    this.masterMenuPrice = 'ez_menu',
    this.masterStock = 'none',
    this.pushOrders = true,
    this.pushPayments = true,
    this.pushInvoices = false,
    this.pushCancellations = true,
    this.stockAutoSoldOut = true,
    this.stockAutoRestock = true,
    this.lastSuccessAt,
    this.lastError,
    this.consecutiveFailures = 0,
    this.inboundKeyHint,
    this.hasInboundKey = false,
    this.health = 'draft',
    this.counts = const EventCounts(),
    this.branchesMapped = 0,
    this.itemsMapped = 0,
    this.hasCredentials = false,
  });

  final String id;

  /// `ez_pos`, `ez_erp` or `webhook`.
  final String provider;
  final String name;
  final String? baseUrl;

  /// `draft`, `connected`, `paused` or `error`.
  final String status;

  /// `ez_menu` or `external`.
  final String masterMenuPrice;

  /// `none` or `external`.
  final String masterStock;
  final bool pushOrders;
  final bool pushPayments;
  final bool pushInvoices;
  final bool pushCancellations;
  final bool stockAutoSoldOut;
  final bool stockAutoRestock;
  final DateTime? lastSuccessAt;
  final String? lastError;
  final int consecutiveFailures;
  final String? inboundKeyHint;
  final bool hasInboundKey;

  /// `draft`, `paused`, `error`, `attention` or `healthy`.
  final String health;
  final EventCounts counts;
  final int branchesMapped;
  final int itemsMapped;
  final bool hasCredentials;

  bool get externalPrices => masterMenuPrice == 'external';
  bool get externalStock => masterStock == 'external';
  bool get isLive => status == 'connected' || status == 'error';

  static Integration? tryParse(Object? raw, {Object? counts, String? health}) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    final provider = j.str('provider');
    if (id == null || provider == null) return null;
    return Integration(
      id: id,
      provider: provider,
      name: j.str('name') ?? '',
      baseUrl: j.str('base_url'),
      status: j.str('status') ?? 'draft',
      masterMenuPrice: j.str('master_menu_price') ?? 'ez_menu',
      masterStock: j.str('master_stock') ?? 'none',
      pushOrders: j.boolean('push_orders', fallback: true),
      pushPayments: j.boolean('push_payments', fallback: true),
      pushInvoices: j.boolean('push_invoices'),
      pushCancellations: j.boolean('push_cancellations', fallback: true),
      stockAutoSoldOut: j.boolean('stock_auto_sold_out', fallback: true),
      stockAutoRestock: j.boolean('stock_auto_restock', fallback: true),
      lastSuccessAt: j.date('last_success_at'),
      lastError: j.str('last_error'),
      consecutiveFailures: j.integer('consecutive_failures'),
      inboundKeyHint: j.str('inbound_key_hint'),
      hasInboundKey: j.boolean('has_inbound_key'),
      health: health ?? j.str('health') ?? 'draft',
      counts: EventCounts.fromJson(counts ?? j['counts']),
      branchesMapped: j.integer('branches_mapped'),
      itemsMapped: j.integer('items_mapped'),
      hasCredentials: j.boolean('has_credentials'),
    );
  }
}

/// The answer of `list_integrations`.
class IntegrationList {
  const IntegrationList(this.connections);

  final List<Integration> connections;

  static IntegrationList? tryParse(Object? raw) {
    if (raw is! Map || integrationErrorCode(raw) != null) return null;
    final rows = Map<String, dynamic>.from(raw).mapList('connections');
    return IntegrationList([for (final r in rows) ?Integration.tryParse(r)]);
  }
}

/// A branch with the id it has in the other system.
class BranchMapRow {
  const BranchMapRow({
    required this.branchId,
    required this.name,
    this.isActive = true,
    this.externalBranchId,
  });

  final String branchId;
  final String name;
  final bool isActive;
  final String? externalBranchId;

  bool get mapped => externalBranchId != null && externalBranchId!.isNotEmpty;

  static BranchMapRow? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('branch_id');
    if (id == null) return null;
    return BranchMapRow(
      branchId: id,
      name: j.str('name_en') ?? j.str('name_bn') ?? 'Branch',
      isActive: j.boolean('is_active', fallback: true),
      externalBranchId: j.str('external_branch_id'),
    );
  }
}

/// The last thing that was sent or received.
class LastSync {
  const LastSync({required this.direction, required this.kind, required this.status, this.at});

  final String direction;
  final String kind;
  final String status;
  final DateTime? at;

  static LastSync? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final kind = j.str('kind');
    if (kind == null) return null;
    return LastSync(
      direction: j.str('direction') ?? 'out',
      kind: kind,
      status: j.str('status') ?? 'applied',
      at: j.date('at'),
    );
  }
}

/// The answer of `get_integration`.
class IntegrationDetail {
  const IntegrationDetail({
    required this.connection,
    this.hasApiKey = false,
    this.hasSigningSecret = false,
    this.branches = const [],
    this.itemsTotal = 0,
    this.itemsMapped = 0,
    this.lastSync,
  });

  final Integration connection;

  /// Whether a value is stored. The value itself is never sent back.
  final bool hasApiKey;
  final bool hasSigningSecret;
  final List<BranchMapRow> branches;
  final int itemsTotal;
  final int itemsMapped;
  final LastSync? lastSync;

  int get branchesMapped => branches.where((b) => b.mapped).length;
  int get itemsUnmapped => itemsTotal > itemsMapped ? itemsTotal - itemsMapped : 0;

  static IntegrationDetail? tryParse(Object? raw) {
    if (raw is! Map || integrationErrorCode(raw) != null) return null;
    final j = Map<String, dynamic>.from(raw);
    final connection = Integration.tryParse(j['connection'], counts: j['counts'], health: j.str('health'));
    if (connection == null) return null;
    return IntegrationDetail(
      connection: connection,
      hasApiKey: j.boolean('has_api_key'),
      hasSigningSecret: j.boolean('has_signing_secret'),
      branches: [for (final r in j.mapList('branches')) ?BranchMapRow.tryParse(r)],
      itemsTotal: j.integer('items_total'),
      itemsMapped: j.integer('items_mapped'),
      lastSync: LastSync.tryParse(j['last_sync']),
    );
  }
}

/// A dish with the product it is linked to in the other system.
class ItemMapRow {
  const ItemMapRow({
    required this.itemId,
    required this.name,
    this.sku,
    this.price = 0,
    this.category,
    this.externalProductId,
    this.externalSku,
    this.lastSyncedAt,
  });

  final String itemId;
  final String name;
  final String? sku;
  final double price;
  final String? category;
  final String? externalProductId;
  final String? externalSku;
  final DateTime? lastSyncedAt;

  bool get mapped => externalProductId != null && externalProductId!.isNotEmpty;

  static ItemMapRow? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('item_id');
    if (id == null) return null;
    return ItemMapRow(
      itemId: id,
      name: j.str('name_en') ?? j.str('name_bn') ?? 'Dish',
      sku: j.str('sku'),
      price: j.number('price'),
      category: j.str('category_en') ?? j.str('category_bn'),
      externalProductId: j.str('external_product_id'),
      externalSku: j.str('external_sku'),
      lastSyncedAt: j.date('last_synced_at'),
    );
  }
}

/// One page of the dish mapping list.
class ItemMapPage {
  const ItemMapPage({
    required this.items,
    this.total = 0,
    this.mapped = 0,
    this.unmapped = 0,
  });

  final List<ItemMapRow> items;

  /// Rows that match the current search and filter.
  final int total;

  /// All dishes that are linked, and all that are not, whatever the filter.
  final int mapped;
  final int unmapped;

  static ItemMapPage? tryParse(Object? raw) {
    if (raw is! Map || integrationErrorCode(raw) != null) return null;
    final j = Map<String, dynamic>.from(raw);
    return ItemMapPage(
      items: [for (final r in j.mapList('items')) ?ItemMapRow.tryParse(r)],
      total: j.integer('total'),
      mapped: j.integer('mapped'),
      unmapped: j.integer('unmapped'),
    );
  }
}

/// One event of the outbox.
class IntegrationEvent {
  const IntegrationEvent({
    required this.id,
    required this.kind,
    required this.status,
    this.attempts = 0,
    this.lastError,
    this.createdAt,
    this.sentAt,
    this.nextAttemptAt,
    this.branchName,
    this.orderNo,
    this.total,
    this.amount,
    this.unmappedItems = 0,
  });

  final String id;
  final String kind;
  final String status;
  final int attempts;
  final String? lastError;
  final DateTime? createdAt;
  final DateTime? sentAt;
  final DateTime? nextAttemptAt;
  final String? branchName;
  final String? orderNo;
  final String? total;
  final String? amount;
  final int unmappedItems;

  bool get canRetry => status == 'failed' || status == 'skipped';
  bool get canSkip => status == 'pending' || status == 'failed';

  static IntegrationEvent? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    final kind = j.str('kind');
    if (id == null || kind == null) return null;
    return IntegrationEvent(
      id: id,
      kind: kind,
      status: j.str('status') ?? 'pending',
      attempts: j.integer('attempts'),
      lastError: j.str('last_error'),
      createdAt: j.date('created_at'),
      sentAt: j.date('sent_at'),
      nextAttemptAt: j.date('next_attempt_at'),
      branchName: j.str('branch_name'),
      orderNo: j.str('order_no'),
      total: j.str('total'),
      amount: j.str('amount'),
      unmappedItems: j.integer('unmapped_items'),
    );
  }
}

/// One page of the outbox.
class EventPage {
  const EventPage({required this.events, this.total = 0, this.counts = const EventCounts()});

  final List<IntegrationEvent> events;
  final int total;
  final EventCounts counts;

  static EventPage? tryParse(Object? raw) {
    if (raw is! Map || integrationErrorCode(raw) != null) return null;
    final j = Map<String, dynamic>.from(raw);
    return EventPage(
      events: [for (final r in j.mapList('events')) ?IntegrationEvent.tryParse(r)],
      total: j.integer('total'),
      counts: EventCounts.fromJson(j['counts']),
    );
  }
}

/// One line of the sync history.
class SyncLogEntry {
  const SyncLogEntry({
    required this.id,
    required this.direction,
    required this.kind,
    required this.status,
    this.summary = const {},
    this.createdAt,
  });

  final String id;

  /// `out` or `in`.
  final String direction;
  final String kind;

  /// `applied`, `partial`, `rejected` or `error`.
  final String status;
  final Map<String, dynamic> summary;
  final DateTime? createdAt;

  static SyncLogEntry? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    if (id == null) return null;
    return SyncLogEntry(
      id: id,
      direction: j.str('direction') ?? 'out',
      kind: j.str('kind') ?? '',
      status: j.str('status') ?? 'applied',
      summary: j.jsonMap('summary'),
      createdAt: j.date('created_at'),
    );
  }
}

/// One page of the sync history.
class SyncLogPage {
  const SyncLogPage({required this.entries, this.total = 0});

  final List<SyncLogEntry> entries;
  final int total;

  static SyncLogPage? tryParse(Object? raw) {
    if (raw is! Map || integrationErrorCode(raw) != null) return null;
    final j = Map<String, dynamic>.from(raw);
    return SyncLogPage(
      entries: [for (final r in j.mapList('entries')) ?SyncLogEntry.tryParse(r)],
      total: j.integer('total'),
    );
  }
}

/// A row of an import that was not applied, with the reason.
class ImportProblem {
  const ImportProblem({required this.row, required this.reason});

  /// The position of the row in the list that was sent, starting at 1.
  final int row;
  final String reason;

  static ImportProblem? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    return ImportProblem(row: j.integer('row'), reason: j.str('reason') ?? 'Not applied');
  }
}

/// The answer of `import_item_map`.
class ImportReport {
  const ImportReport({
    this.total = 0,
    this.created = 0,
    this.updated = 0,
    this.unchanged = 0,
    this.unmatchedCount = 0,
    this.conflictCount = 0,
    this.unmatched = const [],
    this.conflicts = const [],
  });

  final int total;
  final int created;
  final int updated;
  final int unchanged;
  final int unmatchedCount;
  final int conflictCount;
  final List<ImportProblem> unmatched;
  final List<ImportProblem> conflicts;

  int get matched => created + updated + unchanged;
  int get problems => unmatchedCount + conflictCount;

  static ImportReport? tryParse(Object? raw) {
    if (raw is! Map || integrationErrorCode(raw) != null) return null;
    final j = Map<String, dynamic>.from(raw);
    return ImportReport(
      total: j.integer('total'),
      created: j.integer('created'),
      updated: j.integer('updated'),
      unchanged: j.integer('unchanged'),
      unmatchedCount: j.integer('unmatched_count'),
      conflictCount: j.integer('conflict_count'),
      unmatched: [for (final r in j.mapList('unmatched')) ?ImportProblem.tryParse(r)],
      conflicts: [for (final r in j.mapList('conflicts')) ?ImportProblem.tryParse(r)],
    );
  }
}

/// What the person typed in the connection form.
class IntegrationDraft {
  const IntegrationDraft({
    this.id,
    required this.provider,
    required this.name,
    this.baseUrl,
    this.masterMenuPrice = 'ez_menu',
    this.masterStock = 'none',
    this.pushOrders = true,
    this.pushPayments = true,
    this.pushInvoices = false,
    this.pushCancellations = true,
    this.stockAutoSoldOut = true,
    this.stockAutoRestock = true,
  });

  /// Null for a new connection.
  final String? id;
  final String provider;
  final String name;
  final String? baseUrl;
  final String masterMenuPrice;
  final String masterStock;
  final bool pushOrders;
  final bool pushPayments;
  final bool pushInvoices;
  final bool pushCancellations;
  final bool stockAutoSoldOut;
  final bool stockAutoRestock;

  factory IntegrationDraft.from(Integration c) => IntegrationDraft(
        id: c.id,
        provider: c.provider,
        name: c.name,
        baseUrl: c.baseUrl,
        masterMenuPrice: c.masterMenuPrice,
        masterStock: c.masterStock,
        pushOrders: c.pushOrders,
        pushPayments: c.pushPayments,
        pushInvoices: c.pushInvoices,
        pushCancellations: c.pushCancellations,
        stockAutoSoldOut: c.stockAutoSoldOut,
        stockAutoRestock: c.stockAutoRestock,
      );

  IntegrationDraft copyWith({
    String? name,
    String? baseUrl,
    bool clearBaseUrl = false,
    String? masterMenuPrice,
    String? masterStock,
    bool? pushOrders,
    bool? pushPayments,
    bool? pushInvoices,
    bool? pushCancellations,
    bool? stockAutoSoldOut,
    bool? stockAutoRestock,
  }) {
    return IntegrationDraft(
      id: id,
      provider: provider,
      name: name ?? this.name,
      baseUrl: clearBaseUrl ? null : (baseUrl ?? this.baseUrl),
      masterMenuPrice: masterMenuPrice ?? this.masterMenuPrice,
      masterStock: masterStock ?? this.masterStock,
      pushOrders: pushOrders ?? this.pushOrders,
      pushPayments: pushPayments ?? this.pushPayments,
      pushInvoices: pushInvoices ?? this.pushInvoices,
      pushCancellations: pushCancellations ?? this.pushCancellations,
      stockAutoSoldOut: stockAutoSoldOut ?? this.stockAutoSoldOut,
      stockAutoRestock: stockAutoRestock ?? this.stockAutoRestock,
    );
  }

  /// The parameters of `save_integration`.
  Map<String, dynamic> rpcParams(String businessId) {
    final url = baseUrl?.trim() ?? '';
    return {
      'p_business_id': businessId,
      'p_connection_id': id,
      'p_provider': provider,
      'p_name': name.trim(),
      'p_base_url': url.isEmpty ? null : url,
      'p_master_menu_price': masterMenuPrice,
      'p_master_stock': masterStock,
      'p_push_orders': pushOrders,
      'p_push_payments': pushPayments,
      'p_push_invoices': pushInvoices,
      'p_push_cancellations': pushCancellations,
      'p_stock_auto_sold_out': stockAutoSoldOut,
      'p_stock_auto_restock': stockAutoRestock,
    };
  }
}
