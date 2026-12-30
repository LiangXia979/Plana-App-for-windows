import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/app_info.dart';
import '../../../l10n/l10n.dart';
import '../assistant_feedback.dart';

class AssistantFeedbackDialog extends StatefulWidget {
  const AssistantFeedbackDialog({
    super.key,
    required this.question,
    required this.answer,
    required this.help,
    required this.send,
  });
  final String question, answer;
  final bool help;
  final SendFeedback send;

  @override
  State<AssistantFeedbackDialog> createState() => _FeedbackState();
}

class _FeedbackState extends State<AssistantFeedbackDialog> {
  final _note = TextEditingController();
  // One editable copy per dialog. Toggling inclusion must never restore
  // private text that the user has already removed from the copy.
  late final _question = TextEditingController(text: widget.question);
  late final _answer = TextEditingController(text: widget.answer);
  FeedbackReason? _reason;
  AssistantFeedback? _preview;
  bool _include = false;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    _question.dispose();
    _answer.dispose();
    super.dispose();
  }

  void _review() {
    if (_reason == null || _sending) return;
    final snapshot = AssistantFeedback(
      reason: _reason!,
      help: widget.help,
      note: _note.text.trim(),
      question: _include ? _question.text.trim() : null,
      answer: _include ? _answer.text.trim() : null,
    );
    final l = context.l10n;
    FocusScope.of(context).unfocus();
    setState(() {
      _error = !snapshot.validLength
          ? l.fbLength
          : snapshot.sensitive
          ? l.fbSensitive
          : null;
      if (_error == null) _preview = snapshot;
    });
  }

  Future<void> _submit() async {
    final snapshot = _preview;
    if (_sending || snapshot == null) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    var result = FeedbackStatus.unknown;
    try {
      result = await widget.send(snapshot);
    } catch (_) {
      // The transport may fail before returning a response.
    }
    if (!mounted) return;
    if (result == FeedbackStatus.sent) {
      Navigator.of(context).pop(true);
      return;
    }
    final l = context.l10n;
    setState(() {
      _sending = false;
      _error = result == FeedbackStatus.limited
          ? l.fbLimited
          : result == FeedbackStatus.rejected
          ? l.fbSensitive
          : l.fbFailed;
    });
  }

  Widget _field(String label, TextEditingController controller, int max) =>
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: TextField(
          controller: controller,
          minLines: 2,
          maxLines: 5,
          maxLength: max,
          maxLengthEnforcement: MaxLengthEnforcement.none,
          buildCounter:
              (
                _, {
                required currentLength,
                required isFocused,
                required maxLength,
              }) => Text(
                '${controller.text.length} / $max',
                style: Theme.of(context).textTheme.labelSmall,
              ),
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final texts = Theme.of(context).textTheme;
    final view = _preview;
    final names = {
      FeedbackReason.wrong: l.fbWrong,
      FeedbackReason.missing: l.fbMissing,
      FeedbackReason.intent: l.fbIntent,
      FeedbackReason.steps: l.fbSteps,
      FeedbackReason.other: l.fbOther,
    };
    Widget section(String label, String value) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: texts.labelLarge?.copyWith(color: scheme.primary)),
          const SizedBox(height: 4),
          SelectableText(value),
        ],
      ),
    );
    return PopScope(
      canPop: !_sending,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 550, maxHeight: 720),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 18, 18, 16),
                child: Row(
                  children: [
                    Icon(Icons.feedback_outlined, color: scheme.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        view == null ? l.fbTitle : l.fbCheck,
                        style: texts.titleLarge,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: SingleChildScrollView(
                  key: ValueKey(view != null),
                  padding: const EdgeInsets.fromLTRB(22, 16, 22, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (view == null) ...[
                        Text(
                          l.fbPrivacy,
                          style: texts.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final option in names.entries)
                              ChoiceChip(
                                label: Text(option.value),
                                selected: _reason == option.key,
                                onSelected: (_) =>
                                    setState(() => _reason = option.key),
                              ),
                          ],
                        ),
                        _field(l.fbNote, _note, 600),
                        if (widget.question.trim().isNotEmpty &&
                            widget.answer.trim().isNotEmpty)
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: _include,
                            title: Text(l.fbAttach),
                            onChanged: (value) => setState(() {
                              _include = value == true;
                              _error = null;
                            }),
                          ),
                        if (_include) ...[
                          Text(l.fbEdit, style: texts.bodySmall),
                          _field(l.fbQuestion, _question, 2000),
                          _field(l.fbAnswer, _answer, 4000),
                        ],
                      ] else ...[
                        Text(l.fbTarget, style: texts.bodySmall),
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerLowest,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                names[view.reason]!,
                                style: texts.titleMedium,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '${view.help ? l.fbHelp : l.fbChat} · ${l.fbBuild} $kAppBuild',
                                style: texts.bodySmall,
                              ),
                              if (view.note.isNotEmpty)
                                section(l.fbNote, view.note),
                              if (view.question == null) ...[
                                const SizedBox(height: 14),
                                Text(
                                  l.fbNoPair,
                                  style: texts.bodyMedium?.copyWith(
                                    color: scheme.primary,
                                  ),
                                ),
                              ] else ...[
                                section(l.fbQuestion, view.question!),
                                section(l.fbAnswer, view.answer!),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 2, 22, 12),
                  child: Text(
                    _error!,
                    style: texts.bodySmall?.copyWith(color: scheme.error),
                  ),
                ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    TextButton(
                      onPressed: _sending
                          ? null
                          : () => Navigator.of(context).pop(false),
                      child: Text(l.cancel),
                    ),
                    if (view != null)
                      TextButton(
                        onPressed: _sending
                            ? null
                            : () => setState(() {
                                _preview = null;
                                _error = null;
                              }),
                        child: Text(l.fbReturn),
                      ),
                    FilledButton(
                      onPressed: _sending || _reason == null
                          ? null
                          : view == null
                          ? _review
                          : _submit,
                      child: _sending
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(view == null ? l.fbCheck : l.fbSend),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
