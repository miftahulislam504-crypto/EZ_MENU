import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// One table a board listens to. With [column] and [value] only rows that match
/// are reported (for example `branch_id` equal to the branch on screen).
class LiveTable {
  const LiveTable(this.table, {this.column, this.value});

  final String table;
  final String? column;
  final String? value;
}

/// Keeps the provider that calls it fresh.
///
/// It listens for changes in real time and, as a safety net for the time the
/// connection is down, reads again every [every]. Each change only makes the
/// provider run again (`invalidateSelf`); the payload is never trusted, so a
/// missed event can leave a screen stale for at most one timer tick. Both the
/// listener and the timer stop when the provider is disposed.
///
/// Use inside an auto-dispose provider, after the values it depends on have
/// been read with `ref.watch`.
void keepFresh(
  Ref ref,
  SupabaseClient client, {
  required String channelName,
  required List<LiveTable> tables,
  Duration every = const Duration(seconds: 20),
  Duration debounce = const Duration(milliseconds: 500),
}) {
  var closed = false;
  Timer? waiting;
  RealtimeChannel? channel;

  void refresh() {
    if (!closed) ref.invalidateSelf();
  }

  void onChange() {
    waiting?.cancel();
    waiting = Timer(debounce, refresh);
  }

  try {
    var next = client.channel(channelName);
    for (final t in tables) {
      next = next.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: t.table,
        filter: t.column == null
            ? null
            : PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: t.column!,
                value: t.value,
              ),
        callback: (_) => onChange(),
      );
    }
    next.subscribe();
    channel = next;
  } catch (_) {
    // Without realtime the timer below still keeps the data current.
  }

  final poll = Timer.periodic(every, (_) => refresh());

  ref.onDispose(() {
    closed = true;
    poll.cancel();
    waiting?.cancel();
    final open = channel;
    if (open != null) {
      unawaited(_close(client, open));
    }
  });
}

Future<void> _close(SupabaseClient client, RealtimeChannel channel) async {
  try {
    await client.removeChannel(channel);
  } catch (_) {
    // Already closed.
  }
}
