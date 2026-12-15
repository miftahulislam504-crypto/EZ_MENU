/// Progress and cancel for long exports. Pure Dart.

/// Called as the export moves on. [fraction] runs from 0 to 1 and [label] says what is happening,
/// for example "Downloading rows" or "Drawing page 3 of 12".
typedef ExportProgress = void Function(double fraction, String label);

/// Thrown by [ExportCancelToken.check] after the person pressed Cancel. It is not an error to show.
class ExportCancelled implements Exception {
  const ExportCancelled();

  @override
  String toString() => 'The export was cancelled.';
}

class ExportCancelToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() => _cancelled = true;

  /// Call between steps. Throws [ExportCancelled] once the person has cancelled.
  void check() {
    if (_cancelled) throw const ExportCancelled();
  }
}

/// Maps a step's own 0 to 1 progress into a slice of the whole export, so the bar never jumps back.
ExportProgress sliceProgress(ExportProgress? parent, double start, double end) {
  return (fraction, label) {
    final f = fraction.isNaN ? 0.0 : fraction.clamp(0.0, 1.0);
    parent?.call(start + (end - start) * f, label);
  };
}
