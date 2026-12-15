import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../campaigns/campaign_logic.dart' show formatDateTime;
import '../segments/segment_widgets.dart' show SegmentNote;
import 'integration_models.dart';
import 'integration_providers.dart';
import 'integration_repository.dart';
import 'integration_widgets.dart';
import 'integrations_logic.dart';

/// What was sent to the other system and what happened to it, and the history of everything that
/// came in or went out. A failed event shows why and can be retried or skipped.
class IntegrationEventsScreen extends ConsumerStatefulWidget {
  const IntegrationEventsScreen({super.key, required this.connectionId, required this.connectionName});

  final String connectionId;
  final String connectionName;

  @override
  ConsumerState<IntegrationEventsScreen> createState() => _IntegrationEventsScreenState();
}

class _IntegrationEventsScreenState extends ConsumerState<IntegrationEventsScreen> {
  static const int _pageSize = 50;

  bool _showHistory = false;
  String? _status;
  final List<IntegrationEvent> _events = [];
  EventCounts _counts = const EventCounts();
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _busy = false;
  Object? _error;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() => _load(reset: true));
  }

  IntegrationRepository get _repo => ref.read(integrationRepositoryProvider);

  Future<void> _load({required bool reset}) async {
    final ticket = ++_request;
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      setState(() => _loadingMore = true);
    }
    try {
      final page = await _repo.listEvents(
        widget.connectionId,
        status: _status,
        limit: _pageSize,
        offset: reset ? 0 : _events.length,
      );
      if (!mounted || ticket != _request) return;
      setState(() {
        if (reset) _events.clear();
        _events.addAll(page.events);
        _counts = page.counts;
        _total = page.total;
        _loading = false;
        _loadingMore = false;
      });
    } catch (error) {
      if (!mounted || ticket != _request) return;
      setState(() {
        _error = error;
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  Future<void> _refresh() async {
    if (_showHistory) {
      ref.invalidate(syncLogProvider(widget.connectionId));
      try {
        await ref.read(syncLogProvider(widget.connectionId).future);
      } catch (_) {
        // The view shows the error.
      }
    } else {
      await _load(reset: true);
    }
  }

  Future<void> _retryAll() async {
    setState(() => _busy = true);
    ({int queued, int stillWaiting})? result;
    final ok = await runWithToast(
      context,
      () async {
        result = await _repo.retryFailed(widget.connectionId);
      },
      onError: friendlyError,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      final r = result;
      final queued = r?.queued ?? 0;
      final waiting = r?.stillWaiting ?? 0;
      var text = queued == 0 ? 'Nothing to retry.' : '$queued ${queued == 1 ? 'event' : 'events'} queued again.';
      if (waiting > 0) {
        text = '$text $waiting still ${waiting == 1 ? 'waits' : 'wait'} for a branch link.';
      }
      showToast(context, text);
      await _load(reset: true);
    }
  }

  Future<void> _open(IntegrationEvent e) async {
    final action = await showAppSheet<String>(
      context,
      title: eventTitle(e),
      builder: (sheetContext) => _EventSheet(event: e),
    );
    if (action == null || !mounted) return;
    final ok = await runWithToast(
      context,
      () => action == 'retry' ? _repo.retryEvent(e.id) : _repo.skipEvent(e.id),
      onError: friendlyError,
      successMessage: action == 'retry' ? 'Queued again' : 'Skipped',
    );
    if (ok && mounted) await _load(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Events and history',
      subtitle: widget.connectionName,
      onRefresh: _refresh,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedChoice<bool>(
            value: _showHistory,
            onChanged: (v) => setState(() => _showHistory = v),
            options: const [
              ChoiceOption<bool>(value: false, label: 'Events', icon: Icons.outbox_rounded),
              ChoiceOption<bool>(value: true, label: 'History', icon: Icons.history_rounded),
            ],
          ),
          const SizedBox(height: Sp.lg),
          if (_showHistory) _history() else ..._eventsView(),
        ],
      ),
    );
  }

  // ---- events ----

  List<Widget> _eventsView() {
    final now = DateTime.now();
    final needs = _counts.needAttention;
    return [
      EventCountStrip(_counts),
      const SizedBox(height: Sp.lg),
      if (needs > 0) ...[
        Row(
          children: [
            Expanded(
              child: Text(
                '$needs ${needs == 1 ? 'event needs' : 'events need'} attention.',
                style: context.textStyles.bodyMedium,
              ),
            ),
            AppButton(label: 'Retry all', icon: Icons.replay_rounded, kind: AppButtonKind.tonal, loading: _busy, onPressed: _retryAll),
          ],
        ),
        const SizedBox(height: Sp.lg),
      ],
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final f in eventFilters)
              Padding(
                padding: const EdgeInsets.only(right: Sp.sm),
                child: ChoiceChip(
                  label: Text(f.$2),
                  selected: _status == f.$1,
                  onSelected: (_) {
                    setState(() => _status = f.$1);
                    _load(reset: true);
                  },
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: Sp.lg),
      if (_loading)
        const SkeletonList(rows: 6)
      else if (_error != null)
        ErrorState(message: friendlyError(_error), onRetry: () => _load(reset: true))
      else if (_events.isEmpty)
        EmptyState(
          icon: Icons.outbox_rounded,
          title: _status == null ? 'Nothing sent yet' : 'No ${eventStatusLabel(_status!).toLowerCase()} events',
          message: _status == null
              ? 'When an order is completed or a payment succeeds, it appears here and is sent to the other system.'
              : 'Show all events to see everything that was sent.',
        )
      else ...[
        ListGroup(
          children: [
            for (final e in _events)
              ListRow(
                leading: IconBadge(_statusIcon(e.status)),
                title: eventTitle(e),
                subtitle: _subtitle(e, now),
                trailing: EventStatusPill(e.status),
                onTap: () => _open(e),
              ),
          ],
        ),
        if (_events.length < _total)
          Center(
            child: AppButton(label: 'Show more', kind: AppButtonKind.secondary, loading: _loadingMore, onPressed: () => _load(reset: false)),
          ),
      ],
    ];
  }

  String _subtitle(IntegrationEvent e, DateTime now) {
    final base = eventSubtitle(e, now);
    final detail = e.lastError != null && (e.status == 'failed' || e.status == 'pending') ? '\n${e.lastError}' : '';
    return '$base$detail';
  }

  IconData _statusIcon(String status) {
    switch (status) {
      case 'sent':
        return Icons.check_rounded;
      case 'failed':
        return Icons.error_outline_rounded;
      case 'skipped':
        return Icons.skip_next_rounded;
      case 'sending':
        return Icons.sync_rounded;
    }
    return Icons.schedule_rounded;
  }

  // ---- history ----

  Widget _history() {
    final async = ref.watch(syncLogProvider(widget.connectionId));
    return AsyncValueView<SyncLogPage>(
      value: async,
      onRetry: _refresh,
      loading: const SkeletonList(rows: 6),
      data: (page) {
        if (page.entries.isEmpty) {
          return const EmptyState(
            icon: Icons.history_rounded,
            title: 'No history yet',
            message: 'Everything that is switched on, received or refused shows up here.',
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (page.total > page.entries.length)
              Padding(
                padding: const EdgeInsets.only(bottom: Sp.sm),
                child: SegmentNote('Showing the latest ${page.entries.length} of ${page.total} entries.'),
              ),
            ListGroup(
              children: [
                for (final e in page.entries)
                  ListRow(
                    leading: IconBadge(e.direction == 'in' ? Icons.south_west_rounded : Icons.north_east_rounded),
                    title: '${syncDirectionLabel(e.direction)}: ${syncKindLabel(e.kind)}',
                    subtitle: [
                      formatDateTime(e.createdAt),
                      if (syncSummary(e).isNotEmpty) syncSummary(e),
                    ].join('\n'),
                    trailing: SyncStatusPill(e.status),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// The detail of one event with the actions that make sense for its status. Pops `retry` or `skip`.
class _EventSheet extends StatelessWidget {
  const _EventSheet({required this.event});

  final IntegrationEvent event;

  @override
  Widget build(BuildContext context) {
    final e = event;
    final advice = eventAdvice(e);
    final now = DateTime.now();
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [EventStatusPill(e.status), const SizedBox(width: Sp.sm), Text(timeAgo(e.createdAt, now))]),
          const SizedBox(height: Sp.md),
          if (e.branchName != null) InfoLine(label: 'Branch', value: e.branchName!),
          if (e.orderNo != null) InfoLine(label: 'Order', value: e.orderNo!),
          if (e.total != null) InfoLine(label: 'Order total', value: e.total!),
          if (e.amount != null) InfoLine(label: 'Payment', value: e.amount!),
          InfoLine(label: 'Tries', value: '${e.attempts} of $maxEventTries'),
          if (e.sentAt != null) InfoLine(label: 'Sent', value: formatDateTime(e.sentAt)),
          if (e.status == 'pending' && e.attempts > 0) InfoLine(label: 'Next try', value: nextTryText(e.nextAttemptAt, now)),
          if (e.lastError != null) InfoLine(label: 'Reason', value: e.lastError!),
          if (advice != null) ...[
            const SizedBox(height: Sp.md),
            SegmentNote(advice, icon: Icons.lightbulb_outline_rounded, warning: e.status == 'failed'),
          ],
          const SizedBox(height: Sp.xl),
          if (e.canRetry)
            AppButton(
              label: 'Retry now',
              icon: Icons.replay_rounded,
              expand: true,
              onPressed: () => Navigator.of(context).pop('retry'),
            ),
          if (e.canSkip) ...[
            if (e.canRetry) const SizedBox(height: Sp.sm),
            AppButton(
              label: 'Skip this event',
              expand: true,
              kind: AppButtonKind.secondary,
              onPressed: () => Navigator.of(context).pop('skip'),
            ),
          ],
          if (!e.canRetry && !e.canSkip)
            AppButton(label: 'Close', expand: true, kind: AppButtonKind.secondary, onPressed: () => Navigator.of(context).pop()),
        ],
      ),
    );
  }
}
