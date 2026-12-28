part of 'assistant_state.dart';

// These limits apply before dispatch only. Generation and model streaming
// retain their own timeouts. Catalogs are optional, presets are required.
typedef _PreparationLimits = ({Duration catalog, Duration total});

final assistantPreparationLimitsProvider = Provider<_PreparationLimits>(
  (_) =>
      (catalog: const Duration(seconds: 5), total: const Duration(seconds: 30)),
);

class _PreparationTimeout implements Exception {
  const _PreparationTimeout(this.step);
  final String step;
  @override
  String toString() => '$step超时，本轮尚未发送给模型。请稍后重试。';
}

class _TurnPreparation {
  _TurnPreparation(this.limits, this.trace, this.show, GenAbort abort) {
    abort.whenAbort(() => _stopped.complete());
  }

  final _PreparationLimits limits;
  final AgentTrace trace;
  final void Function(String) show;
  final _elapsed = Stopwatch()..start();
  final _stopped = Completer<void>();
  String? _step;
  bool partialCatalog = false;

  // Leave time for required reads (notably the rules) even if earlier
  // preparation steps used most of the turn's deadline.
  Duration get catalogWindow {
    final half = (limits.total - _elapsed.elapsed) ~/ 2;
    return half < limits.catalog ? half : limits.catalog;
  }

  // The providers are shared with the library pages. Cancel our wait only.
  // A late completion must never start a request or affect a following turn.
  Future<T> read<T>(
    String step,
    Future<T> source, {
    T Function()? fallback,
    Duration? limit,
  }) async {
    if (_step != step && !_stopped.isCompleted) {
      _step = step;
      trace.event('prepare', step);
      show(step);
    }
    final remaining = limits.total - _elapsed.elapsed;
    final pending = Future.any<T>([
      source,
      _stopped.future.then<T>((_) => throw StateError('本轮已停止')),
    ]);
    try {
      if (limit != null && limit < remaining) {
        return await pending.timeout(limit);
      }
      return await pending.timeout(
        remaining,
        onTimeout: () => throw _PreparationTimeout(step),
      );
    } on _PreparationTimeout {
      rethrow;
    } catch (_) {
      if (_stopped.isCompleted || fallback == null) rethrow;
      return fallback();
    }
  }

  Future<T> catalog<T>(
    String kind,
    Future<T> source,
    T empty, {
    String step = '读取公共资料库',
  }) {
    return read(
      step,
      source,
      limit: catalogWindow,
      fallback: () {
        partialCatalog = true;
        trace.event('skip_catalog', kind);
        return empty;
      },
    );
  }
}
