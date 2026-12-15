import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'buttons.dart';
import 'feedback.dart';
import 'inputs.dart';

/// Asks for one short piece of text in a sheet. Returns the text, or null when
/// the sheet is dismissed. With [allowEmpty] an empty answer is returned as an
/// empty string (to clear something); otherwise the button stays off until
/// something is typed.
Future<String?> showTextPrompt(
  BuildContext context, {
  required String title,
  required String label,
  String? initial,
  String? hint,
  String? message,
  String confirmLabel = 'Save',
  bool allowEmpty = false,
  int maxLength = 300,
  int maxLines = 2,
  TextInputType? keyboardType,
}) {
  return showAppSheet<String>(
    context,
    title: title,
    builder: (sheetContext) => _PromptBody(
      label: label,
      initial: initial,
      hint: hint,
      message: message,
      confirmLabel: confirmLabel,
      allowEmpty: allowEmpty,
      maxLength: maxLength,
      maxLines: maxLines,
      keyboardType: keyboardType,
    ),
  );
}

class _PromptBody extends StatefulWidget {
  const _PromptBody({
    required this.label,
    required this.initial,
    required this.hint,
    required this.message,
    required this.confirmLabel,
    required this.allowEmpty,
    required this.maxLength,
    required this.maxLines,
    required this.keyboardType,
  });

  final String label;
  final String? initial;
  final String? hint;
  final String? message;
  final String confirmLabel;
  final bool allowEmpty;
  final int maxLength;
  final int maxLines;
  final TextInputType? keyboardType;

  @override
  State<_PromptBody> createState() => _PromptBodyState();
}

class _PromptBodyState extends State<_PromptBody> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial ?? '');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _ready => widget.allowEmpty || _controller.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, 0, Sp.xl, Sp.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.message != null)
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.md),
              child: Text(
                widget.message!,
                style: context.textStyles.bodyMedium?.copyWith(color: context.palette.muted),
              ),
            ),
          AppTextField(
            label: widget.label,
            controller: _controller,
            hint: widget.hint,
            autofocus: true,
            maxLength: widget.maxLength,
            minLines: 1,
            maxLines: widget.maxLines,
            keyboardType: widget.keyboardType,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: Sp.lg),
          AppButton(
            label: widget.confirmLabel,
            expand: true,
            onPressed: _ready ? () => Navigator.of(context).pop(_controller.text.trim()) : null,
          ),
        ],
      ),
    );
  }
}
