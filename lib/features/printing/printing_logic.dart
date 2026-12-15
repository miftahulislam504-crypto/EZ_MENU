import 'printing_models.dart';

/// Rules, wording and checks for printers and print jobs. Pure Dart: the
/// screens only draw what these functions return.

/// Thrown when a job cannot be sent to a printer. [message] is written for
/// the person who runs the restaurant.
class PrintTransportException implements Exception {
  const PrintTransportException(this.message);

  final String message;

  @override
  String toString() => message;
}

const List<String> printerKinds = ['receipt', 'kitchen', 'bar', 'label'];
const List<String> printerConnections = ['network', 'bluetooth', 'usb', 'browser'];
const List<String> printAutoEvents = ['accepted', 'ready', 'completed', 'payment'];
const List<String> printJobStatuses = ['pending', 'printing', 'done', 'failed', 'cancelled'];

// ---- wording ---------------------------------------------------------------------------------

String printerKindLabel(String kind) {
  switch (kind) {
    case 'receipt':
      return 'Receipt printer';
    case 'kitchen':
      return 'Kitchen printer';
    case 'bar':
      return 'Bar printer';
    case 'label':
      return 'Label printer';
  }
  return 'Printer';
}

String printerKindHint(String kind) {
  switch (kind) {
    case 'receipt':
      return 'Prints guest receipts at the counter.';
    case 'kitchen':
      return 'Prints order tickets for the cooks.';
    case 'bar':
      return 'Prints drink tickets for the bar.';
    case 'label':
      return 'Prints small tickets to stick on packed food.';
  }
  return '';
}

String connectionLabel(String connection) {
  switch (connection) {
    case 'network':
      return 'Network (Wi-Fi or cable)';
    case 'bluetooth':
      return 'Bluetooth';
    case 'usb':
      return 'USB cable';
    case 'browser':
      return 'Browser print dialog';
  }
  return connection;
}

String connectionShortLabel(String connection) {
  switch (connection) {
    case 'network':
      return 'Network';
    case 'bluetooth':
      return 'Bluetooth';
    case 'usb':
      return 'USB';
    case 'browser':
      return 'Browser';
  }
  return connection;
}

/// True for the one connection this version of the app can send to.
bool connectionSendsFromApp(String connection) => connection == 'network';

/// What the person needs to know about a connection, shown where it is chosen.
String connectionNote(String connection) {
  switch (connection) {
    case 'network':
      return 'The Android, iOS or desktop app must be open on a device in the same network as the printer. A web browser cannot send to a network printer.';
    case 'bluetooth':
      return 'Bluetooth printers can be saved, but this version of the app cannot send to them yet. It needs a device plugin that is not included, so jobs for this printer stay waiting.';
    case 'usb':
      return 'USB printers can be saved, but this version of the app cannot send to them yet. It needs a device plugin that is not included, so jobs for this printer stay waiting.';
    case 'browser':
      return 'Prints through the print dialog of the browser or the device. Nothing is queued, so there is no automatic printing.';
  }
  return '';
}

String printEventLabel(String event) {
  switch (event) {
    case 'accepted':
      return 'Order accepted';
    case 'ready':
      return 'Order ready';
    case 'completed':
      return 'Order completed';
    case 'payment':
      return 'Payment received';
    case 'manual':
      return 'Reprint';
  }
  return event;
}

String printEventHint(String event) {
  switch (event) {
    case 'accepted':
      return 'Prints when staff accept a new order.';
    case 'ready':
      return 'Prints when the kitchen marks the order ready.';
    case 'completed':
      return 'Prints when the order is completed.';
    case 'payment':
      return 'Prints when a payment is recorded.';
  }
  return '';
}

/// Events a printer of [kind] can print by itself. A receipt printer has
/// nothing to print when an order is only accepted or ready.
List<String> eventsForKind(String kind) =>
    kind == 'receipt' ? const ['completed', 'payment'] : printAutoEvents;

String jobStatusLabel(String status) {
  switch (status) {
    case 'pending':
      return 'Waiting';
    case 'printing':
      return 'Printing';
    case 'done':
      return 'Printed';
    case 'failed':
      return 'Failed';
    case 'cancelled':
      return 'Cancelled';
  }
  return status;
}

/// neutral, info, success, warning or danger (the screens map it to a PillTone).
String jobStatusTone(String status) {
  switch (status) {
    case 'pending':
      return 'warning';
    case 'printing':
      return 'info';
    case 'done':
      return 'success';
    case 'failed':
      return 'danger';
  }
  return 'neutral';
}

String jobKindLabel(String kind) {
  switch (kind) {
    case 'kitchen_ticket':
      return 'Kitchen ticket';
    case 'receipt':
      return 'Receipt';
    case 'test':
      return 'Test page';
  }
  return kind;
}

String jobTitle(PrintJob job) {
  if (job.kind == 'test') return 'Test page';
  final no = job.orderNo;
  final what = jobKindLabel(job.kind);
  return no == null ? what : '$what for order $no';
}

String jobSubtitle(PrintJob job) {
  final parts = <String>[
    if (job.printerName != null) job.printerName!,
    if (job.stationName != null) 'Station ${job.stationName}',
    if (job.autoEvent != null) 'when ${_eventPhrase(job.autoEvent!)}' else if (job.kind != 'test') 'sent by hand',
  ];
  return parts.join(', ');
}

String _eventPhrase(String event) {
  switch (event) {
    case 'accepted':
      return 'the order was accepted';
    case 'ready':
      return 'the order was ready';
    case 'completed':
      return 'the order was completed';
    case 'payment':
      return 'a payment was recorded';
  }
  return event;
}

/// How long ago [then] was, in words. [now] is passed in so tests are stable.
String agoText(DateTime then, DateTime now) {
  final diff = now.difference(then);
  if (diff.isNegative || diff.inSeconds < 45) return 'just now';
  if (diff.inMinutes < 60) {
    final m = diff.inMinutes < 1 ? 1 : diff.inMinutes;
    return m == 1 ? '1 minute ago' : '$m minutes ago';
  }
  if (diff.inHours < 24) {
    final h = diff.inHours;
    return h == 1 ? '1 hour ago' : '$h hours ago';
  }
  final d = diff.inDays;
  return d == 1 ? 'yesterday' : '$d days ago';
}

/// A short line about where a job stands: when it was printed, when the next
/// try is, or why it failed.
String jobProgressText(PrintJob job, DateTime now) {
  switch (job.status) {
    case 'done':
      final at = job.printedAt;
      return at == null ? 'Printed' : 'Printed ${agoText(at, now)}';
    case 'failed':
      final why = job.lastError;
      final tries = 'after ${job.attempts} ${job.attempts == 1 ? 'try' : 'tries'}';
      return why == null ? 'Failed $tries' : 'Failed $tries. ${_sentence(why)}';
    case 'cancelled':
      return 'Cancelled';
    case 'printing':
      return 'Sent to the printer, attempt ${job.attempts} of ${job.maxAttempts}';
    default:
      final next = job.nextAttemptAt;
      if (job.attempts > 0) {
        final retry = next != null && next.isAfter(now)
            ? 'next try in ${_secondsText(next.difference(now))}'
            : 'waiting for a device to print it';
        final why = job.lastError == null ? '' : ' ${_sentence(job.lastError!)}';
        return 'Attempt ${job.attempts} of ${job.maxAttempts} did not work, $retry.$why';
      }
      return 'Waiting for a device to print it';
  }
}

/// [text] with one full stop at the end.
String _sentence(String text) {
  final t = text.trim();
  if (t.isEmpty || t.endsWith('.') || t.endsWith('?')) return t;
  return '$t.';
}

String _secondsText(Duration d) {
  final s = d.inSeconds < 1 ? 1 : d.inSeconds;
  if (s < 90) return '$s seconds';
  return '${(s / 60).round()} minutes';
}

/// The label and tone of the pill on a printer row.
({String label, String tone}) printerStatus(Printer p) {
  if (!p.isActive) return (label: 'Off', tone: 'neutral');
  if (p.connection == 'browser') return (label: 'Browser', tone: 'neutral');
  if (!connectionSendsFromApp(p.connection)) {
    return (label: 'Needs the device app', tone: 'warning');
  }
  switch (p.lastStatus) {
    case 'ok':
      return (label: 'Ready', tone: 'success');
    case 'failed':
      return (label: 'Not reachable', tone: 'danger');
  }
  return (label: 'Not checked yet', tone: 'neutral');
}

/// One line about a printer for its row: where it prints and how it is reached.
String printerSummary(Printer p) {
  final where = switch (p.connection) {
    'network' => '${p.host ?? 'No address'}:${p.port}',
    'bluetooth' => p.btAddress ?? 'No address',
    _ => connectionShortLabel(p.connection),
  };
  final parts = <String>[
    printerKindLabel(p.kind),
    where,
    '${p.paperWidthMm} mm',
    if (p.stationName != null) 'Station ${p.stationName}',
  ];
  return parts.join(', ');
}

/// What the last check of a printer found, for its detail line.
String? printerCheckText(Printer p, DateTime now) {
  final at = p.lastCheckedAt;
  if (at == null) return null;
  if (p.lastStatus == 'ok') return 'Answered ${agoText(at, now)}';
  if (p.lastStatus == 'failed') {
    final why = p.lastError;
    return why == null ? 'Did not answer ${agoText(at, now)}' : 'Did not answer ${agoText(at, now)}. ${_sentence(why)}';
  }
  return null;
}

// ---- checks that mirror the database ----------------------------------------------------------

final RegExp _hostPattern = RegExp(
  r'^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$',
);
final RegExp _ipv4Pattern = RegExp(
  r'^((25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$',
);
final RegExp _digitsAndDots = RegExp(r'^[0-9.]+$');
final RegExp _btPattern = RegExp(r'^([0-9A-F]{2}:){5}[0-9A-F]{2}$');

/// A host name or an IPv4 address, no scheme and no port.
bool isValidPrinterHost(String? host) {
  if (host == null || host.isEmpty || host.length > 253) return false;
  if (!_hostPattern.hasMatch(host)) return false;
  if (_digitsAndDots.hasMatch(host)) return _ipv4Pattern.hasMatch(host);
  return true;
}

/// A Bluetooth address such as `00:11:22:AA:BB:CC` (capital letters).
bool isValidBluetoothAddress(String? address) => address != null && _btPattern.hasMatch(address);

/// Adds colons to a bare 12 digit address and uses capital letters.
String normalizeBluetoothAddress(String input) {
  final cleaned = input.trim().toUpperCase().replaceAll('-', ':');
  if (RegExp(r'^[0-9A-F]{12}$').hasMatch(cleaned)) {
    return [for (var i = 0; i < 12; i += 2) cleaned.substring(i, i + 2)].join(':');
  }
  return cleaned;
}

/// What the person typed in the printer form.
class PrinterDraft {
  const PrinterDraft({
    this.id,
    this.name = '',
    this.kind = 'kitchen',
    this.connection = 'network',
    this.host = '',
    this.port = '9100',
    this.btAddress = '',
    this.paperWidthMm = 80,
    this.renderMode = 'image',
    this.copies = 1,
    this.cutPaper = true,
    this.openDrawer = false,
    this.stationId,
    this.autoEvents = const <String>[],
    this.isActive = true,
  });

  factory PrinterDraft.from(Printer p) => PrinterDraft(
        id: p.id,
        name: p.name,
        kind: p.kind,
        connection: p.connection,
        host: p.host ?? '',
        port: '${p.port}',
        btAddress: p.btAddress ?? '',
        paperWidthMm: p.paperWidthMm,
        renderMode: p.renderMode,
        copies: p.copies,
        cutPaper: p.cutPaper,
        openDrawer: p.openDrawer,
        stationId: p.stationId,
        autoEvents: p.autoEvents,
        isActive: p.isActive,
      );

  final String? id;
  final String name;
  final String kind;
  final String connection;
  final String host;
  final String port;
  final String btAddress;
  final int paperWidthMm;
  final String renderMode;
  final int copies;
  final bool cutPaper;
  final bool openDrawer;
  final String? stationId;
  final List<String> autoEvents;
  final bool isActive;

  bool get isNew => id == null;

  PrinterDraft copyWith({
    String? name,
    String? kind,
    String? connection,
    String? host,
    String? port,
    String? btAddress,
    int? paperWidthMm,
    String? renderMode,
    int? copies,
    bool? cutPaper,
    bool? openDrawer,
    Object? stationId = _keep,
    List<String>? autoEvents,
    bool? isActive,
  }) {
    return PrinterDraft(
      id: id,
      name: name ?? this.name,
      kind: kind ?? this.kind,
      connection: connection ?? this.connection,
      host: host ?? this.host,
      port: port ?? this.port,
      btAddress: btAddress ?? this.btAddress,
      paperWidthMm: paperWidthMm ?? this.paperWidthMm,
      renderMode: renderMode ?? this.renderMode,
      copies: copies ?? this.copies,
      cutPaper: cutPaper ?? this.cutPaper,
      openDrawer: openDrawer ?? this.openDrawer,
      stationId: identical(stationId, _keep) ? this.stationId : stationId as String?,
      autoEvents: autoEvents ?? this.autoEvents,
      isActive: isActive ?? this.isActive,
    );
  }

  static const Object _keep = Object();

  int? get portNumber => int.tryParse(port.trim());

  /// The events that stay after the kind and the connection are applied.
  List<String> get effectiveEvents {
    if (connection == 'browser') return const <String>[];
    final allowed = eventsForKind(kind);
    return [for (final e in printAutoEvents) if (autoEvents.contains(e) && allowed.contains(e)) e];
  }

  /// Problems by field (`name`, `host`, `port`, `bt_address`, `copies`, `station`). Empty means it can be saved.
  Map<String, String> validate() {
    final problems = <String, String>{};
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      problems['name'] = 'Give the printer a name, such as Kitchen counter.';
    } else if (trimmed.length > 60) {
      problems['name'] = 'Use 60 characters or fewer.';
    }
    if (connection == 'network') {
      final h = host.trim();
      if (h.isEmpty) {
        problems['host'] = 'Enter the printer address, such as 192.168.1.50.';
      } else if (h.contains('://') || h.contains('/') || h.contains(':') || h.contains(' ')) {
        problems['host'] = 'Enter only the address, without http:// and without the port.';
      } else if (!isValidPrinterHost(h)) {
        problems['host'] = 'This is not a valid address. Use a name such as kitchen-printer or numbers such as 192.168.1.50.';
      }
      final n = portNumber;
      if (n == null || n < 1 || n > 65535) {
        problems['port'] = 'The port is a number from 1 to 65535. Most printers use 9100.';
      }
    }
    if (connection == 'bluetooth') {
      if (!isValidBluetoothAddress(normalizeBluetoothAddress(btAddress))) {
        problems['bt_address'] = 'Enter the Bluetooth address as six pairs, such as 00:11:22:AA:BB:CC.';
      }
    }
    if (copies < 1 || copies > 5) problems['copies'] = 'Copies are from 1 to 5.';
    if (kind == 'receipt' && stationId != null) {
      problems['station'] = 'A receipt printer does not belong to a station.';
    }
    return problems;
  }

  /// The parameters of `save_printer`, with what does not apply to the chosen
  /// connection and kind left out.
  Map<String, dynamic> rpcParams(String branchId) {
    final network = connection == 'network';
    return {
      'p_branch_id': branchId,
      'p_id': id,
      'p_name': name.trim(),
      'p_kind': kind,
      'p_connection': connection,
      'p_host': network ? host.trim() : null,
      'p_port': network ? (portNumber ?? 9100) : 9100,
      'p_bt_address': connection == 'bluetooth' ? normalizeBluetoothAddress(btAddress) : null,
      'p_paper_width_mm': paperWidthMm,
      'p_render_mode': renderMode,
      'p_copies': copies,
      'p_cut_paper': cutPaper,
      'p_open_drawer': openDrawer,
      'p_station_id': kind == 'receipt' ? null : stationId,
      'p_auto_events': effectiveEvents,
      'p_is_active': isActive,
    };
  }
}

// ---- errors ----------------------------------------------------------------------------------

/// One sentence for the queue and the printer row, at most 280 characters.
String describePrintError(Object error) {
  var text = error is PrintTransportException ? error.message : error.toString();
  for (final prefix in const ['Exception: ', 'Bad state: ', 'Error: ']) {
    if (text.startsWith(prefix)) text = text.substring(prefix.length);
  }
  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.isEmpty) return 'The print failed for an unknown reason.';
  if (text.length > 280) return '${text.substring(0, 277)}...';
  return text;
}

/// Said wherever a network printer is chosen or tested in a web browser.
const String browserCannotSendMessage =
    'A web browser cannot send to a network printer. Open the Android, iOS or desktop app on a device in the same network as the printer, or print through the browser print dialog.';

/// Plain words for a socket failure. [errno] is the operating system error
/// number when there is one (the numbers differ between Linux, macOS and
/// Windows, so the common ones of each are listed); [message] is its text.
String describeSocketFailure({
  required String host,
  required int port,
  int? errno,
  String message = '',
  bool timedOut = false,
}) {
  final where = '$host:$port';
  final text = message.toLowerCase();
  if (timedOut || text.contains('timed out') || errno == 110 || errno == 60 || errno == 10060) {
    return 'The printer at $where did not answer. Check that it is on and on the same network as this device, and that the address is right.';
  }
  if (errno == 111 || errno == 61 || errno == 10061 || text.contains('refused')) {
    return 'The printer at $where refused the connection. Check the port (most printers use 9100) and that no other device is holding the printer.';
  }
  if (text.contains('failed host lookup') || text.contains('nodename nor servname') || errno == 11001 || errno == 7) {
    return 'The address $host was not found. Check the spelling, or use the numbers, such as 192.168.1.50.';
  }
  if (errno == 101 || errno == 113 || errno == 51 || errno == 65 || errno == 10051 || errno == 10065 ||
      text.contains('unreachable') || text.contains('no route')) {
    return 'This device cannot reach $where. Make sure it is on the same network as the printer.';
  }
  if (errno == 32 || errno == 104 || errno == 54 || errno == 10054 || errno == 10053 ||
      text.contains('broken pipe') || text.contains('reset by peer') || text.contains('connection reset')) {
    return 'The printer closed the connection while printing. Check the paper and the cover, then try again.';
  }
  final detail = message.trim();
  return detail.isEmpty
      ? 'Could not send to the printer at $where.'
      : 'Could not send to the printer at $where. $detail';
}
