import '../l10n/tr.dart';
import 'package:flutter/material.dart';

/// Asks for one line of text, and answers null when it is dismissed.
///
/// The field belongs to the dialog rather than to whoever asked: the answer
/// comes back while the dialog is still fading out, and throwing the field away
/// then breaks it when it is drawn again, as closing the keyboard makes it.
Future<String?> askForText(
  BuildContext context, {
  required String title,
  required String confirm,
  String cancel = 'Cancel',
  String initial = '',
  String? label,
  String? hint,
}) =>
    showDialog<String>(
      context: context,
      builder: (context) => _TextPrompt(
        title: title,
        confirm: confirm,
        cancel: cancel,
        initial: initial,
        label: label,
        hint: hint,
      ),
    );

class _TextPrompt extends StatefulWidget {
  const _TextPrompt({
    required this.title,
    required this.confirm,
    required this.cancel,
    required this.initial,
    this.label,
    this.hint,
  });

  final String title;
  final String confirm;
  final String cancel;
  final String initial;
  final String? label;
  final String? hint;

  @override
  State<_TextPrompt> createState() => _TextPromptState();
}

class _TextPromptState extends State<_TextPrompt> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.hint,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr(widget.cancel)),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(widget.confirm),
        ),
      ],
    );
  }
}
