import 'dart:async';
import 'dart:typed_data';

import 'printing_logic.dart';
import 'printing_models.dart';

/// The core of the device that prints for a branch. It claims jobs, draws
/// them, sends them to the printers and tells the server how each one went.
/// Everything it needs from the outside is handed in as a function, so it
/// holds no Flutter, no Supabase and no sockets and can be tested with fakes.
///
/// Rules it keeps:
/// - one job failing never stops the others;
/// - a job id is never sent twice at once, and a job that was printed but could
///   not be reported is not printed again when the server hands it out again;
/// - jobs for one printer go one after the other, printers work side by side;
/// - when the branch changes or the agent stops, jobs not yet started are left
///   alone (the server hands them out again after two minutes);
/// - when the server cannot be reached the polling slows down step by step.

/// Takes up to [limit] waiting jobs of [branchId] whose printers use one of
/// [connections] (`claim_print_jobs`).
typedef ClaimPrintJobs = Future<List<ClaimedJob>> Function(
  String branchId,
  int limit,
  List<String> connections,
);

/// Turns a claimed job into the bytes the printer receives.
typedef RenderPrintJob = Future<Uint8List> Function(ClaimedJob job);

/// Sends [bytes] to [printer] (the network sender on devices).
typedef SendPrintBytes = Future<void> Function(Printer printer, Uint8List bytes);

/// Tells the server the result of a job (`complete_print_job`).
typedef ReportPrintJob = Future<void> Function(String jobId, bool ok, String? error);

/// How the agent behaves. The defaults are the ones the app uses.
class PrintAgentConfig {
  const PrintAgentConfig({
    this.pollInterval = const Duration(seconds: 5),
    this.drainDelay = const Duration(milliseconds: 500),
    this.maxBackoff = const Duration(seconds: 60),
    this.claimLimit = 10,
    this.jobTimeout = const Duration(seconds: 45),
    this.connections = const <String>['network'],
    this.maxUnreported = 100,
    this.maxReportTries = 6,
  });

  /// Time between two polls when the queue is quiet.
  final Duration pollInterval;

  /// Time before the next poll when a full batch came back (more may be waiting).
  final Duration drainDelay;

  /// The longest pause between polls while the server cannot be reached.
  final Duration maxBackoff;

  /// Jobs taken per poll.
  final int claimLimit;

  /// The longest time drawing or sending one job may take.
  final Duration jobTimeout;

  /// Connection kinds this device can send to.
  final List<String> connections;

  /// How many results that could not be reported are remembered.
  final int maxUnreported;

  /// How often a result is offered to the server before it is dropped.
  final int maxReportTries;
}

/// The pause before the next poll after [failures] polls in a row failed:
/// the poll interval doubled for every failure, up to [max].
Duration agentBackoff(int failures, {Duration base = const Duration(seconds: 5), Duration max = const Duration(seconds: 60)}) {
  if (failures <= 0) return base;
  final steps = failures > 10 ? 10 : failures;
  final wanted = base * (1 << steps);
  return wanted > max ? max : wanted;
}

enum AgentJobOutcome {
  /// Sent to the printer and reported as done.
  printed,

  /// Drawing or sending failed; reported as failed.
  failed,

  /// Not touched: already in progress here, or already printed earlier.
  skipped,

  /// Not touched because the agent stopped or the branch changed.
  abandoned,
}

class AgentJobResult {
  const AgentJobResult(this.jobId, this.outcome, {this.error});

  final String jobId;
  final AgentJobOutcome outcome;
  final String? error;

  @override
  String toString() => 'AgentJobResult($jobId, ${outcome.name}${error == null ? '' : ', $error'})';
}

/// What one poll did.
class AgentCycle {
  const AgentCycle({
    this.claimed = 0,
    this.results = const <AgentJobResult>[],
    this.claimError,
    this.nextDelay = const Duration(seconds: 5),
  });

  /// Jobs the server handed out.
  final int claimed;

  /// One result per claimed job, in the order the server listed them.
  final List<AgentJobResult> results;

  /// Set when the jobs could not be fetched.
  final String? claimError;

  /// How long to wait before polling again.
  final Duration nextDelay;

  int count(AgentJobOutcome outcome) => results.where((r) => r.outcome == outcome).length;

  int get printed => count(AgentJobOutcome.printed);
  int get failed => count(AgentJobOutcome.failed);

  AgentJobResult? resultFor(String jobId) {
    for (final r in results) {
      if (r.jobId == jobId) return r;
    }
    return null;
  }
}

/// A snapshot for the screen.
class PrintAgentStatus {
  const PrintAgentStatus({
    this.running = false,
    this.branchId,
    this.working = 0,
    this.printed = 0,
    this.failed = 0,
    this.consecutiveFailures = 0,
    this.lastError,
    this.lastPollAt,
    this.lastPrintedAt,
    this.unreported = 0,
  });

  final bool running;
  final String? branchId;

  /// Jobs being drawn or sent right now.
  final int working;

  /// Jobs printed since the agent was created.
  final int printed;

  /// Jobs that failed since the agent was created.
  final int failed;

  /// Polls in a row that could not reach the server.
  final int consecutiveFailures;
  final String? lastError;
  final DateTime? lastPollAt;
  final DateTime? lastPrintedAt;

  /// Results the server has not heard yet.
  final int unreported;

  bool get offline => consecutiveFailures > 0;
}

/// One sentence for the printers screen about what the agent is doing.
String printAgentStatusText(PrintAgentStatus status, DateTime now) {
  if (!status.running) return 'This device is not printing for this branch.';
  if (status.offline) {
    final reason = status.lastError == null ? '' : ' ${status.lastError}';
    return 'Cannot reach the server, trying again shortly.$reason';
  }
  if (status.working > 0) {
    return status.working == 1 ? 'Printing one job now.' : 'Printing ${status.working} jobs now.';
  }
  final last = status.lastPrintedAt;
  final tail = last == null ? '' : ' Last print ${agoText(last, now)}.';
  return 'Ready. Checking for new jobs every few seconds.$tail';
}

class _PendingReport {
  _PendingReport(this.jobId, this.ok, this.error);

  final String jobId;
  final bool ok;
  final String? error;
  int tries = 0;
}

/// The print agent. Create one, then [start] it for a branch and [stop] it
/// when the switch is turned off, the branch changes or the app closes.
class PrintAgentCore {
  PrintAgentCore({
    required this.claim,
    required this.render,
    required this.send,
    required this.report,
    this.config = const PrintAgentConfig(),
    DateTime Function()? clock,
    this.onStatus,
  }) : _clock = clock ?? DateTime.now;

  final ClaimPrintJobs claim;
  final RenderPrintJob render;
  final SendPrintBytes send;
  final ReportPrintJob report;
  final PrintAgentConfig config;
  final DateTime Function() _clock;

  /// Called after every change of the status.
  final void Function(PrintAgentStatus status)? onStatus;

  String? _branchId;
  int _generation = 0;
  bool _loopOn = false;
  int _loopSeq = 0;
  Future<AgentCycle>? _cycle;
  Completer<void>? _sleeper;
  bool _wakeRequested = false;

  final Set<String> _inFlight = <String>{};
  final List<_PendingReport> _unreported = <_PendingReport>[];

  int _failures = 0;
  int _printed = 0;
  int _failed = 0;
  String? _lastError;
  DateTime? _lastPollAt;
  DateTime? _lastPrintedAt;

  bool get isRunning => _loopOn;
  String? get branchId => _branchId;

  /// The ids of the jobs being drawn or sent right now.
  Set<String> get jobsInFlight => Set<String>.unmodifiable(_inFlight);

  PrintAgentStatus get status => PrintAgentStatus(
        running: _loopOn,
        branchId: _branchId,
        working: _inFlight.length,
        printed: _printed,
        failed: _failed,
        consecutiveFailures: _failures,
        lastError: _lastError,
        lastPollAt: _lastPollAt,
        lastPrintedAt: _lastPrintedAt,
        unreported: _unreported.length,
      );

  void _notify() => onStatus?.call(status);

  /// Sets the branch without starting the polling loop. Whoever calls
  /// [runCycle] by hand (tests, a manual refresh) selects the branch first.
  /// Changing the branch makes a poll that is already running leave the jobs
  /// it has not begun alone.
  void selectBranch(String? branchId) {
    final next = (branchId == null || branchId.isEmpty) ? null : branchId;
    if (_branchId == next) return;
    _generation++;
    _branchId = next;
    _failures = 0;
    _lastError = null;
    _wake();
  }

  /// Starts polling for [branchId]. When the agent already works for another
  /// branch it moves over: jobs of the old branch that have not begun are left
  /// alone.
  void start(String branchId) {
    if (branchId.isEmpty) {
      stop();
      return;
    }
    selectBranch(branchId);
    if (_loopOn) {
      _notify();
      return;
    }
    _wakeRequested = false;
    _loopOn = true;
    final seq = ++_loopSeq;
    _notify();
    unawaited(_loop(seq));
  }

  /// Stops polling. A job being sent finishes and is reported; the rest of the
  /// batch is left alone.
  void stop() {
    _generation++;
    _branchId = null;
    _loopOn = false;
    _loopSeq++;
    _wake();
    _notify();
  }

  Future<void> _loop(int seq) async {
    while (_loopOn && seq == _loopSeq) {
      var delay = config.pollInterval;
      try {
        delay = (await runCycle()).nextDelay;
      } catch (_) {
        delay = agentBackoff(++_failures, base: config.pollInterval, max: config.maxBackoff);
      }
      if (!_loopOn || seq != _loopSeq) break;
      await _sleep(delay);
    }
  }

  Future<void> _sleep(Duration delay) {
    if (_wakeRequested) {
      _wakeRequested = false;
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _sleeper = completer;
    final timer = Timer(delay, () {
      if (!completer.isCompleted) completer.complete();
    });
    return completer.future.whenComplete(timer.cancel);
  }

  void _wake() {
    final sleeper = _sleeper;
    _sleeper = null;
    if (sleeper != null && !sleeper.isCompleted) {
      sleeper.complete();
    } else {
      _wakeRequested = true;
    }
  }

  /// One poll: reports what is still unreported, claims a batch and works
  /// through it. A call while a poll is running joins that poll instead of
  /// starting a second one. Never throws.
  Future<AgentCycle> runCycle() {
    final running = _cycle;
    if (running != null) return running;
    final future = _cycleBody();
    _cycle = future;
    unawaited(future.then<void>((_) {
      if (identical(_cycle, future)) _cycle = null;
    }, onError: (Object _) {
      if (identical(_cycle, future)) _cycle = null;
    }));
    return future;
  }

  Future<AgentCycle> _cycleBody() async {
    final branch = _branchId;
    final generation = _generation;
    if (branch == null) return AgentCycle(nextDelay: config.pollInterval);

    await _flushReports();

    final List<ClaimedJob> claimed;
    try {
      claimed = await claim(branch, config.claimLimit, config.connections);
    } catch (error) {
      if (generation != _generation) return AgentCycle(nextDelay: config.pollInterval);
      _failures++;
      _lastError = describePrintError(error);
      _lastPollAt = _clock();
      _notify();
      return AgentCycle(
        claimError: _lastError,
        nextDelay: agentBackoff(_failures, base: config.pollInterval, max: config.maxBackoff),
      );
    }
    if (generation == _generation) {
      _failures = 0;
      _lastError = null;
      _lastPollAt = _clock();
    }

    final byId = <String, AgentJobResult>{};
    final groups = <String, List<ClaimedJob>>{};
    final seen = <String>{};
    for (final job in claimed) {
      if (!seen.add(job.id)) continue;
      groups.putIfAbsent(job.printer.id, () => <ClaimedJob>[]).add(job);
    }
    await Future.wait(groups.values.map((group) async {
      for (final job in group) {
        byId[job.id] = generation != _generation
            ? AgentJobResult(job.id, AgentJobOutcome.abandoned)
            : await _processJob(job);
      }
    }));

    final results = <AgentJobResult>[];
    final listed = <String>{};
    for (final job in claimed) {
      if (!listed.add(job.id)) continue;
      results.add(byId[job.id] ?? AgentJobResult(job.id, AgentJobOutcome.skipped));
    }
    _notify();
    return AgentCycle(
      claimed: claimed.length,
      results: results,
      nextDelay: claimed.length >= config.claimLimit ? config.drainDelay : config.pollInterval,
    );
  }

  Future<AgentJobResult> _processJob(ClaimedJob job) async {
    if (!_inFlight.add(job.id)) {
      return AgentJobResult(job.id, AgentJobOutcome.skipped, error: 'This job is already being printed.');
    }
    _notify();
    try {
      final earlier = _unreportedFor(job.id);
      if (earlier != null) {
        if (earlier.ok) {
          // Printed before, the server only missed the answer: do not print again.
          await _deliver(earlier);
          return AgentJobResult(job.id, AgentJobOutcome.skipped, error: 'This job was already printed.');
        }
        _unreported.remove(earlier);
      }

      String? error;
      try {
        if (!connectionSendsFromApp(job.printer.connection)) {
          throw PrintTransportException(
            'This app cannot send to ${connectionShortLabel(job.printer.connection)} printers yet. Use a network printer.',
          );
        }
        final bytes = await render(job).timeout(
          config.jobTimeout,
          onTimeout: () => throw const PrintTransportException('Drawing the ticket took too long.'),
        );
        if (bytes.isEmpty) {
          throw const PrintTransportException('There was nothing to print for this job.');
        }
        await send(job.printer, bytes).timeout(
          config.jobTimeout,
          onTimeout: () => throw PrintTransportException(
            'Sending to ${job.printer.name} took too long. Check that the printer is on and reachable.',
          ),
        );
      } catch (e) {
        error = describePrintError(e);
      }

      final ok = error == null;
      if (ok) {
        _printed++;
        _lastPrintedAt = _clock();
      } else {
        _failed++;
      }
      await _deliver(_PendingReport(job.id, ok, error));
      return AgentJobResult(job.id, ok ? AgentJobOutcome.printed : AgentJobOutcome.failed, error: error);
    } finally {
      _inFlight.remove(job.id);
      _notify();
    }
  }

  _PendingReport? _unreportedFor(String jobId) {
    for (final r in _unreported) {
      if (r.jobId == jobId) return r;
    }
    return null;
  }

  /// Offers one result to the server. When that fails the result is kept and
  /// offered again at the next poll (up to [PrintAgentConfig.maxReportTries]).
  Future<void> _deliver(_PendingReport pending) async {
    pending.tries++;
    try {
      await report(pending.jobId, pending.ok, pending.error);
      _unreported.removeWhere((r) => r.jobId == pending.jobId);
    } catch (_) {
      if (pending.tries >= config.maxReportTries) {
        _unreported.removeWhere((r) => r.jobId == pending.jobId);
        return;
      }
      if (_unreportedFor(pending.jobId) == null) {
        _unreported.add(pending);
        while (_unreported.length > config.maxUnreported) {
          _unreported.removeAt(0);
        }
      }
    }
  }

  Future<void> _flushReports() async {
    if (_unreported.isEmpty) return;
    for (final pending in List<_PendingReport>.of(_unreported)) {
      await _deliver(pending);
    }
    _notify();
  }
}
