import '../../core/logic/localized.dart';
import '../../core/utils/json_utils.dart';

/// Parses every row and drops the ones that do not parse.
List<T> parseEach<T>(List<Map<String, dynamic>> rows, T? Function(Object?) parse) {
  final out = <T>[];
  for (final row in rows) {
    final value = parse(row);
    if (value != null) out.add(value);
  }
  return out;
}

/// A kitchen station as the printer screens list it.
class PrinterStation {
  const PrinterStation({
    required this.id,
    this.nameEn,
    this.nameBn,
    this.color,
    this.isActive = true,
  });

  final String id;
  final String? nameEn;
  final String? nameBn;
  final String? color;
  final bool isActive;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Station');

  static PrinterStation? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    if (id == null) return null;
    return PrinterStation(
      id: id,
      nameEn: j.str('name_en'),
      nameBn: j.str('name_bn'),
      color: j.str('color'),
      isActive: j.boolean('is_active', fallback: true),
    );
  }
}

/// One printer of a branch (a row of `printers` as `list_printers` returns it).
class Printer {
  const Printer({
    required this.id,
    required this.branchId,
    required this.name,
    required this.kind,
    required this.connection,
    this.host,
    this.port = 9100,
    this.btAddress,
    this.paperWidthMm = 80,
    this.renderMode = 'image',
    this.copies = 1,
    this.cutPaper = true,
    this.openDrawer = false,
    this.stationId,
    this.stationNameEn,
    this.stationNameBn,
    this.autoEvents = const <String>[],
    this.isActive = true,
    this.lastStatus = 'unknown',
    this.lastCheckedAt,
    this.lastError,
    this.waitingJobs = 0,
    this.failedJobs = 0,
  });

  final String id;
  final String branchId;
  final String name;

  /// receipt, kitchen, bar or label.
  final String kind;

  /// network, bluetooth, usb or browser.
  final String connection;
  final String? host;
  final int port;
  final String? btAddress;
  final int paperWidthMm;

  /// image (picture, prints Bangla) or text (fast, English only).
  final String renderMode;
  final int copies;
  final bool cutPaper;
  final bool openDrawer;
  final String? stationId;
  final String? stationNameEn;
  final String? stationNameBn;
  final List<String> autoEvents;
  final bool isActive;

  /// unknown, ok or failed.
  final String lastStatus;
  final DateTime? lastCheckedAt;
  final String? lastError;
  final int waitingJobs;
  final int failedJobs;

  bool get isImageMode => renderMode != 'text';

  String? get stationName {
    if (stationId == null) return null;
    return dashboardName(stationNameEn, stationNameBn, fallback: 'Station');
  }

  static Printer? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    if (id == null) return null;
    return Printer(
      id: id,
      branchId: j.requireStr('branch_id'),
      name: j.str('name') ?? 'Printer',
      kind: j.str('kind') ?? 'kitchen',
      connection: j.str('connection') ?? 'network',
      host: j.str('host'),
      port: j.integer('port', fallback: 9100),
      btAddress: j.str('bt_address'),
      paperWidthMm: j.integer('paper_width_mm', fallback: 80),
      renderMode: j.str('render_mode') ?? 'image',
      copies: j.integer('copies', fallback: 1),
      cutPaper: j.boolean('cut_paper', fallback: true),
      openDrawer: j.boolean('open_drawer'),
      stationId: j.str('station_id'),
      stationNameEn: j.str('station_name_en'),
      stationNameBn: j.str('station_name_bn'),
      autoEvents: j.stringList('auto_events'),
      isActive: j.boolean('is_active', fallback: true),
      lastStatus: j.str('last_status') ?? 'unknown',
      lastCheckedAt: j.date('last_checked_at'),
      lastError: j.str('last_error'),
      waitingJobs: j.integer('waiting_jobs'),
      failedJobs: j.integer('failed_jobs'),
    );
  }
}

/// What the printers screen reads: the printers, the stations to pick from and
/// whether the person may change them.
class PrintersView {
  const PrintersView({
    this.printers = const <Printer>[],
    this.stations = const <PrinterStation>[],
    this.canManage = false,
  });

  final List<Printer> printers;
  final List<PrinterStation> stations;
  final bool canManage;

  static PrintersView? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    if (j['error'] != null) return null;
    return PrintersView(
      printers: parseEach(j.mapList('printers'), Printer.tryParse),
      stations: parseEach(j.mapList('stations'), PrinterStation.tryParse),
      canManage: j.boolean('can_manage'),
    );
  }
}

/// One entry of the print queue.
class PrintJob {
  const PrintJob({
    required this.id,
    required this.printerId,
    required this.kind,
    required this.status,
    this.printerName,
    this.printerKind,
    this.printerConnection,
    this.orderId,
    this.orderNo,
    this.tableName,
    this.orderType,
    this.autoEvent,
    this.attempts = 0,
    this.maxAttempts = 3,
    this.lastError,
    this.nextAttemptAt,
    this.createdAt,
    this.printedAt,
    this.requestedByName,
    this.lineCount,
    this.stationName,
  });

  final String id;
  final String printerId;

  /// kitchen_ticket, receipt or test.
  final String kind;

  /// pending, printing, done, failed or cancelled.
  final String status;
  final String? printerName;
  final String? printerKind;
  final String? printerConnection;
  final String? orderId;
  final String? orderNo;
  final String? tableName;
  final String? orderType;

  /// The event that queued it (accepted, ready, completed, payment), null for a manual print.
  final String? autoEvent;
  final int attempts;
  final int maxAttempts;
  final String? lastError;
  final DateTime? nextAttemptAt;
  final DateTime? createdAt;
  final DateTime? printedAt;
  final String? requestedByName;
  final int? lineCount;
  final String? stationName;

  bool get canRetry => status == 'failed' || status == 'cancelled';
  bool get canCancel => status == 'pending' || status == 'printing';

  static PrintJob? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    if (id == null) return null;
    return PrintJob(
      id: id,
      printerId: j.requireStr('printer_id'),
      kind: j.str('kind') ?? 'kitchen_ticket',
      status: j.str('status') ?? 'pending',
      printerName: j.str('printer_name'),
      printerKind: j.str('printer_kind'),
      printerConnection: j.str('printer_connection'),
      orderId: j.str('order_id'),
      orderNo: j.str('order_no'),
      tableName: j.str('table_name'),
      orderType: j.str('order_type'),
      autoEvent: j.str('auto_event'),
      attempts: j.integer('attempts'),
      maxAttempts: j.integer('max_attempts', fallback: 3),
      lastError: j.str('last_error'),
      nextAttemptAt: j.date('next_attempt_at'),
      createdAt: j.date('created_at'),
      printedAt: j.date('printed_at'),
      requestedByName: j.str('requested_by_name'),
      lineCount: j.intOrNull('line_count'),
      stationName: j.str('station_name'),
    );
  }
}

/// The queue screen's data: recent jobs and how many there are per status.
class PrintJobsView {
  const PrintJobsView({this.jobs = const <PrintJob>[], this.counts = const <String, int>{}});

  final List<PrintJob> jobs;
  final Map<String, int> counts;

  int count(String status) => counts[status] ?? 0;

  static PrintJobsView? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    if (j['error'] != null) return null;
    final counts = <String, int>{};
    final rawCounts = j.jsonMap('counts');
    for (final key in rawCounts.keys) {
      counts[key] = rawCounts.integer(key);
    }
    return PrintJobsView(
      jobs: parseEach(j.mapList('jobs'), PrintJob.tryParse),
      counts: counts,
    );
  }
}

/// A job a device has taken to print: the queue entry, the snapshot to draw
/// and the printer to send it to.
class ClaimedJob {
  const ClaimedJob({required this.job, required this.printer, this.payload = const <String, dynamic>{}});

  final PrintJob job;
  final Printer printer;
  final Map<String, dynamic> payload;

  String get id => job.id;
  String get kind => job.kind;

  static ClaimedJob? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final job = PrintJob.tryParse(j);
    final printer = Printer.tryParse(j['printer']);
    if (job == null || printer == null) return null;
    return ClaimedJob(job: job, printer: printer, payload: j.jsonMap('payload'));
  }

  static List<ClaimedJob> parseAll(Object? raw) {
    if (raw is! Map) return const <ClaimedJob>[];
    final j = Map<String, dynamic>.from(raw);
    return parseEach(j.mapList('jobs'), ClaimedJob.tryParse);
  }
}
