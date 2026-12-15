import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/supabase/error_text.dart';
import '../../../core/widgets/widgets.dart';
import '../order_settings_models.dart';

/// A labelled text box that shows an error supplied by the screen (the screens
/// check the whole form with the input classes and pass each message down).
class SettingsField extends StatelessWidget {
  const SettingsField({
    super.key,
    required this.label,
    required this.controller,
    this.errorText,
    this.helper,
    this.hint,
    this.prefixText,
    this.suffixText,
    this.keyboardType,
    this.optional = false,
    this.maxLength,
    this.maxLines = 1,
    this.textCapitalization = TextCapitalization.none,
    this.onChanged,
    this.enabled = true,
    this.obscureText = false,
    this.integerOnly = false,
  });

  final String label;
  final TextEditingController controller;
  final String? errorText;
  final String? helper;
  final String? hint;
  final String? prefixText;
  final String? suffixText;
  final TextInputType? keyboardType;
  final bool optional;
  final int? maxLength;
  final int maxLines;
  final TextCapitalization textCapitalization;
  final VoidCallback? onChanged;
  final bool enabled;
  final bool obscureText;

  /// Keeps only digits (for minutes and whole percentages).
  final bool integerOnly;

  /// A money or rate box: digits and one decimal point, English or Bangla
  /// digits both accepted (the checks read either).
  const SettingsField.amount({
    Key? key,
    required String label,
    required TextEditingController controller,
    String? errorText,
    String? helper,
    String? hint,
    String? prefixText,
    String? suffixText,
    bool optional = false,
    VoidCallback? onChanged,
    bool enabled = true,
  }) : this(
          key: key,
          label: label,
          controller: controller,
          errorText: errorText,
          helper: helper,
          hint: hint,
          prefixText: prefixText,
          suffixText: suffixText,
          optional: optional,
          onChanged: onChanged,
          enabled: enabled,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        );

  /// A whole-number box (minutes, days, percent).
  const SettingsField.whole({
    Key? key,
    required String label,
    required TextEditingController controller,
    String? errorText,
    String? helper,
    String? hint,
    String? suffixText,
    bool optional = false,
    VoidCallback? onChanged,
    bool enabled = true,
  }) : this(
          key: key,
          label: label,
          controller: controller,
          errorText: errorText,
          helper: helper,
          hint: hint,
          suffixText: suffixText,
          optional: optional,
          onChanged: onChanged,
          enabled: enabled,
          keyboardType: TextInputType.number,
          integerOnly: true,
        );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label, optional: optional),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          enabled: enabled,
          obscureText: obscureText,
          keyboardType: keyboardType,
          textCapitalization: textCapitalization,
          maxLength: maxLength,
          minLines: 1,
          maxLines: obscureText ? 1 : maxLines,
          inputFormatters: integerOnly ? [FilteringTextInputFormatter.digitsOnly] : null,
          onChanged: onChanged == null ? null : (_) => onChanged!(),
          decoration: InputDecoration(
            hintText: hint,
            helperText: helper,
            helperMaxLines: 3,
            errorText: errorText,
            errorMaxLines: 3,
            counterText: maxLength == null ? null : '',
            prefixText: prefixText,
            suffixText: suffixText,
          ),
        ),
      ],
    );
  }
}

/// Order types as chips. [available] limits which ones can be picked.
class OrderTypePicker extends StatelessWidget {
  const OrderTypePicker({
    super.key,
    required this.label,
    required this.selected,
    required this.onChanged,
    this.available = orderTypeKeys,
    this.helper,
    this.errorText,
    this.enabled = true,
  });

  final String label;
  final List<String> selected;
  final ValueChanged<List<String>> onChanged;
  final List<String> available;
  final String? helper;
  final String? errorText;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final key in orderTypeKeys)
              if (available.contains(key))
                FilterChip(
                  label: Text(orderTypeName(key)),
                  selected: selected.contains(key),
                  onSelected: enabled
                      ? (on) {
                          final next = {...selected};
                          on ? next.add(key) : next.remove(key);
                          onChanged([
                            for (final k in orderTypeKeys)
                              if (next.contains(k)) k,
                          ]);
                        }
                      : null,
                ),
          ],
        ),
        if (helper != null) ...[
          const SizedBox(height: 6),
          Text(
            helper!,
            style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
          ),
        ],
        if (errorText != null) ...[
          const SizedBox(height: 6),
          Text(
            errorText!,
            style: context.textStyles.bodySmall?.copyWith(color: context.palette.danger),
          ),
        ],
      ],
    );
  }
}

/// A short coloured note inside a form (a warning, or something to know).
class SettingsNote extends StatelessWidget {
  const SettingsNote(this.text, {super.key, this.warn = false, this.danger = false, this.icon});

  final String text;
  final bool warn;
  final bool danger;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final Color background;
    final Color foreground;
    if (danger) {
      background = palette.dangerSoft;
      foreground = palette.danger;
    } else if (warn) {
      background = palette.warningSoft;
      foreground = palette.warning;
    } else {
      background = context.colors.surfaceContainerHigh;
      foreground = palette.muted;
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(Rad.control),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon ?? (danger || warn ? Icons.info_outline_rounded : Icons.lightbulb_outline_rounded),
            size: 18,
            color: foreground,
          ),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(text, style: context.textStyles.bodySmall?.copyWith(color: foreground)),
          ),
        ],
      ),
    );
  }
}

/// Loads something once (and again on request) and hands it to [builder],
/// with the loading and error states of a settings page.
class SettingsLoader<T> extends StatefulWidget {
  const SettingsLoader({
    super.key,
    required this.title,
    required this.load,
    required this.builder,
    this.reloadKey,
  });

  final String title;
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload) builder;

  /// When this changes (another branch was picked) the data is read again.
  final Object? reloadKey;

  @override
  State<SettingsLoader<T>> createState() => _SettingsLoaderState<T>();
}

class _SettingsLoaderState<T> extends State<SettingsLoader<T>> {
  T? _data;
  Object? _error;
  bool _loading = true;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SettingsLoader<T> old) {
    super.didUpdateWidget(old);
    if (old.reloadKey != widget.reloadKey) {
      _data = null;
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = _data == null;
      _error = null;
    });
    try {
      final data = await widget.load();
      if (!mounted || generation != _generation) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (data != null) return widget.builder(context, data, _load);
    return AppPage(
      title: widget.title,
      scroll: false,
      body: _loading
          ? const LoadingView()
          : ErrorState(
              title: 'Could not load these settings',
              message: friendlyError(_error ?? 'Unknown error'),
              onRetry: _load,
            ),
    );
  }
}

/// Shown instead of a settings form to someone whose role may not change it.
class SettingsLocked extends StatelessWidget {
  const SettingsLocked({
    super.key,
    required this.title,
    required this.message,
    this.heading = 'Only owners and admins can change this',
  });

  final String title;
  final String message;
  final String heading;

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: title,
      scroll: false,
      body: EmptyState(
        icon: Icons.lock_outline_rounded,
        title: heading,
        message: message,
      ),
    );
  }
}
