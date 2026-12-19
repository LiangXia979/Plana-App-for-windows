import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../store/app_stores.dart';
import '../store/prefs_store.dart';
import 'timed_notice_dialog.dart';

const automationNoticeKey = 'ai_automation_notice_version';
const automationNoticeVersion = '1';

final _noticeProvider = Provider(
  (ref) => _AutomationNotice(ref.watch(prefsStoreProvider)),
);

/// Used by explicit entry points, including actions in the prebuilt desktop
/// sidebar. Mounting a hidden page must never open a notice.
Future<bool> confirmAiAutomation(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  return container.read(_noticeProvider).confirm(context);
}

class _AutomationNotice {
  _AutomationNotice(this.prefs);
  final PrefsStore prefs;
  bool _showing = false;

  Future<bool> confirm(BuildContext context) async {
    if (prefs.get(automationNoticeKey) == automationNoticeVersion) return true;
    // Only the action that opened the dialog can proceed on confirmation.
    if (_showing) return false;
    _showing = true;
    try {
      final accepted = await showDialog<bool>(
        context: context,
        // Escape, back and dismissal never count as acknowledgement.
        builder: (context) {
          final l = context.l10n;
          return TimedNoticeDialog(
            title: l.automationNoticeTitle,
            paragraphs: [
              l.automationNoticeScope,
              l.automationNoticeRules,
              l.automationNoticeRisk,
            ],
            links: {
              l.automationImageRules: 'https://image.novelai.net/docs/',
              l.automationTerms: 'https://novelai.net/terms',
            },
            cancelLabel: l.automationDecline,
            confirmKey: const ValueKey('automation-consent'),
          );
        },
      );
      if (accepted != true || !context.mounted) return false;
      unawaited(
        prefs.write(key: automationNoticeKey, value: automationNoticeVersion),
      );
      return true;
    } finally {
      _showing = false;
    }
  }
}
