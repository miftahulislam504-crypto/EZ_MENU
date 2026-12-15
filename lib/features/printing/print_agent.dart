import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/utils/json_utils.dart';
import '../orders/orders_repository.dart';
import '../receipt/receipt_doc.dart';
import 'print_agent_logic.dart';
import 'printer_transport.dart';
import 'printing_logic.dart';
import 'printing_models.dart';
import 'printing_repository.dart';
import 'receipt_lines.dart';
import 'ticket_bytes.dart';
import 'ticket_layout.dart';
import 'ticket_render.dart';

/// The print agent of this device: while the app is open and the switch "This
/// device prints for this branch" is on, it takes waiting jobs of the branch
/// every few seconds, draws them, sends them to the network printer and
/// reports the result. The rules live in `print_agent_logic.dart`; this file
/// connects them to Supabase, the receipt data, the picture renderer and the
/// network sender.
///
/// A browser cannot open a connection to a printer, so on the web the agent is
/// not available and the switch is not offered.

/// False in a browser.
bool get printAgentSupported => !kIsWeb;

/// What the screens say about this device.
const String printAgentWebNote =
    'A web browser cannot send to a printer. To print automatically, open EZ Menu in the Android, iOS or desktop app on a device in the same network as the printer and turn this switch on there. In the browser you can still print from the print dialog.';

const String printAgentDeviceNote =
    'This device sends waiting jobs to network printers while the app is open. Leave the app open on one device at the counter. USB and Bluetooth printers are not sent to by this version.';

// ---- the switch of this device ----------------------------------------------------------------

const String _prefsKey = 'print_agent_branches';

/// Branches this device prints for. Kept on the device only.
class PrintSwitchState {
  const PrintSwitchState({this.loaded = false, this.branchIds = const <String>{}});

  /// False until the saved choice has been read.
  final bool loaded;
  final Set<String> branchIds;

  bool isOn(String? branchId) => branchId != null && branchIds.contains(branchId);
}

class PrintSwitchController extends Notifier<PrintSwitchState> {
  @override
  PrintSwitchState build() {
    _load();
    return const PrintSwitchState();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_prefsKey) ?? const <String>[];
      state = PrintSwitchState(loaded: true, branchIds: saved.toSet());
    } catch (_) {
      state = const PrintSwitchState(loaded: true);
    }
  }

  /// Turns the switch of [branchId] on or off and remembers it.
  Future<void> setOn(String branchId, bool on) async {
    final next = <String>{...state.branchIds};
    if (on) {
      next.add(branchId);
    } else {
      next.remove(branchId);
    }
    state = PrintSwitchState(loaded: true, branchIds: next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsKey, next.toList());
    } catch (_) {
      // The switch still works until the app closes.
    }
  }
}

final printSwitchProvider =
    NotifierProvider<PrintSwitchController, PrintSwitchState>(PrintSwitchController.new);

/// Whether the agent should run, and for which branch.
final printAgentGateProvider = Provider<({bool run, String? branchId})>((ref) {
  if (!printAgentSupported) return (run: false, branchId: null);
  final branch = ref.watch(selectedBranchProvider);
  final saved = ref.watch(printSwitchProvider);
  final access = ref.watch(accessProfileProvider);
  final allowed = access.hasAny(const [Perm.kitchenOperate, Perm.ordersOperate, Perm.operationsManage]);
  final on = branch != null && saved.loaded && saved.isOn(branch.id) && allowed;
  return (run: on, branchId: on ? branch.id : null);
});

// ---- the agent --------------------------------------------------------------------------------

class PrintAgentController extends Notifier<PrintAgentStatus> {
  PrintAgentCore? _core;
  bool _alive = true;

  @override
  PrintAgentStatus build() {
    _alive = true;
    final core = PrintAgentCore(
      claim: (branchId, limit, connections) =>
          ref.read(printingRepositoryProvider).claim(branchId, limit, connections),
      render: _render,
      send: _send,
      report: (jobId, ok, error) => ref.read(printingRepositoryProvider).complete(jobId, ok, error),
      onStatus: (status) {
        if (_alive) state = status;
      },
    );
    _core = core;
    ref.onDispose(() {
      _alive = false;
      core.stop();
    });
    ref.listen(printAgentGateProvider, (_, gate) => _apply(gate));
    Future.microtask(() {
      if (_alive) _apply(ref.read(printAgentGateProvider));
    });
    return const PrintAgentStatus();
  }

  void _apply(({bool run, String? branchId}) gate) {
    final core = _core;
    if (core == null) return;
    final branchId = gate.branchId;
    if (gate.run && branchId != null) {
      core.start(branchId);
    } else if (core.isRunning) {
      core.stop();
    }
  }

  /// Takes the waiting jobs now instead of waiting for the next poll.
  Future<void> pollNow() async {
    final core = _core;
    if (core == null || !core.isRunning) return;
    await core.runCycle();
  }

  /// Turns a claimed job into the bytes the printer receives.
  Future<Uint8List> _render(ClaimedJob job) async {
    final printer = job.printer;
    final List<TicketLine> lines;
    if (job.kind == 'receipt') {
      final orderId = job.payload.str('order_id') ?? job.job.orderId;
      if (orderId == null) throw const PrintTransportException('This receipt job has no order.');
      final view = await ref.read(ordersRepositoryProvider).view(orderId);
      if (view == null) throw const PrintTransportException('The order of this receipt could not be loaded.');
      lines = receiptDocLines(ReceiptDoc.build(view));
    } else {
      lines = jobTicketLines(
        job.kind,
        job.payload,
        paperWidthMm: printer.paperWidthMm,
        bangla: printer.isImageMode,
      );
    }
    if (lines.isEmpty) throw const PrintTransportException('There is nothing to print for this job.');
    if (!printer.isImageMode) return buildTextJobBytes(lines, printer);
    final bitmap = await renderTicketBitmap(lines, paperWidthMm: printer.paperWidthMm);
    return buildImageJobBytes(bitmap, printer);
  }

  Future<void> _send(Printer printer, Uint8List bytes) async {
    if (printer.connection != 'network') {
      throw PrintTransportException(
        'This version of the app cannot send to ${connectionShortLabel(printer.connection)} printers.',
      );
    }
    await sendToNetworkPrinter(host: printer.host ?? '', port: printer.port, bytes: bytes);
  }
}

/// The agent of this device. Watch [printAgentRunnerProvider] once from the
/// app shell so it keeps running while the app is open.
final printAgentProvider =
    NotifierProvider<PrintAgentController, PrintAgentStatus>(PrintAgentController.new);

/// Starts the agent and keeps it alive. True while it is polling.
final printAgentRunnerProvider = Provider<bool>((ref) {
  return ref.watch(printAgentProvider.select((status) => status.running));
});

// ---- checking a printer from this device ------------------------------------------------------

/// Opens a connection from this device to a network printer and says what
/// happened. When [printerId] is given the result is also saved on the printer.
/// Never throws.
Future<({bool ok, String message})> checkPrinterFromThisDevice(
  WidgetRef ref, {
  required String host,
  required int port,
  String? printerId,
}) async {
  if (!printAgentSupported) return (ok: false, message: browserCannotSendMessage);
  bool ok;
  String message;
  String? error;
  try {
    final took = await checkNetworkPrinter(host: host, port: port);
    ok = true;
    message = 'The printer at $host:$port answered in ${took.inMilliseconds} ms.';
  } catch (e) {
    ok = false;
    error = describePrintError(e);
    message = error;
  }
  if (printerId != null) {
    try {
      await ref.read(printingRepositoryProvider).reportPrinterCheck(printerId, ok, error: error);
    } catch (_) {
      // The check itself worked; the saved status is updated next time.
    }
  }
  return (ok: ok, message: message);
}
