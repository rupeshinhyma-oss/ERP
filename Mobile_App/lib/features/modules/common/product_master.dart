import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/widgets/form_kit.dart';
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
    };
    if (_inhyma) {
      final cats = await _list('/masters/product-categories');
      final catName = '${cats.where((c) => '${c['id']}' == _category).firstOrNull?['name'] ?? ''}'.toLowerCase();
      body['product_type'] = catName.contains('spare') ? 'Spare Part' : 'Machine';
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

  /// Several packages (dimension rows) are edited on the web; the phone leaves them untouched.
  bool _isMultiPackage() {
    final rows = (e['dimensions_rows'] as List? ?? const []).whereType<Map>().toList();
    return rows.length > 1 || rows.any((r) => '${r['package_name'] ?? ''}'.isNotEmpty);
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
          FormKit.dropdown<String>('Status', _status, const {'active': 'Active', 'inactive': 'Inactive'}, (v) => setState(() => _status = v ?? 'active')),
        ],
      );
}
