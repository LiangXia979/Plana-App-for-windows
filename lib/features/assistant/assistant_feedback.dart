import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_info.dart';
import '../../core/platform/diagnostic_service.dart';
import 'credential_guard.dart';

enum FeedbackReason { wrong, missing, intent, steps, other }

enum FeedbackStatus { sent, limited, rejected, unknown }

/// Immutable snapshot. Only this object may cross the confirmation boundary.
/// No message object, replay data, attachments or automatic telemetry fields.
class AssistantFeedback {
  const AssistantFeedback({
    required this.reason,
    required this.help,
    this.note = '',
    this.question,
    this.answer,
  });

  final FeedbackReason reason;
  final bool help;
  final String note;
  final String? question;
  final String? answer;

  static final _private = RegExp(
    r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]|[a-z]:[\\/]|\\\\[^\\\s]+\\|/(?:home|Users)/'
    r'|data:[^,\s]+;base64,|[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}'
    r'|(?:bearer\s+|(?:api[_ -]?key|access[_ -]?token|refresh[_ -]?token|secret|password|密码|密钥|令牌)\s*[:=：]\s*)\S+'
    r'|[a-z0-9+/=_-]{100,}',
    caseSensitive: false,
  );

  bool get validLength =>
      note.length <= 600 &&
      (question == null && answer == null ||
          question != null &&
              answer != null &&
              question!.trim().isNotEmpty &&
              answer!.trim().isNotEmpty &&
              question!.length <= 2000 &&
              answer!.length <= 4000);

  bool get sensitive => [note, ?question, ?answer].any(
    (value) => containsAssistantCredential(value, additionalPattern: _private),
  );

  Map<String, Object> toJson() {
    if (!validLength || sensitive) throw const FormatException();
    return {
      'v': 1,
      'build': int.parse(kAppBuild),
      'reason': reason.name,
      'source': help ? 'help' : 'chat',
      if (note.trim().isNotEmpty) 'note': note,
      'question': ?question,
      'answer': ?answer,
    };
  }
}

typedef SendFeedback =
    Future<FeedbackStatus> Function(AssistantFeedback snapshot);
final sendFeedbackProvider = Provider<SendFeedback>((ref) => _sendFeedback);

Future<FeedbackStatus> _sendFeedback(AssistantFeedback snapshot) async {
  HttpClient? active;
  try {
    final data = utf8.encode(jsonEncode(snapshot));
    if (data.length > 32768) return FeedbackStatus.rejected;
    final client = active = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..userAgent = 'Plana-Windows';
    final target = Uri.parse(feedbackUrl);
    return await (() async {
      final request = await client.postUrl(target);
      request
        ..followRedirects = false
        ..persistentConnection = false
        ..headers.contentType = ContentType.json
        ..contentLength = data.length
        ..add(data);
      final result = await request.close();
      return switch (result.statusCode) {
        204 => FeedbackStatus.sent,
        429 => FeedbackStatus.limited,
        400 || 413 || 415 => FeedbackStatus.rejected,
        _ => FeedbackStatus.unknown,
      };
    })().timeout(const Duration(seconds: 12));
  } catch (_) {
    // A timeout can happen after the server commits. Do not retry or log.
    return FeedbackStatus.unknown;
  } finally {
    active?.close(force: true);
  }
}
