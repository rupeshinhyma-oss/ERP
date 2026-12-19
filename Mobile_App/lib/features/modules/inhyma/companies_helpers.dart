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

/// Indian GSTIN 2-digit state code map matching Inhyma_ERP `Companies.tsx`.
const Map<String, String> gstStateCodeMap = {
  '01': 'Jammu and Kashmir',
  '02': 'Himachal Pradesh',
  '03': 'Punjab',
  '04': 'Chandigarh',
  '05': 'Uttarakhand',
  '06': 'Haryana',
  '07': 'Delhi',
  '08': 'Rajasthan',
  '09': 'Uttar Pradesh',
  '10': 'Bihar',
  '11': 'Sikkim',
  '12': 'Arunachal Pradesh',
  '13': 'Nagaland',
  '14': 'Manipur',
  '15': 'Mizoram',
  '16': 'Tripura',
  '17': 'Meghalaya',
  '18': 'Assam',
  '19': 'West Bengal',
  '20': 'Jharkhand',
  '21': 'Odisha',
  '22': 'Chhattisgarh',
  '23': 'Madhya Pradesh',
  '24': 'Gujarat',
  '26': 'Dadra and Nagar Haveli and Daman and Diu',
  '27': 'Maharashtra',
  '29': 'Karnataka',
  '30': 'Goa',
  '31': 'Lakshadweep',
  '32': 'Kerala',
  '33': 'Tamil Nadu',
  '34': 'Puducherry',
  '35': 'Andaman and Nicobar Islands',
  '36': 'Telangana',
  '37': 'Andhra Pradesh',
  '38': 'Ladakh',
};

const List<String> defaultBusinessTypes = ['B2B', 'B2C'];
const List<String> defaultBusinessCategories = ['Manufacturer', 'Trader'];
const List<String> defaultMonthlyTurnovers = [
  '0-25 L',
  '25-50 L',
  '50-100 L',
  '100-200 L',
  'Above 200 lakhs',
];
const List<String> defaultPotentialBusinesses = [
  '0-2 L',
  '2-5 L',
  '5-10 L',
  '10-20 L',
  'Above 20 lakhs',
];
const List<String> defaultDirectImportOptions = ['Yes', 'No'];
const List<String> defaultImportVolumes = ['10-25L', '25-50L', 'Above 50L'];
const List<String> defaultSalutations = ['Mr.', 'Mrs.', 'Ms.', 'Dr.'];

/// Fine-grained RBAC flags matching Inhyma_ERP `CompaniesPage`.
class CompanyAccess {
  CompanyAccess._({
    required this.canView,
    required this.canQuickAdd,
    required this.canCreate,
    required this.canUpdate,
    required this.canDelete,
    required this.canExport,
    required this.canImport,
    required this.canBulkAction,
    required this.canEditGrade,
    required this.canEditPotential,
    required this.canViewLeads,
    required this.canCreateLeads,
  });

  factory CompanyAccess.from(ErpContext ctx) {
    final admin = ctx.isSuperAdmin || ctx.can('company.manage');
    return CompanyAccess._(
      canView: admin || ctx.can('company.view'),
      canQuickAdd: admin || ctx.can('company.quick_add'),
      canCreate: admin || ctx.can('company.create'),
      canUpdate: admin || ctx.can('company.update'),
      canDelete: admin || ctx.can('company.delete'),
      canExport: admin || ctx.can('company.export'),
      canImport: admin || ctx.can('company.import'),
      canBulkAction: admin || ctx.can('company.bulk_action'),
      canEditGrade: admin || ctx.can('company.grade_edit'),
      canEditPotential: admin || ctx.can('company.potential_edit'),
      canViewLeads: ctx.isSuperAdmin || ctx.canAny(['crm.leads.view', 'crm.leads.manage']),
      canCreateLeads: ctx.isSuperAdmin || ctx.canAny(['crm.leads.view', 'crm.leads.create', 'crm.leads.manage']),
    );
  }

  final bool canView;
  final bool canQuickAdd;
  final bool canCreate;
  final bool canUpdate;
  final bool canDelete;
  final bool canExport;
  final bool canImport;
  final bool canBulkAction;
  final bool canEditGrade;
  final bool canEditPotential;
  final bool canViewLeads;
  final bool canCreateLeads;

  bool get canAnyCreate => canCreate || canQuickAdd;
}

/// Conditional-visibility rules matching Inhyma_ERP `lib/companyFields.ts`.
bool showsMonthlyTurnover(String? companyType) {
  final t = (companyType ?? '').trim().toUpperCase();
  return t == 'B2B' || t == 'B2C';
}

bool showsSector(String? companyType) => (companyType ?? '').trim().toUpperCase() == 'B2C';

bool showsDirectImportCluster(String? companyType) => (companyType ?? '').trim().toUpperCase() == 'B2B';

bool showsImportSubFields(String? companyType, String? directImport) =>
    showsDirectImportCluster(companyType) && (directImport ?? '').trim() == 'Yes';

bool showsPotentialReason(String? potential) => (potential ?? '').trim().toLowerCase() == 'no';

bool showsPotentialBusinessPerMonth(String? potential) => (potential ?? '').trim().toLowerCase() == 'yes';

class CompanyFilterVisibility {
  const CompanyFilterVisibility({
    required this.potentialPerMonth,
    required this.monthlyTurnover,
    required this.sector,
    required this.directImport,
    required this.monthlyImportVolume,
  });

  final bool potentialPerMonth;
  final bool monthlyTurnover;
  final bool sector;
  final bool directImport;
  final bool monthlyImportVolume;
}

CompanyFilterVisibility companyFilterVisibility({
  String? businessType,
  String? potential,
  String? directImport,
}) {
  final b2b = (businessType ?? '').trim().toUpperCase() == 'B2B';
  return CompanyFilterVisibility(
    potentialPerMonth: (potential ?? '').trim().toLowerCase() == 'yes',
    monthlyTurnover: b2b,
    sector: !b2b,
    directImport: b2b,
    monthlyImportVolume: b2b && (directImport ?? '').trim() == 'Yes',
  );
}

/// Completed years since birth date (`DD-MM-YYYY` or `YYYY-MM-DD`), matching web `computeAge`.
int? computeContactAge(String? birthDate, [DateTime? today]) {
  final dob = Fmt.parseDate(birthDate);
  if (dob == null) return null;
  final now = today ?? DateTime.now();
  var age = now.year - dob.year;
  if (now.month < dob.month || (now.month == dob.month && now.day < dob.day)) {
    age -= 1;
  }
  return age >= 0 ? age : null;
}

/// Completed years since GST registration date, matching web `computeCompanyAge`.
String computeCompanyAgeYears(DateTime? registration, [DateTime? today]) {
  if (registration == null) return '';
  final now = today ?? DateTime.now();
  final reg = DateTime(registration.year, registration.month, registration.day);
  final ref = DateTime(now.year, now.month, now.day);
  if (reg.isAfter(ref)) return '';
  final years = ref.year - reg.year - ((ref.month < reg.month || (ref.month == reg.month && ref.day < reg.day)) ? 1 : 0);
  return '$years';
}

bool isValidCompanyEmail(String email) {
  final s = email.trim();
  if (s.isEmpty) return true;
  return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(s);
}

/// Filters company categories by Business Type (B2B -> Traditional/Non Traditional; B2C -> Corporate/SME).
List<Map<String, String>> filterCompanyCategories(
  List<Map<String, dynamic>> raw,
  String? companyType,
) {
  final list = raw.isNotEmpty
      ? raw
          .map((e) => {
                'name': '${e['name'] ?? ''}'.trim(),
                'business_type': '${e['business_type'] ?? ''}'.trim().toUpperCase(),
              })
          .where((e) => e['name']!.isNotEmpty)
          .toList()
      : [
          {'name': 'Traditional', 'business_type': 'B2B'},
          {'name': 'Non Traditional', 'business_type': 'B2B'},
          {'name': 'Corporate', 'business_type': 'B2C'},
          {'name': 'SME', 'business_type': 'B2C'},
        ];
  final t = (companyType ?? '').trim().toUpperCase();
  if (t == 'B2B' || t == 'B2C') {
    final matching = list.where((c) => c['business_type'] == t || c['business_type']!.isEmpty).toList();
    if (matching.isNotEmpty) return matching;
  }
  return list;
}

/// Cached reference lookups used across Companies list, filter sheet, form, and detail view.
class CompanyLookups {
  const CompanyLookups({
    this.countries = const [],
    this.states = const [],
    this.districts = const [],
    this.cities = const [],
    this.salesPersons = const [],
    this.categories = const [],
    this.sectors = const [],
    this.productCategories = const [],
    this.productSubCategories = const [],
    this.products = const [],
  });

  final List<Map<String, dynamic>> countries;
  final List<Map<String, dynamic>> states;
  final List<Map<String, dynamic>> districts;
  final List<Map<String, dynamic>> cities;
  final List<Map<String, dynamic>> salesPersons;
  final List<Map<String, dynamic>> categories;
  final List<Map<String, dynamic>> sectors;
  final List<Map<String, dynamic>> productCategories;
  final List<Map<String, dynamic>> productSubCategories;
  final List<Map<String, dynamic>> products;

  static Future<CompanyLookups> load(ErpContext ctx) async {
    final res = await Future.wait([
      fetchLookup(ctx, '/masters/countries/lookup'),
      fetchLookup(ctx, '/masters/states/lookup'),
      fetchLookup(ctx, '/masters/districts/lookup'),
      fetchLookup(ctx, '/masters/cities/lookup'),
      fetchLookup(ctx, '/companies/sales-persons'),
      fetchLookup(ctx, '/masters/company-categories/lookup'),
      fetchLookup(ctx, '/masters/company-sectors/lookup'),
      fetchLookup(ctx, '/masters/product-categories/lookup'),
      fetchLookup(ctx, '/masters/product-sub-categories/lookup'),
      fetchLookup(ctx, '/masters/products/lookup'),
    ]);
    return CompanyLookups(
      countries: res[0],
      states: res[1],
      districts: res[2],
      cities: res[3],
      salesPersons: res[4],
      categories: res[5],
      sectors: res[6],
      productCategories: res[7],
      productSubCategories: res[8],
      products: res[9],
    );
  }

  String? nameById(List<Map<String, dynamic>> rows, dynamic id) {
    if (id == null) return null;
    final needle = '$id'.trim();
    if (needle.isEmpty) return null;
    for (final r in rows) {
      if ('${r['id']}' == needle) {
        final lbl = lookupLabel(r);
        if (lbl.isNotEmpty) return lbl;
      }
    }
    return null;
  }

  List<String> namesByIds(List<Map<String, dynamic>> rows, dynamic ids) {
    if (ids is! List) return const [];
    final out = <String>[];
    for (final id in ids) {
      final n = nameById(rows, id);
      if (n != null && n.isNotEmpty) out.add(n);
    }
    return out;
  }

  String? salesPersonName(dynamic id) {
    if (id == null) return null;
    final needle = '$id'.trim();
    if (needle.isEmpty) return null;
    for (final u in salesPersons) {
      if ('${u['id']}' == needle) {
        final n = '${u['display_name'] ?? u['full_name'] ?? u['username'] ?? ''}'.trim();
        if (n.isNotEmpty) return n;
      }
    }
    return null;
  }

  Map<String, String> asIdMap(List<Map<String, dynamic>> rows, {bool includeBlank = false}) {
    final map = <String, String>{};
    if (includeBlank) map['blank'] = 'Blank';
    for (final r in rows) {
      final id = r['id']?.toString() ?? '';
      final lbl = lookupLabel(r);
      if (id.isNotEmpty && lbl.isNotEmpty) map[id] = lbl;
    }
    return map;
  }
}

/// Interactive Companies filter bottom sheet matching web's cascading geo filters,
/// conditional filter visibility, and "Blank" option support.
Future<Map<String, String>?> showCompanyFilterSheet(
  BuildContext context, {
  required ErpContext ctx,
  required CompanyLookups lookups,
  required Map<String, String> current,
  required List<String> turnoverOptions,
  required List<String> potentialBizOptions,
  required List<String> businessCategories,
  required List<String> importVolumes,
}) {
  final values = Map<String, String>.from(current);
  var districtsForState = <Map<String, dynamic>>[];
  var citiesForSelection = <Map<String, dynamic>>[];
  var loadingGeo = false;

  void syncLocalGeo(String? stId, String? distId) {
    if (stId == null || stId.isEmpty) {
      districtsForState = const [];
      citiesForSelection = const [];
      return;
    }
    districtsForState = lookups.districts.where((d) => '${d['state_id'] ?? ''}' == stId).toList();
    if (distId != null && distId.isNotEmpty && distId != 'blank') {
      citiesForSelection = lookups.cities
          .where((c) => '${c['district_id'] ?? ''}' == distId || (c['district_id'] == null && '${c['state_id'] ?? ''}' == stId))
          .toList();
    } else if (districtsForState.isEmpty) {
      citiesForSelection = lookups.cities.where((c) => '${c['state_id'] ?? ''}' == stId).toList();
    } else {
      citiesForSelection = const [];
    }
  }

  syncLocalGeo(values['state_id'], values['district_id']);

  return showModalBottomSheet<Map<String, String>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetCtx) => StatefulBuilder(
      builder: (sheetCtx, setS) {
        final vis = companyFilterVisibility(
          businessType: values['company_type'],
          potential: values['potential'],
          directImport: values['direct_import_from_china'],
        );

        if (!vis.potentialPerMonth) values.remove('potential_business_per_month');
        if (!vis.monthlyTurnover) values.remove('monthly_turnover');
        if (!vis.sector) values.remove('sector');
        if (!vis.directImport) values.remove('direct_import_from_china');
        if (!vis.monthlyImportVolume) values.remove('monthly_import_volume');

        final cats = filterCompanyCategories(lookups.categories, values['company_type']);
        final catMap = <String, String>{
          'blank': 'Blank',
          for (final c in cats) c['name']!: c['name']!,
        };
        final sectorNames = lookups.sectors.isNotEmpty
            ? lookups.sectors.map((s) => '${s['name'] ?? ''}').where((s) => s.isNotEmpty).toList()
            : ['Dairy', 'Beverage', 'Confectionery', 'Pharma', 'Cosmetics', 'Food', 'Chemical', 'Other'];

        Future<void> refreshServerGeo() async {
          final stId = values['state_id'];
          final distId = values['district_id'];
          if (stId == null || stId.isEmpty) return;
          setS(() => loadingGeo = true);
          try {
            final dList = await fetchLookup(ctx, '/masters/districts/lookup', query: {'state_id': stId});
            List<Map<String, dynamic>> cList = const [];
            if (distId != null && distId.isNotEmpty && distId != 'blank') {
              cList = await fetchLookup(ctx, '/masters/cities/lookup', query: {'district_id': distId, 'state_id': stId});
            } else if (dList.isEmpty) {
              cList = await fetchLookup(ctx, '/masters/cities/lookup', query: {'state_id': stId});
            }
            if (!sheetCtx.mounted) return;
            setS(() {
              if (dList.isNotEmpty) districtsForState = dList;
              if (cList.isNotEmpty || (distId != null && distId.isNotEmpty && distId != 'blank')) {
                citiesForSelection = cList;
              }
            });
          } finally {
            if (sheetCtx.mounted) setS(() => loadingGeo = false);
          }
        }

        Widget dd(String key, String label, Map<String, String> options, {bool enabled = true, String? disabledHint, ValueChanged<String>? onChanged}) {
          final currentVal = options.containsKey(values[key]) ? values[key]! : '';
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DropdownButtonFormField<String>(
              value: currentVal,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: label,
                isDense: true,
                hintText: disabledHint,
              ),
              items: [
                if (!options.containsKey('')) DropdownMenuItem(value: '', child: Text(enabled ? 'All' : (disabledHint ?? 'All'))),
                for (final e in options.entries) DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: !enabled
                  ? null
                  : (v) {
                      final next = v ?? '';
                      if (onChanged != null) {
                        onChanged(next);
                      } else {
                        setS(() {
                          if (next.isEmpty) {
                            values.remove(key);
                          } else {
                            values[key] = next;
                          }
                        });
                      }
                    },
            ),
          );
        }

        final stateMap = lookups.asIdMap(lookups.states);
        final districtMap = <String, String>{
          'blank': 'Blank',
          for (final d in districtsForState)
            if (d['id'] != null) '${d['id']}': lookupLabel(d),
        };
        final cityMap = <String, String>{
          'blank': 'Blank',
          for (final c in citiesForSelection)
            if (c['id'] != null) '${c['id']}': lookupLabel(c),
        };
        final countryMap = lookups.asIdMap(lookups.countries);
        final salesPersonMap = <String, String>{
          'blank': 'Blank',
          for (final sp in lookups.salesPersons)
            if (sp['id'] != null) '${sp['id']}': '${sp['display_name'] ?? sp['full_name'] ?? sp['username'] ?? ''}',
        };
        final subCatMap = lookups.asIdMap(lookups.productSubCategories, includeBlank: true);
        final productMap = lookups.asIdMap(lookups.products, includeBlank: true);

        final hasState = (values['state_id'] ?? '').isNotEmpty;
        final districtPicked = (values['district_id'] ?? '').isNotEmpty && values['district_id'] != 'blank';
        final cityLocked = !hasState || (districtsForState.isNotEmpty && !districtPicked);

        return SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetCtx).size.height * 0.85,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(children: [
                  const Expanded(child: Text('Filter Companies', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                  if (loadingGeo) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                ]),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  children: [
                    dd('company_type', 'Business Type', const {'B2B': 'B2B', 'B2C': 'B2C', 'blank': 'Blank'}, onChanged: (v) {
                      setS(() {
                        if (v.isEmpty) {
                          values.remove('company_type');
                        } else {
                          values['company_type'] = v;
                        }
                      });
                    }),
                    dd('current_status', 'Current Status', const {'new': 'New', 'existing': 'Existing', 'active': 'Active', 'inactive': 'Inactive', 'blank': 'Blank'}),
                    if (countryMap.isNotEmpty) dd('country_id', 'Country', countryMap),
                    if (stateMap.isNotEmpty)
                      dd('state_id', 'State', stateMap, onChanged: (v) {
                        setS(() {
                          if (v.isEmpty) {
                            values.remove('state_id');
                          } else {
                            values['state_id'] = v;
                          }
                          values.remove('district_id');
                          values.remove('city_id');
                          syncLocalGeo(values['state_id'], null);
                        });
                        if (v.isNotEmpty) refreshServerGeo();
                      }),
                    dd(
                      'district_id',
                      'District',
                      districtMap,
                      enabled: hasState,
                      disabledHint: 'Select State First',
                      onChanged: (v) {
                        setS(() {
                          if (v.isEmpty) {
                            values.remove('district_id');
                          } else {
                            values['district_id'] = v;
                          }
                          values.remove('city_id');
                          syncLocalGeo(values['state_id'], values['district_id']);
                        });
                        refreshServerGeo();
                      },
                    ),
                    dd(
                      'city_id',
                      'City',
                      cityMap,
                      enabled: !cityLocked,
                      disabledHint: !hasState ? 'Select State First' : 'Select District First',
                    ),
                    dd('company_category', 'Category', catMap),
                    dd('company_grade', 'Client Grade', const {'A': 'A', 'B': 'B', 'C': 'C', 'blank': 'Blank'}),
                    dd('potential', 'Potential', const {'yes': 'Yes', 'no': 'No', 'blank': 'Blank'}, onChanged: (v) {
                      setS(() {
                        if (v.isEmpty) {
                          values.remove('potential');
                        } else {
                          values['potential'] = v;
                        }
                      });
                    }),
                    if (vis.potentialPerMonth)
                      dd('potential_business_per_month', 'Potential business / month', {
                        'blank': 'Blank',
                        for (final o in potentialBizOptions) o: o,
                      }),
                    if (vis.monthlyTurnover)
                      dd('monthly_turnover', 'Monthly Turnover', {
                        'blank': 'Blank',
                        for (final o in turnoverOptions) o: o,
                      }),
                    if (vis.sector)
                      dd('sector', 'Sector', {
                        for (final s in sectorNames) s: s,
                        'blank': 'Blank',
                      }),
                    dd('business_category', 'Business Category', {
                      for (final o in businessCategories) o: o,
                      'blank': 'Blank',
                    }),
                    if (vis.directImport)
                      dd('direct_import_from_china', 'Direct Import from China?', const {'Yes': 'Yes', 'No': 'No', 'blank': 'Blank'}, onChanged: (v) {
                        setS(() {
                          if (v.isEmpty) {
                            values.remove('direct_import_from_china');
                          } else {
                            values['direct_import_from_china'] = v;
                          }
                        });
                      }),
                    if (vis.monthlyImportVolume)
                      dd('monthly_import_volume', 'Monthly Import Volume', {
                        'blank': 'Blank',
                        for (final o in importVolumes) o: o,
                      }),
                    dd('visited_factory_office', 'Visited Factory / Office', const {'true': 'Yes', 'false': 'No', 'blank': 'Blank'}),
                    if (salesPersonMap.length > 1) dd('sales_person_id', 'Sales Person', salesPersonMap),
                    if (subCatMap.length > 1) dd('sub_category_id', 'Sub-Category', subCatMap),
                    if (productMap.length > 1) dd('product_id', 'Product Supplied', productMap),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Row(children: [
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
                      onPressed: () => Navigator.pop(sheetCtx, Map<String, String>.from(values)..removeWhere((_, v) => v.isEmpty)),
                      child: const Text('Apply'),
                    ),
                  ),
                ]),
              ),
            ]),
          ),
        );
      },
    ),
  );
}

/// Exports `/companies/export?format=csv|xlsx` and opens it with the phone viewer.
Future<void> exportCompaniesFile(BuildContext context, ErpContext ctx, String format) async {
  final messenger = ScaffoldMessenger.of(context);
  final ext = format.toLowerCase() == 'xlsx' ? 'xlsx' : 'csv';
  messenger.showSnackBar(SnackBar(content: Text('Exporting companies ($ext)…'), duration: const Duration(seconds: 20)));
  try {
    final dir = await getTemporaryDirectory();
    final now = DateTime.now();
    final name = 'Companies_${now.day.toString().padLeft(2, '0')}-${now.month.toString().padLeft(2, '0')}-${now.year}.$ext';
    final file = File('${dir.path}/$name');
    final r = await ctx.api.dio.get<List<int>>(
      '/companies/export',
      queryParameters: {'format': ext},
      options: Options(responseType: ResponseType.bytes),
    );
    await file.writeAsBytes(r.data ?? const []);
    messenger.hideCurrentSnackBar();
    final res = await OpenFilex.open(file.path);
    if (res.type != ResultType.done && context.mounted) {
      showSnack(context, 'Saved to ${file.path} (${res.message}).');
    }
  } on DioException catch (e) {
    messenger.hideCurrentSnackBar();
    if (context.mounted) showSnack(context, ApiException.fromDio(e).message, error: true);
  }
}

/// Opens a sheet to pick a CSV/XLSX file and upload it to `POST /companies/import`.
Future<bool?> showCompanyImportSheet(BuildContext context, ErpContext ctx) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetCtx) {
      var updateExisting = false;
      PlatformFile? selectedFile;
      var uploading = false;
      String? error;
      Map<String, dynamic>? summary;

      return StatefulBuilder(
        builder: (sheetCtx, setS) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 20 + MediaQuery.of(sheetCtx).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('Import Companies (CSV / XLSX)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 6),
                const Text(
                  'Upload bulk company profiles, GST numbers, contacts, and business classifications.',
                  style: TextStyle(fontSize: 12.5, color: AppColors.slate500),
                ),
                const SizedBox(height: 14),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Add New Only')),
                    ButtonSegment(value: true, label: Text('Add & Update Existing')),
                  ],
                  selected: {updateExisting},
                  onSelectionChanged: uploading ? null : (s) => setS(() => updateExisting = s.first),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  icon: const Icon(Icons.upload_file),
                  label: Text(selectedFile == null ? 'Select CSV or Excel file' : selectedFile!.name, overflow: TextOverflow.ellipsis),
                  onPressed: uploading
                      ? null
                      : () async {
                          final picked = await FilePicker.pickFile(
                            type: FileType.custom,
                            allowedExtensions: const ['csv', 'xlsx', 'xls'],
                          );
                          if (picked != null && picked.path != null) {
                            setS(() {
                              selectedFile = picked;
                              error = null;
                            });
                          }
                        },
                ),
                if (error != null) ...[
                  const SizedBox(height: 10),
                  ErrorBanner(error!),
                ],
                if (summary != null) ...[
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('Import Summary', style: TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Text(
                          'Rows: ${summary!['total_rows'] ?? 0} · Created: ${summary!['created'] ?? 0} · '
                          'Updated: ${summary!['updated'] ?? 0} · Unchanged: ${summary!['unchanged'] ?? 0} · '
                          'Failed: ${summary!['failed'] ?? 0}',
                          style: const TextStyle(fontSize: 13),
                        ),
                        if ((summary!['duplicate_count'] ?? 0) is int && (summary!['duplicate_count'] as int) > 0)
                          Text('Duplicates skipped: ${summary!['duplicate_count']}', style: const TextStyle(fontSize: 12.5, color: AppColors.warning)),
                        if (summary!['errors'] is List && (summary!['errors'] as List).isNotEmpty) ...[
                          const SizedBox(height: 6),
                          for (final err in (summary!['errors'] as List).take(5))
                            Text('• $err', style: const TextStyle(fontSize: 12, color: AppColors.danger)),
                        ],
                      ]),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      style: inlineOutlinedStyle(),
                      onPressed: () => Navigator.pop(sheetCtx, summary != null),
                      child: Text(summary != null ? 'Done' : 'Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      style: inlineFilledStyle(),
                      onPressed: uploading || selectedFile == null || selectedFile!.path == null
                          ? null
                          : () async {
                              setS(() {
                                uploading = true;
                                error = null;
                              });
                              try {
                                final form = FormData.fromMap({
                                  'file': await MultipartFile.fromFile(selectedFile!.path!, filename: selectedFile!.name),
                                });
                                final r = await ctx.api.dio.post(
                                  '/companies/import',
                                  queryParameters: {'update_existing': updateExisting},
                                  data: form,
                                );
                                final data = r.data is Map ? (r.data['data'] ?? r.data) : r.data;
                                if (sheetCtx.mounted) {
                                  setS(() => summary = data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{});
                                }
                              } on DioException catch (e) {
                                if (sheetCtx.mounted) setS(() => error = ApiException.fromDio(e).message);
                              } finally {
                                if (sheetCtx.mounted) setS(() => uploading = false);
                              }
                            },
                      child: uploading
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Text('Import Now'),
                    ),
                  ),
                ]),
              ]),
            ),
          ),
        ),
      );
    },
  );
}
