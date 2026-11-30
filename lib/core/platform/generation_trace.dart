import 'dart:async';

import 'session_history.dart';

/// A zone follows one generation across await, retries and transport layers.
/// Its numeric ID is local to this process and never enters a request header.
class GenerationTrace {
  GenerationTrace._(this._history) : id = _history.newOperation();
  final SessionHistory _history;
  final int id;
  final _clock = Stopwatch()..start();
  int _attempt = 0;
  bool _ended = false;
  static final _assistant = Object();
  static GenerationTrace? get current =>
      Zone.current[GenerationTrace] as GenerationTrace?;

  static Future<T> fromAssistant<T>(int? parent, Future<T> Function() action) =>
      parent == null
      ? action()
      : runZoned(action, zoneValues: {_assistant: parent});

  static Future<T> run<T extends Enum>(Future<T> Function() action) {
    final history = SessionHistory.current;
    if (history == null) return action();
    final trace = GenerationTrace._(history);
    final parent = Zone.current[_assistant] as int?;
    trace.mark('start', {
      'source': parent == null ? 'creation' : 'assistant',
      'parentOp': ?parent,
    });
    return runZoned(() async {
      var outcome = 'error';
      try {
        final result = await action();
        outcome = result.name;
        return result;
      } finally {
        trace.mark('end', {'outcome': outcome});
        trace._ended = true;
      }
    }, zoneValues: {GenerationTrace: trace});
  }

  void mark(String stage, [Map<String, Object> fields = const {}]) {
    if (!_ended) {
      _history.generation(id, stage, {
        'ms': _clock.elapsedMilliseconds,
        if (_attempt > 0) 'attempt': _attempt,
        ...fields,
      });
    }
  }

  // Only project counts and booleans from the final payload. The payload
  // itself can contain full prompts, base64 pictures and private metadata.
  void request(
    String transport, {
    required Object? references,
    required bool img2img,
    required bool inpaint,
    Object? vibes,
  }) {
    _attempt++;
    mark('request', {
      'transport': transport,
      'references': references is List ? references.length : 0,
      'img2img': img2img,
      'inpaint': inpaint,
      'vibes': vibes is List ? vibes.length : 0,
    });
  }

  void naiRequest(Map<String, dynamic> body, String transport) {
    final p = body['parameters'];
    if (p is! Map) return;
    request(
      transport,
      references: p['director_reference_images'],
      img2img: body['action'] == 'img2img' && p['image'] != null,
      inpaint: body['action'] == 'infill' && p['mask'] != null,
      vibes: p['reference_image_multiple'],
    );
  }

  void botRequest(Object? params, String transport) {
    if (params is! Map) return;
    final base = params['img2img'];
    final mask = params['inpaint'];
    request(
      transport,
      references: params['preciseReferences'],
      img2img: base is Map && base['imageBase64'] != null,
      inpaint: mask is Map && mask['maskBase64'] != null,
      vibes: params['vibeReferences'],
    );
  }

  void response(int status) => mark('response', {'http': status});
  void retry(String reason, {int? status, int? delayMs}) =>
      mark('retry', {'reason': reason, 'http': ?status, 'delayMs': ?delayMs});
}
