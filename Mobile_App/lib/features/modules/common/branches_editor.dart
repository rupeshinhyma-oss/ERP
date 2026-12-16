import 'dart:math';

import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../auth/state/session_state.dart';

/// Organization List › Branches: the `branches` list of one organization (id, name, code prefix,
/// address, city, status), saved with PATCH /masters/company-list/{id} {branches} like the web form.
Future<void> openBranchesEditor(BuildContext context, ErpContext ctx, Map<String, dynamic> row) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => _BranchesEditor(ctx: ctx, org: row)));

class _BranchesEditor extends StatefulWidget {
  const _BranchesEditor({required this.ctx, required this.org});
  final ErpContext ctx;
  final Map<String, dynamic> org;
  @override
  State<_BranchesEditor> createState() => _BranchesEditorState();
}

class _BranchesEditorState extends State<_BranchesEditor> {
  late final List<Map<String, dynamic>> _branches = [
    for (final b in (widget.org['branches'] as List? ?? const []).whereType<Map>()) Map<String, dynamic>.from(b),
  ];
  bool _busy = false;
  bool _dirty = false;

  bool get _canEdit => widget.ctx.isSuperAdmin || widget.ctx.canAny(const ['organizationlist.update', 'organizationlist.manage']);

  static String _newId() => 'br_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(1 << 20).toRadixString(36)}';

  Future<void> _edit([int? index]) async {
    final b = index == null ? <String, dynamic>{'id': _newId(), 'status': 'active'} : Map<String, dynamic>.from(_branches[index]);
    final name = TextEditingController(text: '${b['name'] ?? ''}');
    final prefix = TextEditingController(text: '${b['code_prefix'] ?? ''}');
    final address = TextEditingController(text: '${b['address'] ?? ''}');
    final city = TextEditingController(text: '${b['city'] ?? ''}');
    var active = '${b['status'] ?? 'active'}'.toLowerCase() == 'active';
    final formKey = GlobalKey<FormState>();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
            child: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(index == null ? 'New branch' : 'Edit branch', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                  const SizedBox(height: 12),
                  TextFormField(controller: name, decoration: const InputDecoration(labelText: 'Branch name *'), validator: (v) => (v ?? '').trim().isEmpty ? 'Branch name is required' : null),
                  const SizedBox(height: 12),
                  TextFormField(controller: prefix, decoration: const InputDecoration(labelText: 'Code prefix *'), validator: (v) => (v ?? '').trim().isEmpty ? 'Code prefix is required' : null),
                  const SizedBox(height: 12),
                  TextFormField(controller: address, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Address')),
                  const SizedBox(height: 12),
                  TextFormField(controller: city, decoration: const InputDecoration(labelText: 'City')),
                  SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Active'), value: active, onChanged: (v) => set(() => active = v)),
                  FilledButton(onPressed: () => Navigator.pop(c, formKey.currentState?.validate() ?? false), child: const Text('Done')),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
    if (ok == true) {
      b
        ..['name'] = name.text.trim()
        ..['code_prefix'] = prefix.text.trim()
        ..['address'] = address.text.trim().isEmpty ? null : address.text.trim()
        ..['city'] = city.text.trim().isEmpty ? null : city.text.trim()
        ..['status'] = active ? 'active' : 'inactive';
      setState(() {
        if (index == null) {
          _branches.add(b);
        } else {
          _branches[index] = b;
        }
        _dirty = true;
      });
    }
    for (final c in [name, prefix, address, city]) {
      c.dispose();
    }
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final body = <String, dynamic>{'branches': _branches};
      final v = widget.org['version'];
      if (v is int) body['version'] = v;
      await widget.ctx.api.patch('/masters/company-list/${widget.org['id']}', body: body);
      if (mounted) {
        showSnack(context, 'Branches saved.');
        Navigator.of(context).pop();
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Branches · ${widget.org['name'] ?? ''}'), actions: [
          if (_canEdit && _dirty) TextButton(onPressed: _busy ? null : _save, child: const Text('Save')),
        ]),
        floatingActionButton: _canEdit ? FloatingActionButton.extended(onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('Branch')) : null,
        body: _branches.isEmpty
            ? const EmptyState(icon: Icons.account_tree_outlined, title: 'No branches yet')
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                itemCount: _branches.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final b = _branches[i];
                  final active = '${b['status'] ?? 'active'}'.toLowerCase() == 'active';
                  return Card(
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      title: Text('${b['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text([b['code_prefix'], b['city'], active ? null : 'Inactive'].where((e) => e != null && '$e'.isNotEmpty).join('  ·  ')),
                      onTap: _canEdit ? () => _edit(i) : null,
                      trailing: _canEdit
                          ? IconButton(
                              icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                              onPressed: () => setState(() {
                                _branches.removeAt(i);
                                _dirty = true;
                              }),
                            )
                          : null,
                    ),
                  );
                },
              ),
      );
}
