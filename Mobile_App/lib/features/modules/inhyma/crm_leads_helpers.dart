import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../auth/state/session_state.dart';

/// RBAC & ownership visibility rules matching Inhyma_ERP `CrmLeadsPage.tsx`.
class CrmLeadAccess {
  CrmLeadAccess._({
    required this.isSuperAdmin,
    required this.userId,
    required this.canView,
    required this.canCreate,
    required this.canUpdate,
    required this.canManage,
    required this.canImport,
    required this.canViewDistribution,
    required this.canManageDistribution,
    required this.isActiveSalesperson,
  });

  factory CrmLeadAccess.from(ErpContext ctx) {
    final manage = ctx.isSuperAdmin || ctx.can('crm.leads.manage');
    final distView = ctx.isSuperAdmin || ctx.canAny(['crm.distribution.view', 'crm.distribution.manage']);
    final distManage = ctx.isSuperAdmin || ctx.can('crm.distribution.manage');
    final activeSp = ctx.isActiveSalesperson('leads');
    return CrmLeadAccess._(
      isSuperAdmin: ctx.isSuperAdmin,
      userId: ctx.profile?.id,
      canView: ctx.isSuperAdmin || ctx.can('crm.leads.view') || activeSp,
      canCreate: manage || ctx.can('crm.leads.create'),
      canUpdate: manage || ctx.can('crm.leads.update'),
      canManage: manage,
      canImport: manage || ctx.can('crm.leads.import'),
      canViewDistribution: distView || manage,
      canManageDistribution: distManage || manage,
      isActiveSalesperson: activeSp,
    );
  }

  final bool isSuperAdmin;
  final String? userId;
  final bool canView;
  final bool canCreate;
  final bool canUpdate;
  final bool canManage;
  final bool canImport;
  final bool canViewDistribution;
  final bool canManageDistribution;
  final bool isActiveSalesperson;

  bool get isManager => (isSuperAdmin && (canView || canViewDistribution)) || canViewDistribution || canManage;

  bool canMoveLead(Map<String, dynamic> lead) {
    if (isManager) return true;
    if (userId == null) return false;
    final assigned = lead['assigned_to']?.toString();
    final created = lead['created_by']?.toString();
    return assigned == userId || ((assigned == null || assigned.isEmpty) && created == userId);
  }

  bool canWorkLead(Map<String, dynamic> lead) => canManage || canUpdate || (isActiveSalesperson && canMoveLead(lead));

  bool canQuoteLead(Map<String, dynamic> lead) => canManage || (canView && canMoveLead(lead));
}

/// Normalizes phone digits for `https://wa.me/<digits>` matching Web `normalizeWhatsAppPhone`.
String? normalizeWhatsAppPhone(String? rawPhone) {
  if (rawPhone == null) return null;
  final trimmed = rawPhone.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.startsWith('+')) {
    final d = trimmed.substring(1).replaceAll(RegExp(r'\D'), '');
    return d.length >= 7 ? d : null;
  }
  if (trimmed.startsWith('00')) {
    final d = trimmed.substring(2).replaceAll(RegExp(r'\D'), '');
    return d.length >= 7 ? d : null;
  }
  final digits = trimmed.replaceAll(RegExp(r'\D'), '');
  if (digits.isEmpty) return null;
  if (digits.length == 11 && digits.startsWith('0')) return '91${digits.substring(1)}';
  if (digits.length == 10) return '91$digits';
  if (digits.length >= 11 && digits.length <= 15) return digits;
  return null;
}

String formatUnassignedReason(String? reason) {
  if (reason == null || reason.trim().isEmpty) return 'Pending automated/manual distribution';
  switch (reason.trim()) {
    case 'all_candidates_at_capacity':
      return 'All salespeople have reached their maximum lead capacity cap';
    case 'no_eligible_salespeople':
      return 'No active, eligible salespeople configured in distribution pool';
    case 'no_candidates_in_territory':
      return 'No eligible salespeople assigned to lead territory/state';
    case 'duplicate_lead':
      return 'Identified as duplicate lead';
    default:
      return reason.replaceAll('_', ' ');
  }
}

String formatQuoteCurrency(dynamic amount, [String? currency]) {
  final numVal = amount is num ? amount.toDouble() : double.tryParse('${amount ?? 0}') ?? 0.0;
  final curr = (currency ?? 'INR').trim().toUpperCase();
  if (curr == 'INR' || curr.isEmpty) {
    return Fmt.money(numVal);
  }
  return '$curr ${numVal.toStringAsFixed(2)}';
}

bool isValidLeadEmail(String rawEmail) {
  final s = rawEmail.trim();
  if (s.isEmpty) return true;
  if (s.length > 150 || RegExp(r'\s').hasMatch(s)) return false;
  return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(s);
}

class CrmLeadMeta {
  const CrmLeadMeta({this.pipelines = const [], this.salespeople = const []});
  final List<Map<String, dynamic>> pipelines;
  final List<Map<String, dynamic>> salespeople;

  static Future<CrmLeadMeta> load(ErpContext ctx, CrmLeadAccess access) async {
    final pipesFuture = fetchLookup(ctx, '/crm/pipelines', query: {'is_active': true});
    final spFuture = access.canViewDistribution ? fetchLookup(ctx, '/crm/distribution/salespeople') : Future.value(const <Map<String, dynamic>>[]);
    final res = await Future.wait([pipesFuture, spFuture]);
    return CrmLeadMeta(pipelines: res[0], salespeople: res[1]);
  }
}

String salespersonLabel(Map<String, dynamic> sp) =>
    '${sp['display_name'] ?? sp['full_name'] ?? sp['username'] ?? sp['user_id'] ?? ''}'.trim();

/// Reassign a lead to an eligible salesperson (`POST /crm/leads/{id}/reassign`, min 5 char reason).
Future<Map<String, dynamic>?> showReassignLeadSheet(
  BuildContext context, {
  required ErpContext ctx,
  required Map<String, dynamic> lead,
  required List<Map<String, dynamic>> salespeople,
}) {
  var list = salespeople;
  String? selectedId;
  final reason = TextEditingController();
  var busy = false;
  String? err;
  var loaded = list.isNotEmpty;

  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetCtx) => StatefulBuilder(
      builder: (sheetCtx, setS) {
        if (!loaded) {
          loaded = true;
          fetchLookup(ctx, '/crm/distribution/salespeople').then((rows) {
            if (sheetCtx.mounted) setS(() => list = rows);
          });
        }
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(sheetCtx).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Reassign ${lead['lead_code'] ?? lead['name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 4),
                Text(
                  'Current owner: ${lead['assigned_salesperson_name'] ?? 'Unassigned'}',
                  style: const TextStyle(fontSize: 13, color: AppColors.slate500),
                ),
                const SizedBox(height: 12),
                if (err != null) ...[ErrorBanner(err!), const SizedBox(height: 10)],
                DropdownButtonFormField<String>(
                  value: selectedId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Target salesperson *', isDense: true),
                  items: [
                    for (final sp in list)
                      DropdownMenuItem(
                        value: '${sp['user_id'] ?? sp['id']}',
                        child: Text(
                          '${salespersonLabel(sp)} (${sp['active_lead_count'] ?? 0}'
                          '${sp['max_lead_capacity'] != null ? '/${sp['max_lead_capacity']}' : ''} leads'
                          '${sp['is_eligible'] == false ? ' · ineligible' : ''})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => setS(() => selectedId = v),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: reason,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(labelText: 'Reassignment reason (min 5 chars) *', isDense: true),
                ),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      style: inlineOutlinedStyle(),
                      onPressed: busy ? null : () => Navigator.pop(sheetCtx),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      style: inlineFilledStyle(),
                      onPressed: busy
                          ? null
                          : () async {
                              if (selectedId == null || selectedId!.isEmpty) {
                                setS(() => err = 'Please choose a salesperson.');
                                return;
                              }
                              if (reason.text.trim().length < 5) {
                                setS(() => err = 'Reassignment reason must be at least 5 characters.');
                                return;
                              }
                              setS(() {
                                busy = true;
                                err = null;
                              });
                              try {
                                final d = await ctx.api.post('/crm/leads/${lead['id']}/reassign', body: {
                                  'new_salesperson_id': selectedId,
                                  'reason': reason.text.trim(),
                                });
                                if (sheetCtx.mounted) {
                                  Navigator.pop(sheetCtx, d is Map ? Map<String, dynamic>.from(d) : Map<String, dynamic>.from(lead));
                                }
                              } on ApiException catch (e) {
                                if (sheetCtx.mounted) setS(() => err = e.message);
                              } finally {
                                if (sheetCtx.mounted) setS(() => busy = false);
                              }
                            },
                      child: busy
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Text('Reassign'),
                    ),
                  ),
                ]),
              ]),
            ),
          ),
        );
      },
    ),
  );
}

/// Filter sheet matching Inhyma_ERP `CrmLeadsPage` (Pipeline -> Stage, Salesperson, Campaign, Status).
Future<Map<String, String>?> showCrmLeadFilterSheet(
  BuildContext context, {
  required ErpContext ctx,
  required CrmLeadMeta meta,
  required Map<String, String> current,
  required bool showAssignmentFilters,
}) {
  final values = Map<String, String>.from(current);
  final campaignCtrl = TextEditingController(text: values['campaign'] ?? '');
  var stages = <Map<String, dynamic>>[];
  var loadingStages = false;

  Future<void> loadStages(String? pipeId, void Function(VoidCallback) setS) async {
    if (pipeId == null || pipeId.isEmpty) {
      setS(() => stages = const []);
      return;
    }
    setS(() => loadingStages = true);
    try {
      final d = await ctx.api.get('/crm/pipelines/$pipeId');
      final raw = d is Map ? (d['stages'] ?? const []) : const [];
      final list = (raw as List).whereType<Map>().map((s) => Map<String, dynamic>.from(s)).where((s) => s['is_active'] != false).toList()
        ..sort((a, b) => (a['stage_order'] is num ? (a['stage_order'] as num).toInt() : 0).compareTo(b['stage_order'] is num ? (b['stage_order'] as num).toInt() : 0));
      setS(() => stages = list);
    } on ApiException {
      setS(() => stages = const []);
    } finally {
      setS(() => loadingStages = false);
    }
  }

  var initLoaded = false;

  return showModalBottomSheet<Map<String, String>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetCtx) => StatefulBuilder(
      builder: (sheetCtx, setS) {
        if (!initLoaded) {
          initLoaded = true;
          if ((values['pipeline_id'] ?? '').isNotEmpty) {
            loadStages(values['pipeline_id'], setS);
          }
        }
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(sheetCtx).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  const Expanded(child: Text('Filter Leads', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                  if (loadingStages) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                ]),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: values['status'] ?? '',
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Lifecycle Status', isDense: true),
                  items: const [
                    DropdownMenuItem(value: '', child: Text('All')),
                    DropdownMenuItem(value: 'open', child: Text('Open')),
                    DropdownMenuItem(value: 'in_progress', child: Text('In Progress')),
                    DropdownMenuItem(value: 'won', child: Text('Won')),
                    DropdownMenuItem(value: 'lost', child: Text('Lost')),
                  ],
                  onChanged: (v) => setS(() => (v ?? '').isEmpty ? values.remove('status') : values['status'] = v!),
                ),
                if (meta.pipelines.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: meta.pipelines.any((p) => '${p['id']}' == values['pipeline_id']) ? values['pipeline_id'] : '',
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Pipeline', isDense: true),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('All Pipelines')),
                      for (final p in meta.pipelines) DropdownMenuItem(value: '${p['id']}', child: Text('${p['name'] ?? ''}')),
                    ],
                    onChanged: (v) {
                      setS(() {
                        values.remove('stage_id');
                        if (v == null || v.isEmpty) {
                          values.remove('pipeline_id');
                          stages = const [];
                        } else {
                          values['pipeline_id'] = v;
                        }
                      });
                      loadStages(v, setS);
                    },
                  ),
                ],
                if (stages.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: stages.any((s) => '${s['id']}' == values['stage_id']) ? values['stage_id'] : '',
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Stage', isDense: true),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('All Stages')),
                      for (final s in stages) DropdownMenuItem(value: '${s['id']}', child: Text('${s['name'] ?? ''}')),
                    ],
                    onChanged: (v) => setS(() => (v ?? '').isEmpty ? values.remove('stage_id') : values['stage_id'] = v!),
                  ),
                ],
                if (showAssignmentFilters && meta.salespeople.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: meta.salespeople.any((sp) => '${sp['user_id'] ?? sp['id']}' == values['assigned_to']) ? values['assigned_to'] : '',
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Salesperson', isDense: true),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('All Salespeople')),
                      for (final sp in meta.salespeople)
                        DropdownMenuItem(value: '${sp['user_id'] ?? sp['id']}', child: Text(salespersonLabel(sp), overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) => setS(() => (v ?? '').isEmpty ? values.remove('assigned_to') : values['assigned_to'] = v!),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: campaignCtrl,
                  decoration: const InputDecoration(labelText: 'Campaign', isDense: true),
                ),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      style: inlineOutlinedStyle(),
                      onPressed: () => Navigator.pop(sheetCtx, <String, String>{}),
                      child: const Text('Reset'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      style: inlineFilledStyle(),
                      onPressed: () {
                        final c = campaignCtrl.text.trim();
                        if (c.isEmpty) {
                          values.remove('campaign');
                        } else {
                          values['campaign'] = c;
                        }
                        Navigator.pop(sheetCtx, values..removeWhere((_, v) => v.isEmpty));
                      },
                      child: const Text('Apply'),
                    ),
                  ),
                ]),
              ]),
            ),
          ),
        );
      },
    ),
  );
}

/// CSV Lead Import sheet matching `LeadImportPage.tsx` (`/crm/import/template`, `/preview`, `/confirm`, `/batches`).
Future<bool?> showCrmLeadImportSheet(BuildContext context, ErpContext ctx, CrmLeadMeta meta) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetCtx) {
      var pipelineId = meta.pipelines.isNotEmpty ? '${meta.pipelines.first['id']}' : '';
      var distMode = 'default_rules';
      var distStrategy = 'round_robin';
      var targetSpId = meta.salespeople.isNotEmpty ? '${meta.salespeople.first['user_id'] ?? meta.salespeople.first['id']}' : '';
      final selectedSpIds = <String>{};
      final batchNameCtrl = TextEditingController();
      PlatformFile? file;
      var busy = false;
      String? error;
      Map<String, dynamic>? preview;
      Map<String, dynamic>? result;
      List<Map<String, dynamic>>? batches;

      Future<void> downloadTemplate() async {
        try {
          final dir = await getTemporaryDirectory();
          final out = File('${dir.path}/inhyma_crm_leads_template.csv');
          final r = await ctx.api.dio.get<List<int>>('/crm/import/template', options: Options(responseType: ResponseType.bytes));
          await out.writeAsBytes(r.data ?? const []);
          await OpenFilex.open(out.path, type: 'text/csv');
        } on DioException catch (e) {
          if (sheetCtx.mounted) showSnack(sheetCtx, ApiException.fromDio(e).message, error: true);
        }
      }

      return StatefulBuilder(
        builder: (sheetCtx, setS) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetCtx).size.height * 0.85,
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(sheetCtx).viewInsets.bottom),
              child: ListView(children: [
                Row(children: [
                  const Expanded(child: Text('Import CRM Leads (CSV)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                  TextButton.icon(
                    onPressed: busy ? null : downloadTemplate,
                    icon: const Icon(Icons.download_outlined, size: 18),
                    label: const Text('Template'),
                  ),
                ]),
                const SizedBox(height: 8),
                if (meta.pipelines.isNotEmpty)
                  DropdownButtonFormField<String>(
                    value: pipelineId.isEmpty ? null : pipelineId,
                    decoration: const InputDecoration(labelText: 'Target pipeline *', isDense: true),
                    items: [for (final p in meta.pipelines) DropdownMenuItem(value: '${p['id']}', child: Text('${p['name']}'))],
                    onChanged: busy ? null : (v) => setS(() => pipelineId = v ?? ''),
                  ),
                const SizedBox(height: 10),
                TextField(controller: batchNameCtrl, decoration: const InputDecoration(labelText: 'Batch name (optional)', isDense: true)),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: distMode,
                  decoration: const InputDecoration(labelText: 'Distribution mode', isDense: true),
                  items: const [
                    DropdownMenuItem(value: 'default_rules', child: Text('Default territory / round-robin rules')),
                    DropdownMenuItem(value: 'selected_reps', child: Text('Selected salespeople pool')),
                    DropdownMenuItem(value: 'single_salesperson', child: Text('Single salesperson')),
                    DropdownMenuItem(value: 'none', child: Text('Keep unassigned')),
                  ],
                  onChanged: busy ? null : (v) => setS(() => distMode = v ?? 'default_rules'),
                ),
                if (distMode == 'selected_reps' && meta.salespeople.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: distStrategy,
                    decoration: const InputDecoration(labelText: 'Pool strategy', isDense: true),
                    items: const [
                      DropdownMenuItem(value: 'round_robin', child: Text('Round Robin')),
                      DropdownMenuItem(value: 'least_active', child: Text('Least Active Leads')),
                    ],
                    onChanged: busy ? null : (v) => setS(() => distStrategy = v ?? 'round_robin'),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final sp in meta.salespeople)
                        FilterChip(
                          label: Text(salespersonLabel(sp)),
                          selected: selectedSpIds.contains('${sp['user_id'] ?? sp['id']}'),
                          onSelected: busy
                              ? null
                              : (on) => setS(() {
                                    final id = '${sp['user_id'] ?? sp['id']}';
                                    on ? selectedSpIds.add(id) : selectedSpIds.remove(id);
                                  }),
                        ),
                    ],
                  ),
                ],
                if (distMode == 'single_salesperson' && meta.salespeople.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: targetSpId.isEmpty ? null : targetSpId,
                    decoration: const InputDecoration(labelText: 'Assign all to salesperson', isDense: true),
                    items: [for (final sp in meta.salespeople) DropdownMenuItem(value: '${sp['user_id'] ?? sp['id']}', child: Text(salespersonLabel(sp)))],
                    onChanged: busy ? null : (v) => setS(() => targetSpId = v ?? ''),
                  ),
                ],
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  icon: const Icon(Icons.upload_file),
                  label: Text(file == null ? 'Pick CSV file' : file!.name, overflow: TextOverflow.ellipsis),
                  onPressed: busy
                      ? null
                      : () async {
                          final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['csv']);
                          if (f != null && f.path != null) {
                            setS(() {
                              file = f;
                              preview = null;
                              result = null;
                              error = null;
                            });
                          }
                        },
                ),
                if (error != null) ...[const SizedBox(height: 10), ErrorBanner(error!)],
                if (preview != null) ...[
                  const SizedBox(height: 10),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        'Preview — Total: ${preview!['total_rows'] ?? 0} · Valid new: ${preview!['valid_new_count'] ?? 0} · '
                        'Existing matched: ${preview!['existing_count'] ?? 0} · Errors: ${preview!['error_count'] ?? 0}',
                      ),
                    ),
                  ),
                ],
                if (result != null) ...[
                  const SizedBox(height: 10),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        'Imported — Created: ${result!['success_count'] ?? 0} · Assigned: ${result!['assigned_count'] ?? 0} · '
                        'Duplicates skipped: ${result!['duplicate_skipped_count'] ?? 0} · Failed: ${result!['failed_count'] ?? 0}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      style: inlineOutlinedStyle(),
                      onPressed: busy || file == null || pipelineId.isEmpty
                          ? null
                          : () async {
                              setS(() {
                                busy = true;
                                error = null;
                              });
                              try {
                                final form = FormData.fromMap({
                                  'pipeline_id': pipelineId,
                                  'file': await MultipartFile.fromFile(file!.path!, filename: file!.name),
                                });
                                final r = await ctx.api.dio.post('/crm/import/preview', data: form);
                                final data = r.data is Map ? (r.data['data'] ?? r.data) : r.data;
                                if (sheetCtx.mounted) setS(() => preview = Map<String, dynamic>.from(data as Map));
                              } on DioException catch (e) {
                                if (sheetCtx.mounted) setS(() => error = ApiException.fromDio(e).message);
                              } finally {
                                if (sheetCtx.mounted) setS(() => busy = false);
                              }
                            },
                      child: const Text('Preview CSV'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      style: inlineFilledStyle(),
                      onPressed: busy || file == null || pipelineId.isEmpty
                          ? null
                          : () async {
                              setS(() {
                                busy = true;
                                error = null;
                              });
                              try {
                                final form = FormData.fromMap({
                                  'pipeline_id': pipelineId,
                                  'auto_assign': distMode != 'none',
                                  'distribution_mode': distMode,
                                  if (batchNameCtrl.text.trim().isNotEmpty) 'batch_name': batchNameCtrl.text.trim(),
                                  if (distMode == 'selected_reps') 'distribution_strategy': distStrategy,
                                  if (distMode == 'selected_reps' && selectedSpIds.isNotEmpty)
                                    'selected_salesperson_ids': jsonEncode(selectedSpIds.toList()),
                                  if (distMode == 'single_salesperson' && targetSpId.isNotEmpty) 'target_salesperson_id': targetSpId,
                                  'file': await MultipartFile.fromFile(file!.path!, filename: file!.name),
                                });
                                final r = await ctx.api.dio.post('/crm/import/confirm', data: form);
                                final data = r.data is Map ? (r.data['data'] ?? r.data) : r.data;
                                if (sheetCtx.mounted) setS(() => result = Map<String, dynamic>.from(data as Map));
                              } on DioException catch (e) {
                                if (sheetCtx.mounted) setS(() => error = ApiException.fromDio(e).message);
                              } finally {
                                if (sheetCtx.mounted) setS(() => busy = false);
                              }
                            },
                      child: Text(result != null ? 'Imported' : 'Confirm Import'),
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: busy
                      ? null
                      : () async {
                          final list = await fetchLookup(ctx, '/crm/import/batches', query: {'limit': 15});
                          if (sheetCtx.mounted) setS(() => batches = list);
                        },
                  child: const Text('View Recent Import Batches'),
                ),
                if (batches != null)
                  if (batches!.isEmpty)
                    const Padding(padding: EdgeInsets.all(8), child: Center(child: Text(noDataText)))
                  else
                    for (final b in batches!)
                      ListTile(
                        dense: true,
                        title: Text('${b['batch_name'] ?? b['file_name'] ?? 'Batch'}'),
                        subtitle: Text('Created: ${b['success_count'] ?? 0} · Skipped: ${b['duplicate_skipped_count'] ?? 0} · Failed: ${b['failed_count'] ?? 0}'),
                        trailing: Text(Fmt.date(b['created_at'])),
                      ),
                const SizedBox(height: 8),
                FilledButton.tonal(
                  onPressed: () => Navigator.pop(sheetCtx, result != null),
                  child: Text(result != null ? 'Done' : 'Close'),
                ),
              ]),
            ),
          ),
        ),
      );
    },
  );
}
