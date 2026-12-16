import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/file_upload.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/simple_list.dart';
import '../../auth/state/session_state.dart';
import 'master_kit.dart';

/// Product Master for Inhyma and Yinglima: list / detail / activate / delete through the master engine,
/// with a dedicated form that applies the web rules (category + sub-category of that category, HSN, UOM,
/// gross weight > 0, CBM from L×W×H, Inhyma's Machine / Spare Part type from the category name,
/// Yinglima's duplicate name and code checks). Photos, multi-package dimension rows, spare-part machine
/// links and specification documents are kept exactly as they are when a product is edited here.

MasterConfig productMasterConfig(ErpContext ctx) {
  final inhyma = ctx.target.key == 'inhyma';
  return MasterConfig(
    title: 'Product Master',
    singular: 'Product',
    path: '/masters/products',
    titleKeys: const ['product_name_tally', 'product_name'],
    perms: inhyma
        ? MasterPerms.of('product')
        : const MasterPerms(create: ['product.create'], update: ['product.update'], delete: ['product.delete'], toggle: ['product.update']),
    formBuilder: (ctx, existing) => ProductFormScreen(ctx: ctx, existing: existing),
    filterFields: (ctx) async {
      final res = await Future.wait([
        fetchLookup(ctx, '/masters/product-categories/lookup'),
        fetchLookup(ctx, '/masters/product-sub-categories/lookup'),
        fetchLookup(ctx, '/masters/brands/lookup'),
      ]);
      Map<String, String> byId(List<Map<String, dynamic>> rows) => {
            for (final r in rows)
              if (r['id'] != null) '${r['id']}': '${r['name'] ?? ''}',
          };
      return [
        if (res[0].isNotEmpty) FilterField(key: 'category_id', label: 'Category', options: byId(res[0])),
        if (res[1].isNotEmpty) FilterField(key: 'sub_category_id', label: 'Sub-category', options: byId(res[1])),
        if (res[2].isNotEmpty) FilterField(key: 'brand_id', label: 'Brand', options: byId(res[2])),
      ];
    },
    actions: inhyma
        ? [
            MasterAction('Machine spares view', Icons.build_circle_outlined, (context, ctx, _) async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => _MachineSparesUniversalScreen(ctx: ctx)));
            }),
            MasterAction('Package dimensions', Icons.straighten_outlined, (context, ctx, _) async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => _PackageDimensionsReportScreen(ctx: ctx)));
            }),
          ]
        : const [],
    fields: [
      const MasterField('product_code', 'Product code', inList: true),
      const MasterField('product_name_tally', 'Name (as per Tally)'),
      const MasterField('product_name_invoice', 'Name on invoice'),
      const MasterField('category_id', 'Category', type: MF.lookup, inList: true),
      const MasterField('sub_category_id', 'Sub category', type: MF.lookup),
      const MasterField('brand_id', 'Brand', type: MF.lookup),
      const MasterField('hsn_id', 'HSN', type: MF.lookup),
      const MasterField('uom_id', 'UOM', type: MF.lookup, inList: true),
      if (inhyma) const MasterField('product_type', 'Type', inList: true),
      const MasterField('packaging_quantity', 'Packaging quantity'),
      const MasterField('packaging_net_weight', 'Net weight (kg)'),
      const MasterField('packaging_gross_weight', 'Gross weight (kg)'),
      const MasterField('length_cm', 'Length (cm)'),
      const MasterField('width_cm', 'Width (cm)'),
      const MasterField('height_cm', 'Height (cm)'),
      const MasterField('packaging_unit_cbm', 'Packaging unit CBM'),
      const MasterField('standard_price', 'Standard price'),
      const MasterField('specification', 'Specification'),
    ],
  );
}

class ProductFormScreen extends StatefulWidget {
  const ProductFormScreen({super.key, required this.ctx, this.existing});
  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  @override
  State<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends State<ProductFormScreen> {
  bool get _inhyma => widget.ctx.target.key == 'inhyma';
  Map<String, dynamic> get e => widget.existing ?? const {};

  late final _tally = _c('product_name_tally');
  late final _invoice = _c('product_name_invoice');
  late final _code = _c('product_code');
  late final _barcode = _c('barcode');
  late final _qty = TextEditingController(text: e['packaging_quantity'] == null ? '1' : _n(e['packaging_quantity']));
  late final _net = _c('packaging_net_weight', number: true);
  late final _gross = _c('packaging_gross_weight', number: true);
  late final _l = TextEditingController(text: _n(e['length_cm'] ?? e['length']));
  late final _w = TextEditingController(text: _n(e['width_cm'] ?? e['width']));
  late final _h = TextEditingController(text: _n(e['height_cm'] ?? e['height']));
  late final _cbm = _c('packaging_unit_cbm', number: true);
  late final _price = _c('standard_price', number: true);
  late final _cost = _c('standard_cost', number: true);
  late final _spec = _c('specification');
  late final _desc = _c('description');
  late final _purchaseVat = _c('purchase_vat_percent', number: true);
  late final _refundVat = _c('refund_vat_percent', number: true);
  late final _conversion = _c('conversion_factor', number: true);
  late final _moq = _c('minimum_order_quantity', number: true);
  late final _reorder = _c('reorder_level', number: true);
  late final _color = _c('color');
  late final _material = _c('material');
  late final _license = _c('license_certificate_required');

  late String? _category = _s(e['category_id']);
  late String? _sub = _s(e['sub_category_id']);
  late String? _brand = _s(e['brand_id']);
  late String? _hsn = _s(e['hsn_id']);
  late String? _uom = _s(e['uom_id']);
  late String? _uom2 = _s(e['secondary_uom_id']);
  late String? _supplier = _s(e['supplier_id']);
  late final List<String> _orgs = [for (final o in (e['organization_ids'] as List? ?? const [])) '$o'];
  late bool _purchasable = e['is_purchasable'] != false;
  late bool _sellable = e['is_sellable'] != false;
  late String _status = '${e['status'] ?? 'active'}';
  late final List<String> _images = [for (final u in (e['images'] as List? ?? const [])) '$u'];
  late String? _specDocId = _s(e['specification_doc_id']);
  late String? _specDocName = _s(e['specification_doc_name']);
  late String? _specDocMime = _s(e['specification_doc_mime']);
  late String? _specDocUrl = _s(e['specification_doc_url']);
  late final List<Map<String, dynamic>> _dimRows = [
    for (final r in (e['dimensions_rows'] as List? ?? const []).whereType<Map>()) Map<String, dynamic>.from(r),
  ];
  late final Set<String> _machineIds = {for (final id in (e['applicable_machine_ids'] as List? ?? const [])) '$id'};
  bool _uploadingMedia = false;

  final Map<String, Future<List<Map<String, dynamic>>>> _lists = {};

  static String _n(dynamic v) => v == null ? '' : '$v';
  static String? _s(dynamic v) => v == null || '$v'.isEmpty ? null : '$v';
  TextEditingController _c(String key, {bool number = false}) => TextEditingController(text: _n(e[key]));

  Future<List<Map<String, dynamic>>> _list(String path, [Map<String, dynamic> query = const {}]) =>
      _lists.putIfAbsent('$path$query', () => widget.ctx.api.get(path, query: {'page_size': 500, 'limit': 500, ...query}).then(rowsOf));

  @override
  void dispose() {
    for (final c in [_tally, _invoice, _code, _barcode, _qty, _net, _gross, _l, _w, _h, _cbm, _price, _cost, _spec, _desc, _purchaseVat, _refundVat, _conversion, _moq, _reorder, _color, _material, _license]) {
      c.dispose();
    }
    super.dispose();
  }

  double? _num(TextEditingController c) => c.text.trim().isEmpty ? null : double.tryParse(c.text.trim().replaceAll(',', ''));

  /// Web computeCbm: L×W×H cm³ → m³, rounded to 2 decimals (Inhyma) / 6 decimals (Yinglima).
  double? _autoCbm() {
    final l = _num(_l), w = _num(_w), h = _num(_h);
    if (l == null || w == null || h == null || l <= 0 || w <= 0 || h <= 0) return null;
    final raw = l * w * h / 1000000;
    if (!_inhyma) return double.parse(raw.toStringAsFixed(6));
    final scaled = raw * 100;
    final intPart = scaled.floor();
    return ((scaled - intPart) <= 0.500001 ? intPart : intPart + 1) / 100;
  }

  Future<void> _save() async {
    final tally = _tally.text.trim();
    if (tally.isEmpty) throw ApiException(message: 'Product name (as per Tally) is required.');
    if (_category == null) throw ApiException(message: 'Please select a category.');
    if (_sub == null) throw ApiException(message: 'Please select a sub category.');
    if (_hsn == null) throw ApiException(message: 'Please select an HSN code.');
    if (_uom == null) throw ApiException(message: 'Please select a UOM.');
    final subs = await _list('/masters/product-sub-categories');
    final sub = subs.where((s) => '${s['id']}' == _sub).firstOrNull;
    if (sub != null && sub['category_id'] != null && '${sub['category_id']}' != _category) {
      throw ApiException(message: 'The sub category does not belong to the chosen category.');
    }
    final qty = _num(_qty);
    if (!_inhyma && qty == null) throw ApiException(message: 'Packaging quantity is required.');
    final gross = _num(_gross);
    final multiPackage = _isMultiPackage();
    if (!multiPackage && (gross == null || gross <= 0)) throw ApiException(message: 'Packaging gross weight must be greater than 0 kg.');
    final cbm = _autoCbm() ?? _num(_cbm);
    if (!multiPackage && (cbm == null || cbm <= 0)) {
      throw ApiException(message: 'Enter length, width and height (or the packaging unit CBM) to give the packaging unit CBM.');
    }
    final editing = widget.existing != null;
    if (!_inhyma) await _checkDuplicates(tally);

    final body = <String, dynamic>{
      'product_name_tally': tally,
      'product_name': tally,
      'product_name_invoice': _invoice.text.trim().isEmpty ? null : _invoice.text.trim(),
      'product_code': _code.text.trim().isEmpty || _code.text.trim() == '-' ? null : _code.text.trim(),
      'category_id': _category,
      'sub_category_id': _sub,
      'brand_id': _brand,
      'hsn_id': _hsn,
      'uom_id': _uom,
      'packaging_quantity': qty ?? 1,
      if (!multiPackage) ...{
        'packaging_net_weight': _num(_net),
        'packaging_gross_weight': gross,
        'length_cm': _num(_l),
        'width_cm': _num(_w),
        'height_cm': _num(_h),
        'packaging_unit_cbm': cbm,
      },
      'standard_price': _num(_price) ?? (_inhyma ? 0 : null),
      'specification': _spec.text.trim().isEmpty ? null : _spec.text.trim(),
      'status': _status,
      'images': _images,
      if (_specDocId != null) ...{
        'specification_doc_id': _specDocId,
        'specification_doc_name': _specDocName,
        'specification_doc_mime': _specDocMime,
        'specification_doc_url': _specDocUrl,
      },
      if (_dimRows.isNotEmpty) 'dimensions_rows': _dimRows,
    };
    if (_inhyma) {
      final cats = await _list('/masters/product-categories');
      final catName = '${cats.where((c) => '${c['id']}' == _category).firstOrNull?['name'] ?? ''}'.toLowerCase();
      final isSpare = catName.contains('spare');
      body['product_type'] = isSpare ? 'Spare Part' : 'Machine';
      if (isSpare) body['applicable_machine_ids'] = _machineIds.toList();
      if (!editing) {
        // Same organization the web form assigns every Inhyma product to.
        body['organization_id'] = '85c12bcb-10a1-4b1f-92ed-6ca72ac1b3b5';
        body['organization_ids'] = ['85c12bcb-10a1-4b1f-92ed-6ca72ac1b3b5'];
      }
    } else {
      body.addAll({
        'barcode': _barcode.text.trim().isEmpty ? null : _barcode.text.trim(),
        'secondary_uom_id': _uom2 == _uom ? null : _uom2,
        'supplier_id': _supplier,
        'organization_ids': _orgs,
        'organization_id': _orgs.isEmpty ? null : _orgs.first,
        'purchase_vat_percent': _num(_purchaseVat) ?? 0,
        'refund_vat_percent': _num(_refundVat) ?? 0,
        'license_certificate_required': _license.text.trim().isEmpty ? null : _license.text.trim(),
        'conversion_factor': _num(_conversion),
        'description': _desc.text.trim().isEmpty ? null : _desc.text.trim(),
        if (!multiPackage) ...{'length': _num(_l), 'width': _num(_w), 'height': _num(_h)},
        'color': _color.text.trim().isEmpty ? null : _color.text.trim(),
        'material': _material.text.trim().isEmpty ? null : _material.text.trim(),
        'minimum_order_quantity': _num(_moq),
        'reorder_level': _num(_reorder),
        'standard_cost': _num(_cost),
        'is_purchasable': _purchasable,
        'is_sellable': _sellable,
      });
    }
    final v = e['version'];
    if (editing && v is int) body['version'] = v;
    if (editing) {
      await widget.ctx.api.patch('/masters/products/${e['id']}', body: body);
    } else {
      await widget.ctx.api.post('/masters/products', body: body);
    }
  }

  /// Multi-package products have multiple rows in `dimensions_rows`.
  bool _isMultiPackage() => _dimRows.length > 1 || _dimRows.any((r) => '${r['package_name'] ?? ''}'.isNotEmpty);

  Future<void> _uploadPhoto() async {
    final file = await pickFile(context, allowDocuments: false);
    if (file == null) return;
    setState(() => _uploadingMedia = true);
    try {
      final up = await uploadFile(widget.ctx.api, '/masters/products/upload-image', file);
      if (mounted) setState(() => _images.add(up.url));
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _uploadingMedia = false);
    }
  }

  Future<void> _uploadSpecDoc() async {
    final file = await pickFile(context);
    if (file == null) return;
    setState(() => _uploadingMedia = true);
    try {
      final up = await uploadFile(widget.ctx.api, '/masters/products/specification-document', file);
      if (mounted) {
        setState(() {
          _specDocUrl = up.url;
          _specDocName = up.name;
        });
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _uploadingMedia = false);
    }
  }

  Future<void> _addPackageRow() async {
    final pkg = TextEditingController();
    final l = TextEditingController();
    final w = TextEditingController();
    final h = TextEditingController();
    final net = TextEditingController();
    final gross = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Add package row'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: pkg, decoration: const InputDecoration(labelText: 'Package name (e.g. Box 1)')),
            TextField(controller: l, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Length (cm)')),
            TextField(controller: w, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Width (cm)')),
            TextField(controller: h, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Height (cm)')),
            TextField(controller: net, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Net weight (kg)')),
            TextField(controller: gross, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Gross weight (kg)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, pkg.text.trim().isNotEmpty), child: const Text('Add')),
        ],
      ),
    );
    if (ok == true) {
      final lv = double.tryParse(l.text.trim()) ?? 0;
      final wv = double.tryParse(w.text.trim()) ?? 0;
      final hv = double.tryParse(h.text.trim()) ?? 0;
      final cbm = (lv > 0 && wv > 0 && hv > 0) ? double.parse((lv * wv * hv / 1000000).toStringAsFixed(2)) : 0.0;
      setState(() {
        _dimRows.add({
          'package_name': pkg.text.trim(),
          'length': lv,
          'width': wv,
          'height': hv,
          'cbm': cbm,
          'net_weight': double.tryParse(net.text.trim()) ?? 0,
          'gross_weight': double.tryParse(gross.text.trim()) ?? 0,
        });
      });
    }
    for (final c in [pkg, l, w, h, net, gross]) {
      c.dispose();
    }
  }

  Future<void> _checkDuplicates(String tally) async {
    final clean = tally.toLowerCase().replaceAll(RegExp(r'[\s-]'), '');
    final initial = '${e['product_name_tally'] ?? ''}'.toLowerCase().replaceAll(RegExp(r'[\s-]'), '');
    final code = _code.text.trim().toLowerCase();
    final initialCode = '${e['product_code'] ?? ''}'.trim().toLowerCase();
    if (clean == initial && code == initialCode) return;
    try {
      final hits = rowsOf(await widget.ctx.api.get('/masters/products/names-lookup', query: {'search': tally, 'limit': 25}));
      for (final p in hits) {
        if ('${p['id']}' == '${e['id']}') continue;
        final name = '${p['product_name_tally'] ?? p['product_name'] ?? ''}'.toLowerCase().replaceAll(RegExp(r'[\s-]'), '');
        if (clean != initial && name == clean) throw ApiException(message: 'Product "$tally" already exists in Product Master. Duplicate products are not allowed.');
      }
      if (code.isNotEmpty && code != initialCode) {
        final byCode = rowsOf(await widget.ctx.api.get('/masters/products/names-lookup', query: {'search': _code.text.trim(), 'limit': 25}));
        for (final p in byCode) {
          if ('${p['id']}' == '${e['id']}') continue;
          if ('${p['product_code'] ?? ''}'.trim().toLowerCase() == code) {
            throw ApiException(message: 'Product code "${_code.text.trim()}" is already used by "${p['product_name_tally'] ?? p['product_name']}".');
          }
        }
      }
    } on ApiException catch (err) {
      if (err.statusCode != null) return; // lookup unavailable: the server still validates
      rethrow;
    }
  }

  Widget _dropdown(String label, String? value, String path, List<String> labelKeys, ValueChanged<String?> onChanged,
      {bool required = false, Map<String, dynamic> query = const {}, bool Function(Map<String, dynamic>)? where}) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _list(path, query),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator());
        final rows = (snap.data ?? const <Map<String, dynamic>>[]).where((r) => where?.call(r) ?? true);
        final options = {for (final r in rows) '${r['id']}': pick(r, labelKeys)};
        if (value != null && !options.containsKey(value)) options[value] = '(current value)';
        return FormKit.dropdown<String>(label, value, options, onChanged, required: required);
      },
    );
  }

  @override
  Widget build(BuildContext context) => FormPage(
        title: widget.existing == null ? 'New product' : 'Edit product',
        onSave: _save,
        children: [
          if (_isMultiPackage())
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text('This product has several packages. Their sizes and weights are edited on the web and stay as they are.', style: TextStyle(fontSize: 12.5)),
            ),
          FormKit.text(_tally, 'Product name (as per Tally)', required: true),
          FormKit.text(_invoice, 'Name on invoice'),
          FormKit.text(_code, 'Product code'),
          if (!_inhyma) FormKit.text(_barcode, 'Barcode'),
          _dropdown('Category', _category, '/masters/product-categories', const ['name'], (v) => setState(() {
                _category = v;
                _sub = null;
              }), required: true, where: (r) => '${r['status'] ?? 'active'}' == 'active' || '${r['id']}' == _category),
          _dropdown('Sub category', _sub, '/masters/product-sub-categories', const ['name'], (v) => setState(() => _sub = v),
              required: true, where: (r) => _category != null && '${r['category_id']}' == _category),
          _dropdown('Brand', _brand, '/masters/brands', const ['name'], (v) => setState(() => _brand = v)),
          _dropdown('HSN', _hsn, _inhyma ? '/masters/taxes' : '/masters/hsn', _inhyma ? const ['hsn_number'] : const ['code'], (v) => setState(() => _hsn = v), required: true),
          _dropdown('UOM', _uom, '/masters/uom', const ['name', 'short_name'], (v) => setState(() => _uom = v), required: true),
          if (!_inhyma) ...[
            _dropdown('Secondary UOM', _uom2, '/masters/uom', const ['name', 'short_name'], (v) => setState(() => _uom2 = v)),
            _dropdown('Supplier', _supplier, '/suppliers', const ['company_name', 'name'], (v) => setState(() => _supplier = v)),
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _list('/masters/company-list/lookup'),
              builder: (context, snap) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: InputDecorator(
                  decoration: const InputDecoration(labelText: 'Organizations'),
                  child: Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final o in snap.data ?? const <Map<String, dynamic>>[])
                      FilterChip(
                        label: Text('${o['name']}'),
                        selected: _orgs.contains('${o['id']}'),
                        onSelected: (on) => setState(() {
                          if (on) {
                            _orgs.add('${o['id']}');
                          } else {
                            _orgs.remove('${o['id']}');
                          }
                        }),
                      ),
                  ]),
                ),
              ),
            ),
          ],
          FormKit.section('Packaging'),
          FormKit.text(_qty, 'Packaging quantity', required: !_inhyma, keyboard: const TextInputType.numberWithOptions(decimal: true)),
          if (!_isMultiPackage()) ...[
            FormKit.text(_net, 'Net weight (kg)', keyboard: const TextInputType.numberWithOptions(decimal: true)),
            FormKit.text(_gross, 'Gross weight (kg)', required: true, keyboard: const TextInputType.numberWithOptions(decimal: true)),
            Row(children: [
              Expanded(child: FormKit.text(_l, 'L (cm)', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {}))),
              const SizedBox(width: 8),
              Expanded(child: FormKit.text(_w, 'W (cm)', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {}))),
              const SizedBox(width: 8),
              Expanded(child: FormKit.text(_h, 'H (cm)', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {}))),
            ]),
            if (_autoCbm() != null)
              Padding(padding: const EdgeInsets.only(bottom: 12), child: Text('Packaging unit CBM: ${_autoCbm()}', style: const TextStyle(fontWeight: FontWeight.w600)))
            else
              FormKit.text(_cbm, 'Packaging unit CBM', keyboard: const TextInputType.numberWithOptions(decimal: true)),
          ],
          FormKit.section('Price and details'),
          FormKit.text(_price, 'Standard price', keyboard: const TextInputType.numberWithOptions(decimal: true)),
          if (!_inhyma) ...[
            FormKit.text(_cost, 'Standard cost', keyboard: const TextInputType.numberWithOptions(decimal: true)),
            FormKit.text(_purchaseVat, 'Purchase VAT %', keyboard: const TextInputType.numberWithOptions(decimal: true)),
            FormKit.text(_refundVat, 'Refund VAT %', keyboard: const TextInputType.numberWithOptions(decimal: true)),
            FormKit.text(_conversion, 'Conversion factor', keyboard: const TextInputType.numberWithOptions(decimal: true)),
            FormKit.text(_moq, 'Minimum order quantity', keyboard: const TextInputType.numberWithOptions(decimal: true)),
            FormKit.text(_reorder, 'Reorder level', keyboard: const TextInputType.numberWithOptions(decimal: true)),
            FormKit.text(_color, 'Colour'),
            FormKit.text(_material, 'Material'),
            FormKit.text(_license, 'Licence / certificate required'),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Can be purchased'), value: _purchasable, onChanged: (v) => setState(() => _purchasable = v)),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Can be sold'), value: _sellable, onChanged: (v) => setState(() => _sellable = v)),
            FormKit.text(_desc, 'Description', lines: 3),
          ],
          FormKit.text(_spec, 'Specification', lines: 4),
          FormKit.section('Media & packages'),
          if (_uploadingMedia) const Padding(padding: EdgeInsets.only(bottom: 8), child: LinearProgressIndicator()),
          if (_images.isNotEmpty)
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (var i = 0; i < _images.length; i++)
                Chip(
                  label: Text('Photo ${i + 1}'),
                  onDeleted: () => setState(() => _images.removeAt(i)),
                ),
            ]),
          OutlinedButton.icon(onPressed: _uploadingMedia ? null : _uploadPhoto, icon: const Icon(Icons.add_a_photo_outlined), label: const Text('Upload product photo')),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _uploadingMedia ? null : _uploadSpecDoc,
            icon: Icon(_specDocUrl == null ? Icons.description_outlined : Icons.check_circle, color: _specDocUrl == null ? null : Colors.green),
            label: Text(_specDocName ?? 'Upload specification document'),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < _dimRows.length; i++)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('${_dimRows[i]['package_name'] ?? 'Pkg ${i + 1}'}'),
              subtitle: Text('${_dimRows[i]['length']}×${_dimRows[i]['width']}×${_dimRows[i]['height']} cm · CBM ${_dimRows[i]['cbm']} · Gross ${_dimRows[i]['gross_weight']} kg'),
              trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => _dimRows.removeAt(i))),
            ),
          OutlinedButton.icon(onPressed: _addPackageRow, icon: const Icon(Icons.straighten), label: const Text('Add package dimension row')),
          if (_inhyma)
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 12),
              child: OutlinedButton.icon(
                icon: const Icon(Icons.precision_manufacturing_outlined),
                label: Text(_machineIds.isEmpty ? 'Applicable machines (for spare parts)' : 'Applicable machines (${_machineIds.length})'),
                onPressed: () async {
                  final rows = await _list('/masters/products');
                  if (!mounted) return;
                  final machines = rows.where((r) => '${r['product_type'] ?? ''}'.toLowerCase() != 'spare part' && '${r['id']}' != '${e['id']}').toList();
                  final picked = await showMultiPicker(context, title: 'Applicable machines', rows: machines, selectedIds: _machineIds, labelOf: (r) => '${r['product_name_tally'] ?? r['product_name'] ?? ''}');
                  if (picked != null) setState(() => _machineIds..clear()..addAll(picked));
                },
              ),
            ),
          FormKit.dropdown<String>('Status', _status, const {'active': 'Active', 'inactive': 'Inactive'}, (v) => setState(() => _status = v ?? 'active')),
        ],
      );
}

class _MachineSparesUniversalScreen extends StatelessWidget {
  const _MachineSparesUniversalScreen({required this.ctx});
  final ErpContext ctx;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Machine spares view')),
        body: DetailLoader<List<Map<String, dynamic>>>(
          load: () async => rowsOf(await ctx.api.get('/masters/products/machine-spares/universal-view')),
          builder: (context, list, _) => ListView(padding: const EdgeInsets.all(12), children: [
            for (final m in list)
              Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ExpansionTile(
                  title: Text('${m['machine_name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${m['machine_code'] ?? ''} · Stock ${Fmt.qty(m['current_stock'])} · ${(m['spares'] as List? ?? const []).length} spares'),
                  children: [
                    for (final s in (m['spares'] as List? ?? const []).whereType<Map>())
                      ListTile(
                        dense: true,
                        title: Text('${s['spare_part_name'] ?? ''}'),
                        subtitle: Text('${s['spare_part_code'] ?? ''} · Stock ${Fmt.qty(s['current_stock'])} ${s['uom'] ?? ''}'),
                      ),
                  ],
                ),
              ),
          ]),
        ),
      );
}

class _PackageDimensionsReportScreen extends StatelessWidget {
  const _PackageDimensionsReportScreen({required this.ctx});
  final ErpContext ctx;

  @override
  Widget build(BuildContext context) => SimpleListScreen(
        ctx: ctx,
        title: 'Package dimensions',
        path: '/masters/products/package-dimensions/report',
        titleOf: (r) => '${pick(r, const ['product_name'])} · ${pick(r, const ['package_name', 'title'], 'Pkg')}',
        subtitleOf: (r) => '${r['length']}×${r['width']}×${r['height']} cm · CBM ${r['cbm']} · Net/Gross ${r['net_weight']}/${r['gross_weight']} kg',
      );
}
