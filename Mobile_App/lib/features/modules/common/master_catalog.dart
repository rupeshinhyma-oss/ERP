import 'package:flutter/material.dart';

import '../../../core/widgets/simple_list.dart';
import '../../auth/state/session_state.dart';
import 'branches_editor.dart';
import 'master_kit.dart';

/// Every simple master of Inhyma and Yinglima, configured from the backend create schemas and the
/// web MasterPage payloads (same fields, same required checks, same auto-generated codes).

String _slug(String prefix, String name) {
  final n = name.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '_');
  return name.trim().isEmpty ? '$prefix-GEN' : '$prefix-${n.length > 15 ? n.substring(0, 15) : n}';
}

String _uomCode(String name) {
  final n = name.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '_');
  return n.length > 20 ? n.substring(0, 20) : n;
}

Map<String, dynamic> Function(Map<String, dynamic>, Map<String, dynamic>?) _code(String prefix) =>
    (b, _) => {...b, 'code': _slug(prefix, '${b['name'] ?? ''}')};

const _countries = LookupSource('/masters/countries/lookup');
const _countriesYl = LookupSource('/masters/countries');
LookupSource _states(String path) => LookupSource(path, dependsOn: 'country_id');

const _organizationBranches = MasterAction('Branches', Icons.account_tree_outlined, openBranchesEditor);

// ============================================================================ Inhyma
final Map<String, MasterConfig> inhymaMasters = {
  'masters-categories': MasterConfig(
    title: 'Categories',
    path: '/masters/product-categories',
    perms: MasterPerms.of('category'),
    fields: [
      const MasterField('name', 'Category name', required: true, max: 150),
      const MasterField('code', 'Code', max: 50, inList: true),
      statusField(),
    ],
  ),
  'masters-subcategories': MasterConfig(
    title: 'Sub Categories',
    singular: 'Sub category',
    path: '/masters/product-sub-categories',
    perms: MasterPerms.of('subcategory'),
    fields: [
      const MasterField('category_id', 'Category', type: MF.lookup, required: true, lookup: LookupSource('/masters/product-categories/lookup'), inList: true),
      const MasterField('name', 'Sub-category name', required: true, max: 150),
      const MasterField('code', 'Code', max: 50),
      statusField(),
    ],
  ),
  'masters-brands': MasterConfig(
    title: 'Brands',
    path: '/masters/brands',
    perms: MasterPerms.of('brand'),
    fields: [
      const MasterField('name', 'Brand name', required: true, max: 150),
      const MasterField('code', 'Code', max: 50, inList: true),
      statusField(),
    ],
  ),
  'masters-cities': MasterConfig(
    title: 'Cities',
    path: '/masters/cities',
    perms: MasterPerms.of('city'),
    fields: [
      const MasterField('country_id', 'Country', type: MF.lookup, required: true, lookup: _countries),
      MasterField('state_id', 'State', type: MF.lookup, required: true, lookup: _states('/masters/states/lookup'), inList: true),
      const MasterField('district_id', 'District', type: MF.lookup, lookup: LookupSource('/masters/districts/lookup', dependsOn: 'state_id'), inList: true),
      const MasterField('name', 'City name', required: true, max: 150),
      statusField(),
    ],
  ),
  'masters-districts': MasterConfig(
    title: 'Districts',
    path: '/masters/districts',
    perms: MasterPerms.of('district'),
    updateMethod: 'PUT',
    fields: [
      const MasterField('country_id', 'Country', type: MF.lookup, required: true, lookup: _countries),
      MasterField('state_id', 'State', type: MF.lookup, required: true, lookup: _states('/masters/states/lookup'), inList: true),
      const MasterField('name', 'District name', required: true, max: 150),
      const MasterField('code', 'District code', max: 50, inList: true),
      statusField(),
    ],
  ),
  'masters-states': MasterConfig(
    title: 'States',
    path: '/masters/states',
    perms: MasterPerms.of('state'),
    fields: [
      const MasterField('country_id', 'Country', type: MF.lookup, required: true, lookup: _countries, inList: true),
      const MasterField('name', 'State name', required: true, max: 150),
      const MasterField('code', 'State code', max: 50, inList: true),
      statusField(),
    ],
  ),
  'masters-countries': MasterConfig(
    title: 'Countries',
    path: '/masters/countries',
    perms: MasterPerms.of('country'),
    fields: [
      const MasterField('name', 'Country name', required: true, max: 150),
      const MasterField('code', 'ISO code', required: true, max: 10, inList: true),
      const MasterField('phone_code', 'Phone code', max: 10, inList: true),
      const MasterField('nationality', 'Nationality', max: 100),
      const MasterField('currency', 'Currency code', max: 10),
      statusField(),
    ],
  ),
  'masters-currencies': MasterConfig(
    title: 'Currencies',
    path: '/masters/currencies',
    perms: MasterPerms.of('currency'),
    fields: [
      const MasterField('name', 'Currency name', required: true, max: 100),
      const MasterField('code', 'Currency code (ISO 4217)', required: true, max: 10, inList: true),
      const MasterField('symbol', 'Symbol', max: 10, inList: true),
      const MasterField('decimal_places', 'Decimal places', type: MF.integer, defaultValue: 2),
      statusField(),
    ],
  ),
  'masters-taxes': MasterConfig(
    title: 'Taxes',
    path: '/masters/taxes',
    titleKeys: const ['hsn_number'],
    perms: MasterPerms.of('tax'),
    fields: [
      const MasterField('hsn_number', 'HSN number', required: true, max: 50),
      const MasterField('gst_percent', 'GST %', type: MF.number, required: true, inList: true),
      const MasterField('import_duty_percent', 'Import duty %', type: MF.number, required: true, inList: true),
      statusField(),
    ],
  ),
  'masters-additional-charges': MasterConfig(
    title: 'Additional Charges',
    singular: 'Additional charge',
    path: '/masters/additional-charges',
    perms: MasterPerms.of('additionalcharge'),
    updateMethod: 'PUT',
    fields: [
      const MasterField('name', 'Name', required: true, max: 150),
      const MasterField('hsn_number', 'HSN', max: 50, inList: true),
      const MasterField('gst_percent', 'GST %', type: MF.number, required: true, inList: true, defaultValue: 0),
      const MasterField('description', 'Description', type: MF.multiline),
      statusField(),
    ],
  ),
  'masters-social-media': _nameOnly('Social Media', '/masters/social-media', 'socialmedia', singular: 'Social media'),
  'masters-agent-types': MasterConfig(
    title: 'Agent Types',
    path: '/masters/agent-types',
    perms: MasterPerms.of('agenttype'),
    updateMethod: 'PUT',
    fields: [
      const MasterField('name', 'Name', required: true, max: 100),
      const MasterField('description', 'Description', type: MF.multiline, inList: true),
      statusField(),
    ],
  ),
  'masters-company-categories': MasterConfig(
    title: 'Company Categories',
    singular: 'Company category',
    path: '/masters/company-categories',
    perms: MasterPerms.of('companycategory'),
    updateMethod: 'PUT',
    fields: [
      const MasterField('name', 'Name', required: true, max: 100),
      const MasterField('business_type', 'Business type', type: MF.select, required: true, options: {'B2B': 'B2B', 'B2C': 'B2C'}, defaultValue: 'B2B', inList: true),
      const MasterField('description', 'Description', type: MF.multiline),
      statusField(),
    ],
  ),
  'masters-company-sectors': MasterConfig(
    title: 'Company Sectors',
    path: '/masters/company-sectors',
    perms: MasterPerms.of('companysector'),
    updateMethod: 'PUT',
    fields: [
      const MasterField('name', 'Name', required: true, max: 100),
      const MasterField('description', 'Description', type: MF.multiline, inList: true),
      statusField(),
    ],
  ),
  'masters-supplier-types': MasterConfig(
    title: 'Supplier Types',
    path: '/masters/supplier-types',
    perms: MasterPerms.of('suppliertype'),
    prepare: _code('ST'),
    fields: [const MasterField('name', 'Supplier type name', required: true, max: 150), statusField()],
  ),
  'masters-buyer-types': MasterConfig(
    title: 'Buyer Types',
    path: '/masters/buyer-types',
    perms: MasterPerms.of('buyertype'),
    prepare: _code('BT'),
    fields: [const MasterField('name', 'Buyer type name', required: true, max: 150), statusField()],
  ),
  'masters-warehouses': MasterConfig(
    title: 'Warehouses',
    path: '/masters/warehouses',
    perms: MasterPerms.of('warehouse'),
    updateMethod: 'PUT',
    prepare: (b, _) => {...b, 'color': (b['color'] ?? '').toString().isEmpty ? '#2563EB' : b['color']},
    fields: [
      const MasterField('name', 'Name', required: true, max: 100),
      const MasterField('address', 'Address', type: MF.multiline, required: true),
      const MasterField('billing_company', 'Billing company', type: MF.lookup, required: true, lookup: LookupSource('/masters/billing-companies/lookup', valueKey: 'name'), inList: true),
      const MasterField('over_selling', 'Over selling', type: MF.boolean),
      const MasterField('is_primary', 'Is primary', type: MF.boolean, inList: true),
      const MasterField('main_warehouse_id', 'Main warehouse', type: MF.lookup, lookup: LookupSource('/masters/warehouses/lookup')),
      const MasterField('color', 'Colour', type: MF.color, defaultValue: '#2563EB', max: 20),
      statusField(),
    ],
  ),
  'masters-uom': MasterConfig(
    title: 'UOM',
    singular: 'Unit of measurement',
    path: '/masters/uom',
    perms: MasterPerms.of('uom'),
    prepare: (b, _) => {...b, 'code': _uomCode('${b['name'] ?? ''}')},
    fields: [
      const MasterField('name', 'Name', required: true, max: 100),
      const MasterField('short_name', 'Short name', max: 20, inList: true),
      statusField(),
    ],
  ),
  'masters-billing-company': MasterConfig(
    title: 'Billing Companies',
    singular: 'Billing company',
    path: '/masters/billing-companies',
    perms: MasterPerms.of('billingcompany'),
    updateMethod: 'PUT',
    fields: [
      const MasterField('name', 'Billing company name', required: true, max: 150),
      const MasterField('email', 'Email', type: MF.email),
      const MasterField('mobile', 'Mobile', type: MF.phone),
      const MasterField('address', 'Address', type: MF.multiline),
      const MasterField('city', 'City', type: MF.lookup, required: true, lookup: LookupSource('/masters/cities/lookup', valueKey: 'name'), inList: true),
      const MasterField('zip_code', 'Zip code'),
      const MasterField('gst_no', 'GST no', inList: true),
      const MasterField('pan_no', 'PAN'),
      const MasterField('so_prefix', 'Sale order prefix', required: true, max: 30),
      const MasterField('pi_prefix', 'Proforma invoice prefix', required: true, max: 30),
      const MasterField('bank_name', 'Bank', type: MF.lookup, required: true, lookup: LookupSource('/masters/banks/lookup', valueKey: 'bank_name', labelKeys: ['bank_name'])),
      const MasterField('terms_and_conditions', 'Sale order terms and conditions', type: MF.multiline),
      statusField(),
    ],
  ),
  'masters-company-list': MasterConfig(
    title: 'Organization List',
    singular: 'Organization',
    path: '/masters/company-list',
    perms: MasterPerms.of('organizationlist'),
    actions: [_organizationBranches],
    fields: [
      const MasterField('name', 'Organization name', required: true, max: 150),
      const MasterField('code', 'Code', max: 50, inList: true),
      const MasterField('description', 'Description', type: MF.multiline),
      statusField(),
    ],
  ),
  'masters-technical-task-types': MasterConfig(
    title: 'Technical Task Types',
    singular: 'Task type',
    path: '/masters/options',
    listQuery: const {'group_key': 'technical_task.task_type'},
    paged: false,
    loadDetail: false,
    titleKeys: const ['label', 'value'],
    perms: MasterPerms.single('option_list.manage'),
    updateMethod: 'PUT',
    status: StatusStyle.statusField,
    prepare: (b, existing) => {
      if (existing == null) 'group_key': 'technical_task.task_type',
      'value': b['value'],
      'label': b['value'],
    },
    fields: const [MasterField('value', 'Task type', required: true, max: 200)],
  ),
  'masters-banks': MasterConfig(
    title: 'Banks',
    path: '/masters/banks',
    titleKeys: const ['bank_name'],
    perms: MasterPerms.of('bank'),
    updateMethod: 'PUT',
    prepare: (b, _) => {...b, if (b['ifsc_code'] != null) 'ifsc_code': '${b['ifsc_code']}'.toUpperCase()},
    fields: [
      const MasterField('bank_name', 'Bank name', required: true, max: 150),
      const MasterField('account_number', 'Account number', required: true, max: 50, inList: true),
      const MasterField('account_holder_name', 'Account holder name', required: true, max: 200),
      const MasterField('ifsc_code', 'IFSC code', required: true, max: 20, inList: true),
      const MasterField('branch', 'Branch', required: true, max: 150),
      statusField(),
    ],
  ),
  'masters-transport': MasterConfig(
    title: 'Transport',
    singular: 'Transporter',
    path: '/masters/transports',
    perms: MasterPerms.of('transport'),
    updateMethod: 'PUT',
    prepare: (b, _) => {...b, if (b['gst_number'] != null) 'gst_number': '${b['gst_number']}'.toUpperCase()},
    fields: [
      const MasterField('name', 'Name', required: true, max: 200),
      const MasterField('gst_number', 'GST number', required: true, max: 50, inList: true),
      const MasterField('mobile', 'Mobile', type: MF.phone, inList: true),
      statusField(),
    ],
  ),
  'masters-payment-terms': _nameOnly('Payment Terms', '/masters/payment-terms', 'payment_term'),
  'masters-lead-sources': _nameOnly('Lead Sources', '/masters/lead-sources', 'lead_source'),
  'masters-adjustment-purpose': _nameOnly('Adjustment Purposes', '/masters/adjustment-purposes', 'adjustment_purpose'),
  'masters-call-types': _nameOnly('Call Types', '/masters/call-types', 'call_type'),
};

MasterConfig _nameOnly(String title, String path, String perm, {String? singular}) => MasterConfig(
      title: title,
      singular: singular,
      path: path,
      perms: MasterPerms.of(perm),
      updateMethod: 'PUT',
      fields: [const MasterField('name', 'Name', required: true, max: 100), statusField()],
    );

// ========================================================================== Yinglima
// Yinglima routes use the plain create / update / delete codes (no `.manage`), PATCH for updates.
final Map<String, MasterConfig> yinglimaMasters = {
  'masters-cities': MasterConfig(
    title: 'Cities',
    path: '/masters/cities',
    perms: MasterPerms.of('city'),
    fields: [
      const MasterField('country_id', 'Country / national level', type: MF.lookup, required: true, lookup: _countriesYl),
      MasterField('state_id', 'Province', type: MF.lookup, required: true, lookup: _states('/masters/states'), inList: true),
      const MasterField('name', 'City name', required: true, max: 150),
      statusField(),
    ],
  ),
  'masters-states': MasterConfig(
    title: 'Provinces',
    path: '/masters/states',
    perms: MasterPerms.of('state'),
    fields: [
      const MasterField('country_id', 'Country / national level', type: MF.lookup, required: true, lookup: _countriesYl, inList: true),
      const MasterField('name', 'Province name', required: true, max: 150),
      const MasterField('code', 'Code', max: 50, inList: true),
      statusField(),
    ],
  ),
  'masters-countries': MasterConfig(
    title: 'Countries',
    path: '/masters/countries',
    perms: MasterPerms.of('country'),
    fields: [
      const MasterField('name', 'Country name', required: true, max: 150),
      const MasterField('code', 'ISO code', required: true, max: 10, inList: true),
      const MasterField('phone_code', 'Phone code', max: 10, inList: true),
      const MasterField('nationality', 'Nationality', max: 100),
      const MasterField('currency', 'Currency code', max: 10),
      statusField(),
    ],
  ),
  'masters-currencies': MasterConfig(
    title: 'Currencies',
    path: '/masters/currencies',
    perms: MasterPerms.of('currency'),
    fields: [
      const MasterField('name', 'Currency name', required: true, max: 100),
      const MasterField('code', 'Currency code (ISO 4217)', required: true, max: 10, inList: true),
      const MasterField('symbol', 'Symbol', max: 10, inList: true),
      const MasterField('decimal_places', 'Decimal places', type: MF.integer, defaultValue: 2),
      statusField(),
    ],
  ),
  'masters-uom': MasterConfig(
    title: 'Units of Measurement',
    singular: 'Unit of measurement',
    path: '/masters/uom',
    perms: MasterPerms.of('uom'),
    prepare: (b, _) => {...b, 'code': _uomCode('${b['name'] ?? ''}')},
    fields: [
      const MasterField('name', 'Name', required: true, max: 100),
      const MasterField('short_name', 'Short name', max: 20, inList: true),
      statusField(),
    ],
  ),
  'masters-hsn': MasterConfig(
    title: 'HSN Codes',
    singular: 'HSN code',
    path: '/masters/hsn',
    titleKeys: const ['code'],
    perms: MasterPerms.of('hsn'),
    fields: [
      const MasterField('code', 'HSN code', required: true, max: 20),
      const MasterField('gst_percent', 'GST %', type: MF.number, defaultValue: 0, inList: true),
      const MasterField('import_duty_percent', 'Import duty %', type: MF.number, defaultValue: 0, inList: true),
      const MasterField('purchase_vat_percent', 'Purchase VAT %', type: MF.number, defaultValue: 0),
      const MasterField('refund_vat_percent', 'Refund VAT %', type: MF.number, defaultValue: 0),
      const MasterField('description', 'Description', type: MF.multiline),
      statusField(),
    ],
  ),
  'masters-categories': MasterConfig(
    title: 'Categories',
    path: '/masters/product-categories',
    perms: MasterPerms.of('category'),
    fields: [
      const MasterField('name', 'Category name', required: true, max: 150),
      const MasterField('code', 'Code', max: 50, inList: true),
      statusField(),
    ],
  ),
  'masters-subcategories': MasterConfig(
    title: 'Sub Categories',
    singular: 'Sub category',
    path: '/masters/product-sub-categories',
    perms: MasterPerms.of('subcategory'),
    fields: [
      const MasterField('category_id', 'Category', type: MF.lookup, required: true, lookup: LookupSource('/masters/product-categories'), inList: true),
      const MasterField('name', 'Sub-category name', required: true, max: 150),
      const MasterField('code', 'Code', max: 50),
      statusField(),
    ],
  ),
  'masters-brands': MasterConfig(
    title: 'Brands',
    path: '/masters/brands',
    perms: MasterPerms.of('brand'),
    fields: [
      const MasterField('name', 'Brand name', required: true, max: 150),
      const MasterField('code', 'Code', max: 50, inList: true),
      statusField(),
    ],
  ),
  'masters-supplier-types': MasterConfig(
    title: 'Supplier Types',
    path: '/masters/supplier-types',
    perms: MasterPerms.of('suppliertype'),
    prepare: _code('ST'),
    fields: [const MasterField('name', 'Supplier type name', required: true, max: 150), statusField()],
  ),
  'masters-buyer-types': MasterConfig(
    title: 'Buyer Types',
    path: '/masters/buyer-types',
    perms: MasterPerms.of('buyertype'),
    status: StatusStyle.statusField, // no activate route in Yinglima: the web falls back to PATCH {status}
    prepare: _code('BT'),
    fields: [const MasterField('name', 'Buyer type name', required: true, max: 150), statusField()],
  ),
  'masters-company-list': MasterConfig(
    title: 'Organization List',
    singular: 'Organization',
    path: '/masters/company-list',
    perms: MasterPerms.of('organizationlist'),
    actions: [_organizationBranches],
    fields: [
      const MasterField('name', 'Organization name', required: true, max: 150),
      const MasterField('code', 'Code', max: 50, inList: true),
      const MasterField('description', 'Description', type: MF.multiline),
      statusField(),
    ],
  ),
  'masters-payment-modes': MasterConfig(
    title: 'Payment Modes',
    path: '/masters/payment-modes',
    perms: MasterPerms.of('payment_mode'),
    prepare: _code('PM'),
    fields: [
      const MasterField('name', 'Name', required: true, max: 150),
      const MasterField('account_type', 'Account type', inList: true),
      const MasterField('currency_code', 'Currency', type: MF.lookup, lookup: LookupSource('/masters/currencies', valueKey: 'code', labelKeys: ['code', 'name']), inList: true),
      const MasterField('description', 'Description', type: MF.multiline),
      statusField(),
    ],
  ),
  'masters-warehouses': MasterConfig(
    title: 'Warehouses',
    path: '/masters/warehouses',
    perms: MasterPerms.of('warehouse'),
    prepare: _code('WH'),
    fields: [
      const MasterField('name', 'Name', required: true, max: 150),
      const MasterField('location', 'Location', inList: true),
      const MasterField('description', 'Description', type: MF.multiline),
      statusField(),
    ],
  ),
};

// =================================================================== positions (both)
MasterConfig positionsConfig(ErpContext ctx) {
  final inhyma = ctx.target.key == 'inhyma';
  return MasterConfig(
    title: 'Positions',
    path: '/positions',
    perms: inhyma
        ? const MasterPerms(
            create: ['position.create', 'position.manage'],
            update: ['position.action', 'position.manage'],
            delete: ['position.action', 'position.bulk_action', 'position.manage'],
            toggle: ['position.action', 'position.bulk_action', 'position.manage'],
          )
        : const MasterPerms(create: ['position.create'], update: ['position.update'], delete: ['position.delete'], toggle: ['position.update']),
    actions: [
      MasterAction('Holders', Icons.people_outline, (context, ctx, row) async {
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => SimpleListScreen(
            ctx: ctx,
            title: 'Holders · ${row['name']}',
            path: '/positions/${row['id']}/holders',
            titleOf: (r) => pick(r, const ['employee_name', 'user_name', 'display_name', 'username', 'name']),
            subtitleOf: (r) => [pick(r, const ['department_name', 'department'], ''), pick(r, const ['assignment_type'], ''), if (r['is_primary'] == true) 'Primary']
                .where((s) => s.isNotEmpty)
                .join('  ·  '),
          ),
        ));
      }),
    ],
    fields: [
      const MasterField('name', 'Position name', required: true, max: 150),
      const MasterField('code', 'Code', max: 50, inList: true),
      const MasterField('description', 'Description', type: MF.multiline),
      const MasterField('status', 'Status', type: MF.select, options: {'ACTIVE': 'Active', 'INACTIVE': 'Inactive', 'ARCHIVED': 'Archived'}, defaultValue: 'ACTIVE'),
    ],
  );
}
