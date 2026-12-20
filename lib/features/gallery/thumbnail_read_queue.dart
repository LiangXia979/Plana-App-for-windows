import 'dart:async';
import 'dart:collection';

/// Reserve space before reading an original for a missing thumbnail. The
/// waiting list holds sizes and continuations only, never image data.
class ThumbnailReadQueue {
  ThumbnailReadQueue({this.maxReads = 3, this.maxBytes = 48 * 1024 * 1024})
    : assert(maxReads > 0),
      assert(maxBytes > 0);

  final int maxReads;
  final int maxBytes;
  final _waiting = Queue<({int size, Completer<void> ready})>();
  int _reads = 0;
  int _bytes = 0;

  Future<T> run<T>(
    int size,
    Future<T> Function() work, {
    void Function(Duration)? onWait,
  }) async {
    final ready = Completer<void>();
    _waiting.add((size: size, ready: ready));
    _admit();
    final timer = !ready.isCompleted && onWait != null
        ? (Stopwatch()..start())
        : null;
    await ready.future;
    try {
      if (timer != null) onWait!(timer.elapsed);
      return await work();
    } finally {
      _reads--;
      _bytes -= size;
      _admit();
    }
  }

  void _admit() {
    while (_waiting.isNotEmpty && _reads < maxReads) {
      final next = _waiting.first;
      // An oversized file runs alone. Preserve FIFO so it cannot starve.
      if (_reads > 0 && _bytes + next.size > maxBytes) return;
      _waiting.removeFirst();
      _reads++;
      _bytes += next.size;
      next.ready.complete();
    }
  }
}
