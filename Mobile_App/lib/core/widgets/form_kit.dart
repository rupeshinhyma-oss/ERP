import 'package:flutter/material.dart';

import '../network/api_client.dart';
import '../network/api_exception.dart';
import '../utils/format.dart';
import 'common.dart';

/// Small helpers so every create / edit form looks and validates the same way.
class FormKit {
  FormKit._();

  static Widget text(TextEditingController c, String label,
          {bool required = false, TextInputType? keyboard, int lines = 1, String? hint, String? prefix, ValueChanged<String>? onChanged}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextFormField(
          controller: c,
          keyboardType: keyboard ?? (lines > 1 ? TextInputType.multiline : null),
          minLines: lines,
          maxLines: lines == 1 ? 1 : lines + 2,
          onChanged: onChanged,
          decoration: InputDecoration(labelText: required ? '$label *' : label, hintText: hint, prefixText: prefix),
          validator: required ? (v) => (v ?? '').trim().isEmpty ? '$label is required' : null : null,
        ),
      );

  static Widget dropdown<T>(String label, T? value, Map<T, String> options, ValueChanged<T?> onChanged, {bool required = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<T>(
          value: options.containsKey(value) ? value : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: required ? '$label *' : label),
          items: [for (final e in options.entries) DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))],
          onChanged: onChanged,
          validator: required ? (v) => v == null ? '$label is required' : null : null,
        ),
      );

  static Widget date(BuildContext context, String label, DateTime? value, ValueChanged<DateTime?> onChanged, {DateTime? first, DateTime? last}) {
    final now = DateTime.now();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: OutlinedButton.icon(
        icon: const Icon(Icons.event),
        label: Text(value == null ? label : '$label: ${Fmt.date(value.toIso8601String())}'),
        onPressed: () async {
          final d = await showDatePicker(context: context, firstDate: first ?? DateTime(now.year - 2), lastDate: last ?? DateTime(now.year + 2), initialDate: value ?? now);
          onChanged(d ?? value);
        },
      ),
    );
  }

  static Widget section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 8, 0, 8),
        child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
      );

  static String? v(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  /// Option group values from GET /masters/options/lookup?groups=… (same source as the web dropdowns).
  static Future<List<String>> options(ApiClient api, String group, List<String> fallback) async {
    try {
      final d = await api.get('/masters/options/lookup', query: {'groups': group});
      final list = d is Map ? d[group] : null;
      final values = (list is List ? list : const []).whereType<Map>().map((o) => '${o['value'] ?? o['label']}').where((s) => s.isNotEmpty).toList();
      return values.isEmpty ? fallback : values;
    } on ApiException {
      return fallback;
    }
  }
}

/// Scaffold for a create / edit screen: scrollable form + bottom Save button with busy state and error banner.
class FormPage extends StatefulWidget {
  const FormPage({super.key, required this.title, required this.children, required this.onSave, this.saveLabel = 'Save'});
  final String title;
  final List<Widget> children;
  final String saveLabel;

  /// Returns normally on success (the page pops with `true`), throws [ApiException] to show the message.
  final Future<void> Function() onSave;

  @override
  State<FormPage> createState() => _FormPageState();
}

class _FormPageState extends State<FormPage> {
  final _form = GlobalKey<FormState>();
  bool _busy = false;
  String? _error;

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSave();
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      final fields = e.fieldErrors.entries.map((f) => '${Fmt.label(f.key)}: ${f.value}').join('\n');
      if (mounted) setState(() => _error = fields.isEmpty ? e.message : '${e.message}\n$fields');
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: Form(
          key: _form,
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 100), children: [
            if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
            ...widget.children,
          ]),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton(
              onPressed: _busy ? null : _save,
              child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : Text(widget.saveLabel),
            ),
          ),
        ),
      );
}
