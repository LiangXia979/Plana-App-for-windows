import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

extension ImeNameValue on TextEditingValue {
  bool get choosingCandidate => isComposingRangeValid && !composing.isCollapsed;

  String get confirmedText => choosingCandidate
      ? text.replaceRange(composing.start, composing.end, '')
      : text;
}

/// Apply a limit only after composition, even if the field was already full.
class CommittedLengthFormatter extends TextInputFormatter {
  const CommittedLengthFormatter(this.limit);
  final int limit;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue value,
  ) {
    if (value.choosingCandidate || value.text.length <= limit) return value;
    final end = value.text.characters.take(limit).toString().length;
    if (end == value.text.length) return value;
    return value.replaced(TextRange(start: end, end: value.text.length), '');
  }
}

class ImeNameField extends StatefulWidget {
  const ImeNameField({
    super.key,
    this.controller,
    this.initialValue,
    this.enabled = true,
    this.showCounter = false,
    this.textInputAction,
    required this.maxCharacters,
    this.validator,
    this.onChanged,
    this.autofocus = false,
    required this.decoration,
    required this.onSubmit,
  });
  final TextEditingController? controller;
  final String? initialValue;
  final bool enabled, showCounter;
  final TextInputAction? textInputAction;
  final int maxCharacters;
  final FormFieldValidator<String>? validator;
  final ValueChanged<String>? onChanged;
  final bool autofocus;
  final InputDecoration decoration;
  final VoidCallback onSubmit;

  @override
  State<ImeNameField> createState() => _ImeNameFieldState();
}

class _ImeNameFieldState extends State<ImeNameField> {
  // The platform may send the action for Enter after committing the candidate.
  bool _candidateEnter = false;

  TextEditingController? _owned;
  TextEditingController get _controller =>
      widget.controller ??
      (_owned ??= TextEditingController(text: widget.initialValue));

  @override
  void dispose() {
    _owned?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onKeyEvent: (_, event) {
      if (event is KeyUpEvent) return KeyEventResult.ignored;
      final key = event.logicalKey;
      _candidateEnter =
          (key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.numpadEnter) &&
          _controller.value.choosingCandidate;
      return _candidateEnter
          ? KeyEventResult.skipRemainingHandlers
          : KeyEventResult.ignored;
    },
    child: TextFormField(
      validator: widget.validator,
      onChanged: widget.onChanged,
      controller: _controller,
      enabled: widget.enabled,
      textInputAction: widget.textInputAction,
      buildCounter: widget.showCounter
          ? (
              _, {
              required currentLength,
              required maxLength,
              required isFocused,
            }) => Text(
              '${_controller.value.confirmedText.characters.length}/${widget.maxCharacters}',
            )
          : null,
      autofocus: widget.autofocus,
      decoration: widget.decoration,
      inputFormatters: [CommittedLengthFormatter(widget.maxCharacters)],
      onEditingComplete: () {
        if (!_candidateEnter && !_controller.value.choosingCandidate) {
          widget.onSubmit();
        }
        _candidateEnter = false;
      },
    ),
  );
}
