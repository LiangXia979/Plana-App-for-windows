import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/l10n.dart';

Future<void> openNoticeLink(BuildContext context, String url) async {
  try {
    if (await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) {
      return;
    }
  } catch (_) {
    // A desktop may have no browser registered. Keep the address copyable.
  }
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: SelectableText(url)));
}

/// Only count reading time while this notice is visible in the foreground.
class TimedNoticeDialog extends StatefulWidget {
  const TimedNoticeDialog({
    super.key,
    required this.title,
    required this.paragraphs,
    required this.links,
    required this.confirmKey,
    this.cancelLabel,
    this.seconds = 10,
  });

  final String title;
  final List<String> paragraphs;
  final Map<String, String> links;
  final Key confirmKey;
  final String? cancelLabel;
  final int seconds;

  @override
  State<TimedNoticeDialog> createState() => _TimedNoticeDialogState();
}

class _TimedNoticeDialogState extends State<TimedNoticeDialog>
    with WidgetsBindingObserver {
  late int _seconds = widget.seconds;
  Timer? _timer;
  bool _foreground = true;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_seconds > 0) {
      _timer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!_foreground || ModalRoute.of(context)?.isCurrent == false) return;
        setState(() => _seconds--);
        if (_seconds == 0) t.cancel();
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: SizedBox(
        width: 430,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, paragraph) in widget.paragraphs.indexed) ...[
              if (i > 0) const SizedBox(height: 12),
              Text(paragraph),
            ],
            Wrap(
              children: [
                for (final link in widget.links.entries)
                  TextButton(
                    onPressed: () => openNoticeLink(context, link.value),
                    child: Text(link.key),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(widget.cancelLabel ?? l.cancel),
        ),
        FilledButton(
          key: widget.confirmKey,
          onPressed: _seconds > 0 ? null : () => Navigator.pop(context, true),
          child: Text(
            _seconds > 0 ? '${l.planConfirm} ($_seconds s)' : l.planConfirm,
          ),
        ),
      ],
    );
  }
}
