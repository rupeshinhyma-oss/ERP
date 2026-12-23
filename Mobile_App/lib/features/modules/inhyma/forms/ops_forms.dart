import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/widgets/common.dart';
import '../../../../core/widgets/form_kit.dart';
import '../../../../core/widgets/lookup_kit.dart';
import '../../../../core/widgets/module_widgets.dart';
import '../../../auth/state/session_state.dart';
import '../technical_tasks_helpers.dart';
import 'sales_forms.dart';

const _warehouses = {'Mumbai': 'Mumbai', 'Ahmedabad': 'Ahmedabad', 'Indore': 'Indore'};

List<Map<String, dynamic>> _mapList(dynamic raw) =>
    (raw is List ? raw : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

/// New stock transfer (POST /inventory/stock-transfer): from / to warehouse, date-time, status, products.
class StockTransferFormScreen extends StatefulWidget {
  const StockTransferFormScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<StockTransferFormScreen> createState() => _StockTransferFormScreenState();
}

class _StockTransferFormScreenState extends State<StockTransferFormScreen> {
  String from = 'Mumbai';
  String to = 'Ahmedabad';
  String status = 'Pending';
  final remarks = TextEditingController();
  final lines = <SaleLine>[];
  final Map<SaleLine, String> categories = {};

  @override
  void dispose() {
    remarks.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (from == to) throw ApiException(message: 'From and To warehouse must be different.');
    if (lines.isEmpty) throw ApiException(message: 'Add at least one product.');
    final items = [
      for (final l in lines)
        {
          'product_name': l.name,
          'product_code': l.code ?? '-',
          'category': categories[l] ?? 'Machines',
          'quantity': l.qty,
          'uom': l.uom ?? 'NOS',
          'rate': l.rate,
          'amount': l.qty * l.rate,
        }
    ];
    await widget.ctx.api.post('/inventory/stock-transfer', body: {
      'transfer_date': DateFormat('dd-MM-yyyy hh:mm a').format(DateTime.now()),
      'from_warehouse': from,
      'to_warehouse': to,
      'status': status,
      'added_by': widget.ctx.profile?.bestName,
      'total_amount': items.fold<double>(0, (s, i) => s + (i['amount'] as double)),
      if (FormKit.v(remarks) != null) 'remarks': FormKit.v(remarks),
      'items': items,
    });
  }

  @override
  Widget build(BuildContext context) => FormPage(
        title: 'New stock transfer',
        saveLabel: 'Create transfer',
        onSave: _save,
        children: [
          FormKit.dropdown<String>('From warehouse', from, _warehouses, (v) => setState(() => from = v ?? from), required: true),
          FormKit.dropdown<String>('To warehouse', to, _warehouses, (v) => setState(() => to = v ?? to), required: true),
          FormKit.dropdown<String>('Status', status, const {'Pending': 'Pending (move stock later)', 'Received': 'Received (move stock now)'}, (v) => setState(() => status = v ?? status)),
          FormKit.section('Products'),
          SaleLinesEditor(ctx: widget.ctx, lines: lines, onChanged: () => setState(() {})),
          FormKit.text(remarks, 'Remarks', lines: 2),
        ],
      );
}

// ============================================================================
// Technician Operations: Create Outward Gatepass
// ============================================================================

class _GpItemDraft {
  _GpItemDraft();

  String? productId;
  String productName = '';
  String productCode = '';
  String uom = 'NOS';
  double qty = 1;
  double rate = 0;
}

/// Issue Outward Spare Parts Gatepass (`POST /technician-operations/gatepasses`).
class CreateGatepassScreen extends StatefulWidget {
  const CreateGatepassScreen({super.key, required this.ctx});
  final ErpContext ctx;

  @override
  State<CreateGatepassScreen> createState() => _CreateGatepassScreenState();
}

class _CreateGatepassScreenState extends State<CreateGatepassScreen> {
  final _techName = TextEditingController();
  final _techMobile = TextEditingController();
  final _customer = TextEditingController();
  final _machineModel = TextEditingController();
  final _serial = TextEditingController();
  final _purpose = TextEditingController(text: 'Field Service Call');
  final _notes = TextEditingController();

  String? _warehouse;
  String? _taskId;
  String? _techId;
  String? _companyId;
  String? _machineId;
  String? _warrantyMsg;
  bool _warrantyCovered = false;
  bool _checkingWarranty = false;
  bool _loadingLookups = true;

  List<Map<String, dynamic>> _warehousesList = const [];
  List<Map<String, dynamic>> _tasks = const [];
  List<Map<String, dynamic>> _technicians = const [];
  List<Map<String, dynamic>> _companies = const [];
  List<Map<String, dynamic>> _machines = const [];
  List<Map<String, dynamic>> _spareParts = const [];
  List<Map<String, dynamic>> _serials = const [];

  final List<_GpItemDraft> _items = [_GpItemDraft()];

  @override
  void initState() {
    super.initState();
    _loadLookups();
  }

  @override
  void dispose() {
    for (final c in [_techName, _techMobile, _customer, _machineModel, _serial, _purpose, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadLookups() async {
    try {
      final d = await widget.ctx.api.get('/technician-operations/lookups');
      if (!mounted || d is! Map) return;
      final whs = _mapList(d['warehouses']);
      final primary = whs.cast<Map<String, dynamic>?>().firstWhere((w) => w?['is_primary'] == true, orElse: () => whs.isEmpty ? null : whs.first);
      setState(() {
        _warehousesList = whs;
        _warehouse ??= primary?['name']?.toString();
        _tasks = _mapList(d['technical_tasks']);
        _technicians = _mapList(d['technicians']);
        _companies = _mapList(d['companies']);
        _machines = _mapList(d['machines']);
        _spareParts = _mapList(d['spare_parts']);
        _serials = _mapList(d['serial_registry']);
      });
    } on ApiException {
      // allow free-text entry even if lookups fail
    } finally {
      if (mounted) setState(() => _loadingLookups = false);
    }
  }

  double? _availableStock(String? productId) {
    final wh = (_warehouse ?? '').trim();
    if (productId == null || productId.isEmpty || wh.isEmpty) return null;
    for (final sp in _spareParts) {
      if ('${sp['id']}' == productId) {
        final stockMap = sp['stock_by_warehouse'];
        if (stockMap is Map) return Fmt.num_(stockMap[wh]) ?? 0;
        return 0;
      }
    }
    return null;
  }

  Future<void> _checkSerial([String? override]) async {
    final s = (override ?? _serial.text).trim();
    if (s.isEmpty) return;
    setState(() => _checkingWarranty = true);
    try {
      final d = await widget.ctx.api.get('/technician-operations/warranty/validate', query: {'serial': s});
      if (!mounted || d is! Map) return;
      setState(() {
        final covered = d['is_covered'] == true;
        final reg = d['is_registered'] == true;
        _warrantyCovered = covered;
        if (d['company_name'] != null && _customer.text.trim().isEmpty) {
          _customer.text = '${d['company_name']}';
        }
        if (d['machine_model'] != null && _machineModel.text.trim().isEmpty) {
          _machineModel.text = '${d['machine_model']}';
        }
        if (covered) {
          _warrantyMsg = 'UNDER WARRANTY (${d['machine_model'] ?? ''} · ${d['company_name'] ?? ''}). Spare parts eligible for FOC warranty.';
        } else if (reg) {
          _warrantyMsg = 'Warranty EXPIRED on ${Fmt.date(d['warranty_end_date'])}. Consumed parts require a Sales Order.';
        } else {
          _warrantyMsg = 'Serial not registered. Consumed parts will be chargeable.';
        }
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _warrantyMsg = e.message);
    } finally {
      if (mounted) setState(() => _checkingWarranty = false);
    }
  }

  void _applyTask(Map<String, dynamic> tk) {
    setState(() {
      _taskId = tk['id']?.toString();
      if ('${tk['task_allotted_to'] ?? ''}'.trim().isNotEmpty) {
        _techName.text = '${tk['task_allotted_to']}';
        final match = _technicians.cast<Map<String, dynamic>?>().firstWhere(
              (t) => '${t?['name'] ?? ''}'.toLowerCase() == _techName.text.trim().toLowerCase(),
              orElse: () => null,
            );
        _techId = match?['id']?.toString();
        if (match?['mobile'] != null) _techMobile.text = '${match!['mobile']}';
      }
      if ('${tk['company_name'] ?? ''}'.trim().isNotEmpty) {
        _customer.text = '${tk['company_name']}';
      }
      if ('${tk['machine_model'] ?? ''}'.trim().isNotEmpty) {
        _machineModel.text = '${tk['machine_model']}';
      }
      if ('${tk['serial_number'] ?? ''}'.trim().isNotEmpty) {
        _serial.text = '${tk['serial_number']}';
      }
      final desc = '${tk['task_description'] ?? ''}'.trim();
      _purpose.text = desc.isNotEmpty ? desc : 'Field Service Task ${tk['task_number'] ?? ''}';
    });
    if ('${tk['serial_number'] ?? ''}'.trim().isNotEmpty) {
      _checkSerial('${tk['serial_number']}');
    }
  }

  Future<void> _pickPart(int index) async {
    final resolvedMachine = _machineId ??
        _machines.cast<Map<String, dynamic>?>().firstWhere(
              (m) => '${m?['product_name'] ?? ''}'.toLowerCase() == _machineModel.text.trim().toLowerCase(),
              orElse: () => null,
            )?['id']?.toString();

    final sorted = [..._spareParts];
    if (resolvedMachine != null && resolvedMachine.isNotEmpty) {
      sorted.sort((a, b) {
        final ac = (a['compatible_machine_ids'] as List? ?? const []).map((e) => '$e').contains(resolvedMachine) ? 0 : 1;
        final bc = (b['compatible_machine_ids'] as List? ?? const []).map((e) => '$e').contains(resolvedMachine) ? 0 : 1;
        return ac.compareTo(bc);
      });
    }

    final picked = await showSearchPicker(
      context,
      title: 'Select spare part',
      rows: sorted,
      labelOf: (sp) {
        final compat = resolvedMachine != null && (sp['compatible_machine_ids'] as List? ?? const []).map((e) => '$e').contains(resolvedMachine);
        final avail = _availableStock('${sp['id']}');
        return [
          if (compat) '[Compatible]',
          '${sp['product_name'] ?? ''}',
          if ('${sp['product_code'] ?? ''}'.isNotEmpty) '(${sp['product_code']})',
          if (avail != null) '· Stock ${Fmt.qty(avail)} ${sp['uom'] ?? ''}',
        ].join(' ');
      },
    );
    if (picked == null || !mounted) return;
    setState(() {
      final row = _items[index];
      row.productId = picked['id']?.toString();
      row.productName = '${picked['product_name'] ?? ''}';
      row.productCode = '${picked['product_code'] ?? ''}';
      row.uom = '${picked['uom'] ?? 'NOS'}';
      row.rate = Fmt.num_(picked['unit_rate']) ?? 0;
    });
  }

  Future<void> _save() async {
    if (_techName.text.trim().isEmpty) {
      throw ApiException(message: 'Technician name is required.');
    }
    if (_warehousesList.isNotEmpty && (_warehouse ?? '').trim().isEmpty) {
      throw ApiException(message: 'Select the dispatch warehouse.');
    }
    final valid = _items.where((i) => i.productName.trim().isNotEmpty && i.qty > 0).toList();
    if (valid.isEmpty) {
      throw ApiException(message: 'Add at least one spare part with quantity > 0.');
    }
    // Stock validation matching web
    final requestedByProd = <String, ({String name, double qty})>{};
    for (final it in valid) {
      if (it.productId != null && it.productId!.isNotEmpty) {
        final prev = requestedByProd[it.productId!];
        requestedByProd[it.productId!] = (name: it.productName, qty: (prev?.qty ?? 0) + it.qty);
      }
    }
    for (final entry in requestedByProd.entries) {
      final avail = _availableStock(entry.key);
      if (avail != null && entry.value.qty > avail + 1e-6) {
        throw ApiException(message: 'Insufficient stock in "$_warehouse" for "${entry.value.name}": available ${Fmt.qty(avail)}, requested ${Fmt.qty(entry.value.qty)}.');
      }
    }

    final matchedTech = _technicians.cast<Map<String, dynamic>?>().firstWhere(
          (t) => t?['id'] == _techId || '${t?['name'] ?? ''}'.toLowerCase() == _techName.text.trim().toLowerCase(),
          orElse: () => null,
        );
    final matchedComp = _companies.cast<Map<String, dynamic>?>().firstWhere(
          (c) => c?['id'] == _companyId || '${c?['company_name'] ?? ''}'.toLowerCase() == _customer.text.trim().toLowerCase(),
          orElse: () => null,
        );

    await widget.ctx.api.post('/technician-operations/gatepasses', body: {
      'technician_id': matchedTech?['id'],
      'technician_name': _techName.text.trim(),
      'technician_mobile': _techMobile.text.trim().isNotEmpty ? _techMobile.text.trim() : matchedTech?['mobile'],
      if (_taskId != null) 'technical_task_id': _taskId,
      if (matchedComp?['id'] != null) 'company_id': matchedComp!['id'],
      if ((_warehouse ?? '').trim().isNotEmpty) 'warehouse_name': _warehouse!.trim(),
      if (_customer.text.trim().isNotEmpty) 'customer_name': _customer.text.trim(),
      if (_machineModel.text.trim().isNotEmpty) 'machine_model': _machineModel.text.trim(),
      if (_serial.text.trim().isNotEmpty) 'machine_serial_number': _serial.text.trim(),
      'purpose': _purpose.text.trim().isNotEmpty ? _purpose.text.trim() : 'Field Service Call',
      if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
      'items': [
        for (final i in valid)
          {
            if (i.productId != null && i.productId!.isNotEmpty) 'product_id': i.productId,
            'product_name': i.productName.trim(),
            if (i.productCode.trim().isNotEmpty) 'product_code': i.productCode.trim(),
            'uom': i.uom.trim().isEmpty ? 'NOS' : i.uom.trim(),
            'quantity_issued': i.qty,
            if (i.rate > 0) 'unit_rate': i.rate,
          }
      ],
    });
  }

  @override
  Widget build(BuildContext context) {
    final whOpts = {for (final w in _warehousesList) '${w['name']}': '${w['name']}${w['is_primary'] == true ? ' (Primary)' : ''}'};
    return FormPage(
      title: 'Issue outward gatepass',
      saveLabel: 'Create & issue gatepass',
      onSave: _save,
      children: [
        if (_loadingLookups) const Padding(padding: EdgeInsets.only(bottom: 10), child: LinearProgressIndicator(minHeight: 2)),
        if (whOpts.isNotEmpty)
          FormKit.dropdown<String>(
            'Dispatch warehouse',
            _warehouse,
            whOpts,
            (v) => setState(() => _warehouse = v),
            required: true,
          ),
        if (_tasks.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: OutlinedButton.icon(
              icon: const Icon(Icons.build_outlined, size: 18),
              label: Text(_taskId == null ? 'Link open technical task (auto-fill)' : 'Change linked technical task'),
              onPressed: () async {
                final picked = await showSearchPicker(
                  context,
                  title: 'Technical tasks',
                  rows: _tasks,
                  labelOf: (tk) => '${tk['task_number'] ?? 'Task'} — ${tk['company_name'] ?? ''}${tk['serial_number'] != null ? ' (SN: ${tk['serial_number']})' : ''}',
                );
                if (picked != null && mounted) _applyTask(picked);
              },
            ),
          ),
        FormKit.section('Technician & customer'),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: FormKit.text(
              _techName,
              'Technician name',
              required: true,
              onChanged: (_) => _techId = null,
            ),
          ),
          if (_technicians.isNotEmpty)
            IconButton(
              tooltip: 'Pick technician',
              icon: const Icon(Icons.engineering_outlined),
              onPressed: () async {
                final picked = await showSearchPicker(context, title: 'Technicians', rows: _technicians);
                if (picked != null && mounted) {
                  setState(() {
                    _techId = picked['id']?.toString();
                    _techName.text = '${picked['name'] ?? ''}';
                    if (picked['mobile'] != null) _techMobile.text = '${picked['mobile']}';
                  });
                }
              },
            ),
        ]),
        FormKit.text(_techMobile, 'Technician mobile', keyboard: TextInputType.phone),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: FormKit.text(_customer, 'Customer company', onChanged: (_) => _companyId = null)),
          if (_companies.isNotEmpty)
            IconButton(
              tooltip: 'Pick company',
              icon: const Icon(Icons.business_outlined),
              onPressed: () async {
                final picked = await showSearchPicker(context, title: 'Companies', rows: _companies);
                if (picked != null && mounted) {
                  setState(() {
                    _companyId = picked['id']?.toString();
                    _customer.text = '${picked['company_name'] ?? ''}';
                  });
                }
              },
            ),
        ]),
        FormKit.section('Machine & serial'),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: FormKit.text(_machineModel, 'Machine model', onChanged: (_) => _machineId = null)),
          if (_machines.isNotEmpty)
            IconButton(
              tooltip: 'Pick machine',
              icon: const Icon(Icons.precision_manufacturing_outlined),
              onPressed: () async {
                final picked = await showSearchPicker(context, title: 'Machines', rows: _machines);
                if (picked != null && mounted) {
                  setState(() {
                    _machineId = picked['id']?.toString();
                    _machineModel.text = '${picked['product_name'] ?? ''}';
                  });
                }
              },
            ),
        ]),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: FormKit.text(_serial, 'Machine serial number')),
          if (_serials.isNotEmpty)
            IconButton(
              tooltip: 'Pick serial',
              icon: const Icon(Icons.qr_code_scanner),
              onPressed: () async {
                final picked = await showSearchPicker(
                  context,
                  title: 'Registered serials',
                  rows: _serials,
                  labelOf: (s) => '${s['serial_number'] ?? ''} · ${s['machine_model'] ?? ''} · ${s['company_name'] ?? ''}',
                );
                if (picked != null && mounted) {
                  setState(() {
                    _serial.text = '${picked['serial_number'] ?? ''}';
                    if ('${picked['company_name'] ?? ''}'.isNotEmpty && _customer.text.trim().isEmpty) _customer.text = '${picked['company_name']}';
                    if ('${picked['machine_model'] ?? ''}'.isNotEmpty && _machineModel.text.trim().isEmpty) _machineModel.text = '${picked['machine_model']}';
                  });
                  _checkSerial(_serial.text);
                }
              },
            ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: OutlinedButton(
              style: inlineOutlinedStyle(minimumSize: const Size(76, 44)),
              onPressed: _checkingWarranty ? null : () => _checkSerial(),
              child: _checkingWarranty ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Check'),
            ),
          ),
        ]),
        if (_warrantyMsg != null)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: (_warrantyCovered ? AppColors.success : AppColors.warning).withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _warrantyCovered ? AppColors.success : AppColors.warning),
            ),
            child: Text(_warrantyMsg!, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: _warrantyCovered ? AppColors.success : AppColors.warning)),
          ),
        FormKit.text(_purpose, 'Purpose / task description', required: true),
        FormKit.text(_notes, 'Notes / remarks', lines: 2),
        Row(children: [
          const Expanded(child: Text('Spare parts to issue *', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
          TextButton.icon(
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add part'),
            onPressed: () => setState(() => _items.add(_GpItemDraft())),
          ),
        ]),
        for (var idx = 0; idx < _items.length; idx++) _buildPartCard(idx),
      ],
    );
  }

  Widget _buildPartCard(int idx) {
    final item = _items[idx];
    final avail = _availableStock(item.productId);
    final over = avail != null && item.qty > avail + 1e-6;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: TextFormField(
                key: ValueKey('gp_part_name_${idx}_${item.productId}_${item.productName}'),
                initialValue: item.productName,
                decoration: const InputDecoration(labelText: 'Spare part name *', isDense: true),
                onChanged: (v) {
                  item.productName = v;
                  item.productId = null;
                },
              ),
            ),
            if (_spareParts.isNotEmpty)
              IconButton(
                tooltip: 'Browse spare parts',
                icon: const Icon(Icons.inventory_2_outlined),
                onPressed: () => _pickPart(idx),
              ),
            if (_items.length > 1)
              IconButton(
                tooltip: 'Remove row',
                icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                onPressed: () => setState(() => _items.removeAt(idx)),
              ),
          ]),
          if (avail != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Available in ${_warehouse ?? 'warehouse'}: ${Fmt.qty(avail)} ${item.uom}',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: over ? AppColors.danger : AppColors.success),
              ),
            ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TextFormField(
                key: ValueKey('gp_part_code_${idx}_${item.productId}'),
                initialValue: item.productCode,
                decoration: const InputDecoration(labelText: 'Code', isDense: true),
                onChanged: (v) => item.productCode = v,
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 84,
              child: TextFormField(
                key: ValueKey('gp_part_qty_${idx}_${item.productId}'),
                initialValue: '${item.qty}',
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Qty *', isDense: true),
                onChanged: (v) => setState(() => item.qty = double.tryParse(v.trim()) ?? 0),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 96,
              child: TextFormField(
                key: ValueKey('gp_part_rate_${idx}_${item.productId}'),
                initialValue: item.rate > 0 ? '${item.rate}' : '',
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Rate ₹', isDense: true),
                onChanged: (v) => item.rate = double.tryParse(v.trim()) ?? 0,
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

// ============================================================================
// Gatepass Parts Return & Reconciliation
// ============================================================================

/// Record what came back on a technician gatepass (`POST /technician-operations/gatepasses/{id}/return`):
/// return gatepass number, auto-calculated remaining consumed qty, returned+consumed <= issued validation,
/// warranty FOC checkbox, defective quarantine & SO-required warnings.
Future<bool> recordGatepassReturn(BuildContext context, ErpContext ctx, Map<String, dynamic> gatepass) async {
  final items = _mapList(gatepass['items']);
  final gpNo = '${gatepass['gatepass_number'] ?? ''}';
  final defaultReturnNo = '${gatepass['return_gatepass_number'] ?? ''}'.trim().isNotEmpty
      ? '${gatepass['return_gatepass_number']}'
      : 'RGP-TECH-${DateTime.now().year}-${gpNo.split('-').last}';

  final returnGpNoCtrl = TextEditingController(text: defaultReturnNo);
  final notes = TextEditingController();
  final returned = <String, TextEditingController>{};
  final consumed = <String, TextEditingController>{};
  final status = <String, String>{};
  final warranty = <String, bool>{};

  for (final i in items) {
    final id = '${i['id']}';
    final issued = Fmt.num_(i['quantity_issued']) ?? 0;
    final prevRet = Fmt.num_(i['quantity_returned']) ?? 0;
    final prevCons = Fmt.num_(i['quantity_consumed']) ?? 0;
    final rem = (issued - (prevRet + prevCons)).clamp(0, issued).toDouble();
    returned[id] = TextEditingController(text: prevRet > 0 ? '$prevRet' : '$rem');
    consumed[id] = TextEditingController(text: prevCons > 0 ? '$prevCons' : '0');
    final st = '${i['item_status'] ?? ''}';
    status[id] = (st.isNotEmpty && st != 'ISSUED') ? st : 'RETURNED_GOOD';
    warranty[id] = i['is_warranty_covered'] == true || gatepass['is_warranty_service'] == true;
  }

  String? validationError() {
    for (final i in items) {
      final id = '${i['id']}';
      final issued = Fmt.num_(i['quantity_issued']) ?? 0;
      final ret = double.tryParse(returned[id]!.text.trim()) ?? 0;
      final cons = double.tryParse(consumed[id]!.text.trim()) ?? 0;
      if (ret < 0 || cons < 0) return 'Negative quantities are not allowed for "${i['product_name']}".';
      if (ret + cons > issued + 1e-6) {
        return 'Returned (${Fmt.qty(ret)}) + Consumed (${Fmt.qty(cons)}) cannot exceed Issued (${Fmt.qty(issued)}) for "${i['product_name']}".';
      }
    }
    return null;
  }

  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) {
        final err = validationError();
        final hasDefective = items.any((i) {
          final id = '${i['id']}';
          return (double.tryParse(returned[id]!.text.trim()) ?? 0) > 0 && status[id] == 'RETURNED_DEFECTIVE';
        });
        final needsSo = items.any((i) {
          final id = '${i['id']}';
          return (double.tryParse(consumed[id]!.text.trim()) ?? 0) > 0 && warranty[id] != true;
        });

        return SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Return for $gpNo', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 10),
                TextField(controller: returnGpNoCtrl, decoration: const InputDecoration(labelText: 'Return gatepass number', isDense: true)),
                const SizedBox(height: 8),
                for (final i in items) ...[
                  const Divider(),
                  Text('${i['product_name']} (issued ${Fmt.qty(i['quantity_issued'])} ${i['uom'] ?? ''})', style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: returned['${i['id']}'],
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Returned', isDense: true),
                        onChanged: (v) {
                          final issued = Fmt.num_(i['quantity_issued']) ?? 0;
                          final val = double.tryParse(v.trim()) ?? 0;
                          if (val >= 0 && val <= issued) {
                            consumed['${i['id']}']!.text = '${(issued - val).clamp(0, issued)}';
                          }
                          setS(() {});
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: consumed['${i['id']}'],
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Consumed', isDense: true),
                        onChanged: (_) => setS(() {}),
                      ),
                    ),
                  ]),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: warranty['${i['id']}'] ?? false,
                    title: const Text('Warranty FOC?', style: TextStyle(fontSize: 13)),
                    onChanged: (v) => setS(() => warranty['${i['id']}'] = v ?? false),
                  ),
                  DropdownButtonFormField<String>(
                    value: status['${i['id']}'],
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Item status', isDense: true),
                    items: const [
                      DropdownMenuItem(value: 'RETURNED_GOOD', child: Text('Returned – good')),
                      DropdownMenuItem(value: 'RETURNED_DEFECTIVE', child: Text('Returned – defective')),
                      DropdownMenuItem(value: 'CONSUMED_BILLED', child: Text('Consumed – to bill')),
                      DropdownMenuItem(value: 'CONSUMED_WARRANTY', child: Text('Consumed – warranty FOC')),
                    ],
                    onChanged: (v) => setS(() => status['${i['id']}'] = v ?? 'RETURNED_GOOD'),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(controller: notes, minLines: 1, maxLines: 3, decoration: const InputDecoration(labelText: 'Return remarks / condition')),
                if (err != null) ...[const SizedBox(height: 10), ErrorBanner(err)],
                if (hasDefective)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: AppColors.info.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                      child: const Text('Defective Return Quarantine: Defective items are logged for inspection and NOT returned to saleable stock.',
                          style: TextStyle(fontSize: 12, color: AppColors.info)),
                    ),
                  ),
                if (needsSo)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                      child: const Text('Sales Order Required: Consumed non-warranty parts require a linked Sales Order to reconcile.',
                          style: TextStyle(fontSize: 12, color: AppColors.warning)),
                    ),
                  ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: err != null ? null : () => Navigator.pop(c, true),
                  child: const Text('Save return & reconcile'),
                ),
              ]),
            ),
          ),
        );
      },
    ),
  );

  final body = {
    if (returnGpNoCtrl.text.trim().isNotEmpty) 'return_gatepass_number': returnGpNoCtrl.text.trim(),
    if (notes.text.trim().isNotEmpty) 'notes': notes.text.trim(),
    'items': [
      for (final i in items)
        {
          'item_id': '${i['id']}',
          'quantity_returned': double.tryParse(returned['${i['id']}']!.text.trim()) ?? 0,
          'quantity_consumed': double.tryParse(consumed['${i['id']}']!.text.trim()) ?? 0,
          'item_status': status['${i['id']}'],
          'is_warranty_covered': warranty['${i['id']}'] == true || status['${i['id']}'] == 'CONSUMED_WARRANTY',
        }
    ],
  };

  returnGpNoCtrl.dispose();
  for (final c in [...returned.values, ...consumed.values, notes]) {
    c.dispose();
  }
  if (ok != true) return false;
  try {
    await ctx.api.post('/technician-operations/gatepasses/${gatepass['id']}/return', body: body);
    if (context.mounted) showSnack(context, 'Return processed and gatepass reconciled.');
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
}

// ============================================================================
// Gatepass Link Sales Order + Draft SO Viewer + Pre-filled Create SO + Slip
// ============================================================================

/// Link an existing Sales Order (via picker OR manual order number entry) + optional notes.
Future<bool> linkGatepassSaleOrder(BuildContext context, ErpContext ctx, Map<String, dynamic> gatepass) async {
  final soCtrl = TextEditingController(text: '${gatepass['so_number'] ?? ''}');
  final notesCtrl = TextEditingController();

  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Link Sales Order · ${gatepass['gatepass_number'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: TextField(controller: soCtrl, decoration: const InputDecoration(labelText: 'Sales order number *', isDense: true))),
              IconButton(
                tooltip: 'Browse sales orders',
                icon: const Icon(Icons.search),
                onPressed: () async {
                  final picked = await showModalBottomSheet<Map<String, dynamic>>(
                    context: c,
                    isScrollControlled: true,
                    showDragHandle: true,
                    builder: (_) => _OrderPicker(ctx: ctx, hint: '${gatepass['customer_name'] ?? ''}'),
                  );
                  if (picked != null) soCtrl.text = '${picked['order_no'] ?? ''}';
                },
              ),
            ]),
            const SizedBox(height: 12),
            TextField(controller: notesCtrl, decoration: const InputDecoration(labelText: 'Notes / reference', isDense: true)),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                if (soCtrl.text.trim().length < 2) return;
                Navigator.pop(c, true);
              },
              child: const Text('Link SO & close reconciliation'),
            ),
          ]),
        ),
      ),
    ),
  );

  final soNo = soCtrl.text.trim();
  final note = notesCtrl.text.trim();
  soCtrl.dispose();
  notesCtrl.dispose();
  if (ok != true || soNo.isEmpty) return false;
  try {
    await ctx.api.post('/technician-operations/gatepasses/${gatepass['id']}/link-so', body: {
      'sales_order_number': soNo,
      if (note.isNotEmpty) 'notes': note,
    });
    if (context.mounted) showSnack(context, 'Sales Order $soNo linked.');
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
}

/// Opens pre-filled `SaleOrderFormScreen` from `GET /technician-operations/gatepasses/{id}/draft-so`.
Future<bool> createSaleOrderFromGatepass(BuildContext context, ErpContext ctx, Map<String, dynamic> gatepass, [Map<String, dynamic>? draftData]) async {
  try {
    final draft = draftData ??
        Map<String, dynamic>.from(await ctx.api.get('/technician-operations/gatepasses/${gatepass['id']}/draft-so') as Map);
    if (!context.mounted) return false;
    final seed = <String, dynamic>{
      'company_name': draft['customer_name'] ?? gatepass['customer_name'],
      'buyer_name': draft['customer_name'] ?? gatepass['customer_name'],
      'buyer_id': draft['company_id'],
      'warehouse': draft['warehouse_name'] ?? gatepass['warehouse_name'],
      'city': draft['city'],
      'state': draft['state'],
      'billing_address': draft['billing_address'],
      'shipping_address': draft['shipping_address'],
      'booking_remarks': 'Consumed spare parts from Gatepass ${draft['gatepass_number'] ?? gatepass['gatepass_number']}',
      'items': _mapList(draft['items_to_bill']),
    };
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => SaleOrderFormScreen(
          ctx: ctx,
          duplicateFrom: seed,
          gatepassId: '${draft['gatepass_id'] ?? gatepass['id']}',
        ),
      ),
    );
    return ok == true;
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
}

/// Shows Draft Sales Order breakdown (`GET /gatepasses/{id}/draft-so`) with copy, Create SO & Link SO.
Future<bool> showDraftSOSheet(
  BuildContext context,
  ErpContext ctx,
  Map<String, dynamic> gatepass, {
  required bool canCreateSO,
  required bool canLinkSO,
}) async {
  late Map<String, dynamic> draft;
  try {
    draft = Map<String, dynamic>.from(await ctx.api.get('/technician-operations/gatepasses/${gatepass['id']}/draft-so') as Map);
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
  if (!context.mounted) return false;

  final items = _mapList(draft['items_to_bill']);
  final action = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: DraggableScrollableSheet(
        initialChildSize: 0.72,
        maxChildSize: 0.92,
        minChildSize: 0.45,
        expand: false,
        builder: (_, sc) => Column(children: [
          Expanded(
            child: ListView(controller: sc, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
              Text('Draft Sales Order · ${draft['gatepass_number'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 8),
              if ('${draft['message'] ?? ''}'.isNotEmpty)
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: AppColors.info.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                  child: Text('${draft['message']}', style: const TextStyle(fontSize: 12.5, color: AppColors.info)),
                ),
              const SizedBox(height: 10),
              DetailSection(title: 'Customer & equipment', rows: [
                ('Customer', Fmt.text(draft['customer_name'])),
                ('Warehouse', Fmt.text(draft['warehouse_name'])),
                ('Location', [draft['city'], draft['state']].where((e) => e != null && '$e'.isNotEmpty).join(', ')),
                ('Machine model', Fmt.text(draft['machine_model'])),
                ('Serial number', Fmt.text(draft['machine_serial_number'])),
              ]),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Items to bill (${items.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
                    for (final it in items) ...[
                      const Divider(height: 16),
                      Row(children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${it['product_name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
                            Text(
                              [
                                '${it['quantity'] ?? ''} ${it['uom'] ?? ''}',
                                '@ ${Fmt.money(it['unit_rate'])}',
                                if (it['hsn_code'] != null) 'HSN ${it['hsn_code']}',
                                if (it['gst_percent'] != null) 'GST ${it['gst_percent']}%',
                              ].join(' · '),
                              style: const TextStyle(fontSize: 12, color: AppColors.slate500),
                            ),
                          ]),
                        ),
                        Text(Fmt.money(it['line_total']), style: const TextStyle(fontWeight: FontWeight.w700)),
                      ]),
                    ],
                    const Divider(height: 18),
                    Row(children: [
                      const Expanded(child: Text('Estimated subtotal (excl. GST)', style: TextStyle(fontWeight: FontWeight.w700))),
                      Text(Fmt.money(draft['estimated_subtotal']), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
                    ]),
                  ]),
                ),
              ),
            ]),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.slate200))),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (canCreateSO && draft['so_created'] != true)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: FilledButton.icon(
                    icon: const Icon(Icons.shopping_cart_outlined, size: 18),
                    label: const Text('Create Sales Order (Pre-filled)'),
                    onPressed: () => Navigator.pop(c, 'create_so'),
                  ),
                ),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.copy_outlined, size: 18),
                    label: const Text('Copy draft'),
                    onPressed: () {
                      final txt = 'Sales Order Draft for ${draft['customer_name']}\nGatepass: ${draft['gatepass_number']}\n'
                          '${items.map((it) => '- ${it['product_name']}: ${it['quantity']} ${it['uom']} @ ₹${it['unit_rate']} = ₹${it['line_total']}').join('\n')}\n'
                          'Estimated Subtotal: ₹${draft['estimated_subtotal']}';
                      Clipboard.setData(ClipboardData(text: txt));
                      showSnack(c, 'Draft SO copied to clipboard.');
                    },
                  ),
                ),
                if (canLinkSO && draft['so_created'] != true) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      icon: const Icon(Icons.link, size: 18),
                      label: const Text('Link SO'),
                      onPressed: () => Navigator.pop(c, 'link_so'),
                    ),
                  ),
                ],
              ]),
            ]),
          ),
        ]),
      ),
    ),
  );

  if (!context.mounted) return false;
  if (action == 'create_so') return createSaleOrderFromGatepass(context, ctx, gatepass, draft);
  if (action == 'link_so') return linkGatepassSaleOrder(context, ctx, gatepass);
  return false;
}

/// Shareable / printable Outward & Return Gatepass reconciliation voucher preview.
Future<void> showGatepassSlipSheet(BuildContext context, Map<String, dynamic> gp) async {
  final items = _mapList(gp['items']);
  final slipText = StringBuffer()
    ..writeln('TECHNICIAN SPARE PARTS GATEPASS')
    ..writeln('${gp['gatepass_number']} | Status: ${gp['status']}')
    ..writeln('Issue Date: ${Fmt.date(gp['issue_date'])} | Warehouse: ${gp['warehouse_name'] ?? '-'}')
    ..writeln('Technician: ${gp['technician_name']} ${gp['technician_mobile'] != null ? '(${gp['technician_mobile']})' : ''}')
    ..writeln('Customer: ${gp['customer_name'] ?? '-'}')
    ..writeln('Machine / Serial: ${gp['machine_model'] ?? '-'} / ${gp['machine_serial_number'] ?? '-'}')
    ..writeln('Warranty: ${gp['is_warranty_service'] == true ? 'YES (FOC Warranty)' : 'NO (Chargeable)'}')
    ..writeln('Linked SO: ${gp['so_number'] ?? (gp['so_required'] == true ? 'PENDING SO' : 'N/A')}')
    ..writeln('Purpose: ${gp['purpose'] ?? '-'}')
    ..writeln('\nItems:')
    ..writeAll([
      for (final it in items)
        '- ${it['product_name']}: Issued ${Fmt.qty(it['quantity_issued'])} | Returned ${Fmt.qty(it['quantity_returned'])} | Consumed ${Fmt.qty(it['quantity_consumed'])} (${it['item_status']})\n'
    ]);

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Gatepass slip voucher', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 10),
          Flexible(
            child: SingleChildScrollView(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AppColors.slate100, borderRadius: BorderRadius.circular(8)),
                child: SelectableText(slipText.toString(), style: const TextStyle(fontSize: 12.5, height: 1.45)),
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            icon: const Icon(Icons.copy_outlined, size: 18),
            label: const Text('Copy voucher slip'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: slipText.toString()));
              Navigator.pop(c);
              showSnack(context, 'Gatepass slip copied to clipboard.');
            },
          ),
        ]),
      ),
    ),
  );
}

// ============================================================================
// Record Wallet Transaction Sheet & Register Machine Warranty Sheet
// ============================================================================

/// Bottom sheet for `POST /technician-operations/wallet/transactions` with Technician/Customer lookups,
/// transaction date picker, payment modes including Cash Deposit, and receipt/voucher upload (`receipt_url`).
Future<bool> showRecordWalletTxnSheet(
  BuildContext context, {
  required ErpContext ctx,
  required List<String> allowedTypes,
  String? initialTechnicianName,
  String? initialTechnicianId,
  String? initialType,
}) async {
  if (allowedTypes.isEmpty) return false;
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _RecordWalletTxnSheet(
      ctx: ctx,
      allowedTypes: allowedTypes,
      initialTechnicianName: initialTechnicianName,
      initialTechnicianId: initialTechnicianId,
      initialType: initialType,
    ),
  );
  return ok == true;
}

class _RecordWalletTxnSheet extends StatefulWidget {
  const _RecordWalletTxnSheet({
    required this.ctx,
    required this.allowedTypes,
    this.initialTechnicianName,
    this.initialTechnicianId,
    this.initialType,
  });

  final ErpContext ctx;
  final List<String> allowedTypes;
  final String? initialTechnicianName;
  final String? initialTechnicianId;
  final String? initialType;

  @override
  State<_RecordWalletTxnSheet> createState() => _RecordWalletTxnSheetState();
}

class _RecordWalletTxnSheetState extends State<_RecordWalletTxnSheet> {
  static const _modes = ['Cash', 'UPI / QR', 'Cheque', 'Bank Transfer', 'Cash Deposit'];

  late final TextEditingController _techName = TextEditingController(text: widget.initialTechnicianName);
  final TextEditingController _amount = TextEditingController();
  final TextEditingController _reference = TextEditingController();
  final TextEditingController _customer = TextEditingController();
  late final TextEditingController _notes = TextEditingController(
    text: widget.initialType == 'HANDOVER_DEPOSIT' ? 'Handed over cash collection to Accounts' : '',
  );

  late String? _techId = widget.initialTechnicianId;
  late String _type = (widget.initialType != null && widget.allowedTypes.contains(widget.initialType))
      ? widget.initialType!
      : widget.allowedTypes.first;
  late String _mode = _type == 'HANDOVER_DEPOSIT' ? 'Cash Deposit' : 'Cash';
  DateTime _txnDate = DateTime.now();
  String? _receiptUrl;
  List<Map<String, dynamic>> _technicians = const [];
  List<Map<String, dynamic>> _companies = const [];
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.ctx.api.get('/technician-operations/lookups').then((d) {
      if (!mounted || d is! Map) return;
      setState(() {
        _technicians = _mapList(d['technicians']);
        _companies = _mapList(d['companies']);
      });
    }).catchError((_) {});
  }

  @override
  void dispose() {
    for (final c in [_techName, _amount, _reference, _customer, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_techName.text.trim().isEmpty) {
      setState(() => _error = 'Technician name is required.');
      return;
    }
    final amt = double.tryParse(_amount.text.trim());
    if (amt == null || amt <= 0) {
      setState(() => _error = 'Enter a valid positive amount.');
      return;
    }

    final matched = _technicians.cast<Map<String, dynamic>?>().firstWhere(
          (t) => t?['id'] == _techId || '${t?['name'] ?? ''}'.toLowerCase() == _techName.text.trim().toLowerCase(),
          orElse: () => null,
        );

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await widget.ctx.api.post('/technician-operations/wallet/transactions', body: {
        if (matched?['id'] != null || _techId != null) 'technician_id': matched?['id'] ?? _techId,
        'technician_name': _techName.text.trim(),
        'transaction_type': _type,
        'amount': amt,
        'payment_mode': _mode,
        'transaction_date': Fmt.apiDate(_txnDate),
        if (_type == 'COLLECTION' && _customer.text.trim().isNotEmpty) 'customer_name': _customer.text.trim(),
        if (_reference.text.trim().isNotEmpty) 'reference_no': _reference.text.trim(),
        if (_receiptUrl != null && _receiptUrl!.isNotEmpty) 'receipt_url': _receiptUrl,
        if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
      });
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Record wallet transaction', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: TextField(
                  controller: _techName,
                  decoration: const InputDecoration(labelText: 'Technician name *', isDense: true),
                  onChanged: (_) => _techId = null,
                ),
              ),
              if (_technicians.isNotEmpty)
                IconButton(
                  tooltip: 'Pick technician',
                  icon: const Icon(Icons.engineering_outlined),
                  onPressed: () async {
                    final picked = await showSearchPicker(context, title: 'Technicians', rows: _technicians);
                    if (picked != null && mounted) {
                      setState(() {
                        _techId = picked['id']?.toString();
                        _techName.text = '${picked['name'] ?? ''}';
                      });
                    }
                  },
                ),
            ]),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: [
                if (widget.allowedTypes.contains('COLLECTION')) const ButtonSegment(value: 'COLLECTION', label: Text('Collection')),
                if (widget.allowedTypes.contains('HANDOVER_DEPOSIT')) const ButtonSegment(value: 'HANDOVER_DEPOSIT', label: Text('Deposit')),
                if (widget.allowedTypes.contains('FIELD_EXPENSE')) const ButtonSegment(value: 'FIELD_EXPENSE', label: Text('Expense')),
              ],
              selected: {_type},
              onSelectionChanged: (s) => setState(() => _type = s.first),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Amount *', prefixText: '₹ ', isDense: true),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.event, size: 18),
                  label: Text(Fmt.date(_txnDate.toIso8601String())),
                  onPressed: () async {
                    final now = DateTime.now();
                    final d = await showDatePicker(context: context, firstDate: now.subtract(const Duration(days: 365)), lastDate: now.add(const Duration(days: 7)), initialDate: _txnDate);
                    if (d != null) setState(() => _txnDate = d);
                  },
                ),
              ),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _modes.contains(_mode) ? _mode : _modes.first,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Payment mode', isDense: true),
                  items: [for (final m in _modes) DropdownMenuItem(value: m, child: Text(m, overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setState(() => _mode = v ?? _mode),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(controller: _reference, decoration: const InputDecoration(labelText: 'Reference / UTR #', isDense: true)),
              ),
            ]),
            if (_type == 'COLLECTION') ...[
              const SizedBox(height: 12),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: TextField(controller: _customer, decoration: const InputDecoration(labelText: 'Customer name', isDense: true))),
                if (_companies.isNotEmpty)
                  IconButton(
                    tooltip: 'Pick customer',
                    icon: const Icon(Icons.business_outlined),
                    onPressed: () async {
                      final picked = await showSearchPicker(context, title: 'Companies', rows: _companies);
                      if (picked != null && mounted) _customer.text = '${picked['company_name'] ?? ''}';
                    },
                  ),
              ]),
            ],
            const SizedBox(height: 12),
            PaymentScreenshotField(
              ctx: widget.ctx,
              initialUrl: _receiptUrl,
              onChanged: (u) => _receiptUrl = u,
            ),
            const SizedBox(height: 12),
            TextField(controller: _notes, minLines: 2, maxLines: 3, decoration: const InputDecoration(labelText: 'Notes / remarks')),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Recording…' : 'Record transaction'),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Bottom sheet / form for `POST /technician-operations/warranty` (`Register Machine Warranty Policy`).
Future<bool> showRegisterWarrantySheet(BuildContext context, ErpContext ctx) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _RegisterWarrantySheet(ctx: ctx),
  );
  return ok == true;
}

class _RegisterWarrantySheet extends StatefulWidget {
  const _RegisterWarrantySheet({required this.ctx});
  final ErpContext ctx;

  @override
  State<_RegisterWarrantySheet> createState() => _RegisterWarrantySheetState();
}

class _RegisterWarrantySheetState extends State<_RegisterWarrantySheet> {
  final _serial = TextEditingController();
  final _model = TextEditingController();
  final _company = TextEditingController();
  final _invoiceNo = TextEditingController();
  final _months = TextEditingController(text: '12');
  final _contactPerson = TextEditingController();
  final _contactPhone = TextEditingController();
  final _city = TextEditingController();
  final _notes = TextEditingController();

  DateTime _invoiceDate = DateTime.now();
  String? _productId;
  String? _companyId;
  List<Map<String, dynamic>> _machines = const [];
  List<Map<String, dynamic>> _companies = const [];
  List<Map<String, dynamic>> _cities = const [];
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.ctx.api.get('/technician-operations/lookups').then((d) {
      if (!mounted || d is! Map) return;
      setState(() {
        _machines = _mapList(d['machines']);
        _companies = _mapList(d['companies']);
        _cities = _mapList(d['cities']);
      });
    }).catchError((_) {});
  }

  @override
  void dispose() {
    for (final c in [_serial, _model, _company, _invoiceNo, _months, _contactPerson, _contactPhone, _city, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_serial.text.trim().length < 2 || _model.text.trim().length < 2 || _company.text.trim().length < 2) {
      setState(() => _error = 'Serial number, Machine model, and Customer company are required.');
      return;
    }
    final dur = int.tryParse(_months.text.trim()) ?? 12;
    if (dur < 1 || dur > 120) {
      setState(() => _error = 'Warranty duration must be between 1 and 120 months.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.ctx.api.post('/technician-operations/warranty', body: {
        'serial_number': _serial.text.trim(),
        'machine_model': _model.text.trim(),
        if (_productId != null) 'product_id': _productId,
        'company_name': _company.text.trim(),
        if (_companyId != null) 'company_id': _companyId,
        if (_invoiceNo.text.trim().isNotEmpty) 'invoice_number': _invoiceNo.text.trim(),
        'invoice_date': Fmt.apiDate(_invoiceDate),
        'warranty_months': dur,
        if (_contactPerson.text.trim().isNotEmpty) 'contact_person': _contactPerson.text.trim(),
        if (_contactPhone.text.trim().isNotEmpty) 'contact_phone': _contactPhone.text.trim(),
        if (_city.text.trim().isNotEmpty) 'installation_city': _city.text.trim(),
        if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
      });
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Register machine warranty', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
            TextField(controller: _serial, decoration: const InputDecoration(labelText: 'Machine serial number *', isDense: true)),
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: TextField(controller: _model, decoration: const InputDecoration(labelText: 'Machine model *', isDense: true), onChanged: (_) => _productId = null)),
              if (_machines.isNotEmpty)
                IconButton(
                  tooltip: 'Pick machine',
                  icon: const Icon(Icons.precision_manufacturing_outlined),
                  onPressed: () async {
                    final picked = await showSearchPicker(context, title: 'Machines', rows: _machines);
                    if (picked != null && mounted) {
                      setState(() {
                        _productId = picked['id']?.toString();
                        _model.text = '${picked['product_name'] ?? ''}';
                      });
                    }
                  },
                ),
            ]),
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: TextField(controller: _company, decoration: const InputDecoration(labelText: 'Customer company *', isDense: true), onChanged: (_) => _companyId = null)),
              if (_companies.isNotEmpty)
                IconButton(
                  tooltip: 'Pick customer',
                  icon: const Icon(Icons.business_outlined),
                  onPressed: () async {
                    final picked = await showSearchPicker(context, title: 'Companies', rows: _companies);
                    if (picked != null && mounted) {
                      setState(() {
                        _companyId = picked['id']?.toString();
                        _company.text = '${picked['company_name'] ?? ''}';
                        if (picked['contact_person'] != null && _contactPerson.text.trim().isEmpty) _contactPerson.text = '${picked['contact_person']}';
                        if (picked['contact_phone'] != null && _contactPhone.text.trim().isEmpty) _contactPhone.text = '${picked['contact_phone']}';
                        if (picked['city'] != null && _city.text.trim().isEmpty) _city.text = '${picked['city']}';
                      });
                    }
                  },
                ),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: TextField(controller: _invoiceNo, decoration: const InputDecoration(labelText: 'Invoice number', isDense: true))),
              const SizedBox(width: 10),
              SizedBox(
                width: 110,
                child: TextField(controller: _months, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Months *', isDense: true)),
              ),
            ]),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              icon: const Icon(Icons.event, size: 18),
              label: Text('Invoice date: ${Fmt.date(_invoiceDate.toIso8601String())}'),
              onPressed: () async {
                final now = DateTime.now();
                final d = await showDatePicker(context: context, firstDate: DateTime(now.year - 10), lastDate: now, initialDate: _invoiceDate);
                if (d != null) setState(() => _invoiceDate = d);
              },
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: TextField(controller: _contactPerson, decoration: const InputDecoration(labelText: 'Contact person', isDense: true))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _contactPhone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Contact phone', isDense: true))),
            ]),
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: TextField(controller: _city, decoration: const InputDecoration(labelText: 'Installation city', isDense: true))),
              if (_cities.isNotEmpty)
                IconButton(
                  tooltip: 'Pick city',
                  icon: const Icon(Icons.location_city_outlined),
                  onPressed: () async {
                    final picked = await showSearchPicker(context, title: 'Cities', rows: _cities);
                    if (picked != null && mounted) _city.text = '${picked['name'] ?? ''}';
                  },
                ),
            ]),
            const SizedBox(height: 10),
            TextField(controller: _notes, minLines: 2, maxLines: 3, decoration: const InputDecoration(labelText: 'Notes / warranty scope')),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Registering…' : 'Register warranty'),
            ),
          ]),
        ),
      ),
    );
  }
}

class _OrderPicker extends StatefulWidget {
  const _OrderPicker({required this.ctx, required this.hint});
  final ErpContext ctx;
  final String hint;
  @override
  State<_OrderPicker> createState() => _OrderPickerState();
}

class _OrderPickerState extends State<_OrderPicker> {
  List<Map<String, dynamic>> _rows = const [];
  late final _q = TextEditingController(text: widget.hint);

  Future<void> _search(String q) async {
    try {
      final d = await widget.ctx.api.get('/sales/orders', query: {'search': q, 'page_size': 25}) as Map;
      if (mounted) setState(() => _rows = _mapList(d['items']));
    } on ApiException {
      // keep
    }
  }

  @override
  void initState() {
    super.initState();
    _search(widget.hint);
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.75,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(controller: _q, decoration: const InputDecoration(hintText: 'Search order no / company', prefixIcon: Icon(Icons.search), isDense: true), onChanged: _search),
            ),
            Expanded(
              child: ListView(children: [
                for (final o in _rows)
                  ListTile(
                    title: Text('${o['order_no']} · ${o['company_name'] ?? o['buyer_name'] ?? ''}'),
                    subtitle: Text('${Fmt.date(o['order_date'])} · ${Fmt.label(o['status'])} · ${Fmt.money(o['total_amount'], whole: true)}'),
                    onTap: () => Navigator.pop(context, o),
                  ),
              ]),
            ),
          ]),
        ),
      );
}
