import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../l10n/l10n.dart';

/// Asks for a real size in centimetres.
///
/// One field (a door or window width) when [depthM] is null, otherwise width and depth
/// of a piece. Values are checked against [minM] and the given maximums. Returns the
/// sizes in metres, or null if the user cancelled.
Future<(double, double?)?> showSizeDialog(
  BuildContext context, {
  required String title,
  required double widthM,
  double? depthM,
  required double maxWidthM,
  double? maxDepthM,
  double minM = 0.1,
  String? widthLabel,
}) {
  return showDialog<(double, double?)>(
    context: context,
    builder: (_) => _SizeDialog(
      title: title,
      widthM: widthM,
      depthM: depthM,
      maxWidthM: maxWidthM,
      maxDepthM: maxDepthM,
      minM: minM,
      widthLabel: widthLabel,
    ),
  );
}

class _SizeDialog extends StatefulWidget {
  const _SizeDialog({
    required this.title,
    required this.widthM,
    required this.depthM,
    required this.maxWidthM,
    required this.maxDepthM,
    required this.minM,
    required this.widthLabel,
  });

  final String title;
  final double widthM;
  final double? depthM;
  final double maxWidthM;
  final double? maxDepthM;
  final double minM;
  final String? widthLabel;

  @override
  State<_SizeDialog> createState() => _SizeDialogState();
}

class _SizeDialogState extends State<_SizeDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _width = TextEditingController(text: _cm(widget.widthM));
  late final _depth = TextEditingController(text: widget.depthM == null ? '' : _cm(widget.depthM!));

  static String _cm(double m) => (m * 100).round().toString();

  @override
  void dispose() {
    _width.dispose();
    _depth.dispose();
    super.dispose();
  }

  String? _check(String? text, double maxM) {
    final t = context.l10n;
    final cm = double.tryParse((text ?? '').trim().replaceAll(',', '.'));
    final min = (widget.minM * 100).ceil(), max = (maxM * 100).floor();
    if (cm == null || cm < min || cm > max) {
      return max < min ? t.layoutSizeTooBig : t.layoutSizeError('$min', '$max');
    }
    return null;
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final w = double.parse(_width.text.trim().replaceAll(',', '.')) / 100;
    final d = widget.depthM == null ? null : double.parse(_depth.text.trim().replaceAll(',', '.')) / 100;
    Navigator.pop(context, (w, d));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    const formatters = <TextInputFormatter>[];
    return AlertDialog(
      title: Text(widget.title),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(t.layoutSizeHint, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            TextFormField(
              controller: _width,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: formatters,
              decoration: InputDecoration(labelText: widget.widthLabel ?? t.layoutSizeWidth, suffixText: 'cm', errorMaxLines: 2),
              validator: (v) => _check(v, widget.maxWidthM),
              textInputAction: widget.depthM == null ? TextInputAction.done : TextInputAction.next,
              onFieldSubmitted: (_) => widget.depthM == null ? _submit() : null,
            ),
            if (widget.depthM != null) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: _depth,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: t.layoutSizeDepth, suffixText: 'cm', errorMaxLines: 2),
                validator: (v) => _check(v, widget.maxDepthM ?? widget.maxWidthM),
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _submit(),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t.actionCancel)),
        FilledButton(onPressed: _submit, child: Text(t.actionSave)),
      ],
    );
  }
}
