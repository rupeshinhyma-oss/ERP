import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/widgets/form_kit.dart';
import '../../auth/state/session_state.dart';

/// id/name lookup lists (`GET /masters/<x>/lookup`): countries, states, cities.
Future<List<Map<String, dynamic>>> idNameLookup(ErpContext ctx, String path) async {
  try {
    final d = await ctx.api.get(path);
    final list = d is List ? d : (d is Map ? (d['items'] ?? const []) : const []);
    return (list as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  } on ApiException {
    return const [];
  }
}

Future<Map<String, dynamic>?> pickFromList(BuildContext context, String title, List<Map<String, dynamic>> rows) => showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) {
        var q = '';
        return StatefulBuilder(
          builder: (c, setS) {
            final shown = rows.where((r) => '${r['name'] ?? r['label'] ?? ''}'.toLowerCase().contains(q.toLowerCase())).take(200).toList();
            return SafeArea(
              child: SizedBox(
                height: MediaQuery.of(c).size.height * 0.75,
                child: Column(children: [
                  Padding(padding: const EdgeInsets.all(12), child: TextField(autofocus: true, decoration: InputDecoration(hintText: 'Search $title', prefixIcon: const Icon(Icons.search), isDense: true), onChanged: (v) => setS(() => q = v))),
                  Expanded(child: ListView(children: [for (final r in shown) ListTile(title: Text('${r['name'] ?? r['label'] ?? ''}'), onTap: () => Navigator.pop(c, r))])),
                ]),
              ),
            );
          },
        );
      },
    );

/// Create or edit a buyer / supplier (POST or PATCH /buyers | /suppliers) — the shared contact shape used by
/// Yinglima buyers & suppliers and Inhyma purchase suppliers.  Location comes from the country / state / city masters.
class ContactFormScreen extends StatefulWidget {
  const ContactFormScreen({super.key, required this.ctx, required this.path, required this.supplier, this.existing});
  final ErpContext ctx;
  final String path;
  final bool supplier;
  final Map<String, dynamic>? existing;
  @override
  State<ContactFormScreen> createState() => _ContactFormScreenState();
}

class _ContactFormScreenState extends State<ContactFormScreen> {
  late final Map<String, dynamic> e = widget.existing ?? const {};
  late final name = TextEditingController(text: e['company_name']?.toString());
  late final salutation = TextEditingController(text: e['contact_salutation']?.toString());
  late final contact = TextEditingController(text: e['contact_full_name']?.toString());
  late final designation = TextEditingController(text: e['contact_designation']?.toString());
  late final calling = TextEditingController(text: e['contact_calling_number']?.toString());
  late final whatsapp = TextEditingController(text: e['contact_whatsapp_number']?.toString());
  late final wechat = TextEditingController(text: e['contact_wechat_number']?.toString());
  late final emails = TextEditingController(text: e['emails'] is List ? (e['emails'] as List).join(', ') : '');
  late final address = TextEditingController(text: e['address']?.toString());
  late final website = TextEditingController(text: (e['website'] ?? e['primary_website'])?.toString());
  late final taxId = TextEditingController(text: e['tax_id_number']?.toString());
  late final brands = TextEditingController(text: e['brand_description']?.toString());
  late final potentialReason = TextEditingController(text: e['potential_reason']?.toString());
  late final remarks = TextEditingController(text: e['overall_remarks']?.toString());
  late String? grade = (widget.supplier ? e['supplier_grade'] : e['buyer_grade'])?.toString();
  late String? status = e['current_status']?.toString();
  late String? potential = e['potential']?.toString();
  late Map<String, dynamic>? country = e['country_id'] == null ? null : {'id': e['country_id'], 'name': 'Saved country'};
  late Map<String, dynamic>? state = e['state_id'] == null ? null : {'id': e['state_id'], 'name': 'Saved state'};
  late Map<String, dynamic>? city = e['city_id'] == null ? null : {'id': e['city_id'], 'name': 'Saved city'};

  @override
  void initState() {
    super.initState();
    // Resolve saved ids to names for display.
    Future<void> resolve(String path, String key, void Function(Map<String, dynamic>) set) async {
      if (e[key] == null) return;
      final rows = await idNameLookup(widget.ctx, path);
      final hit = rows.where((r) => '${r['id']}' == '${e[key]}').toList();
      if (hit.isNotEmpty && mounted) setState(() => set(hit.first));
    }

    resolve('/masters/countries/lookup', 'country_id', (r) => country = r);
    resolve('/masters/states/lookup', 'state_id', (r) => state = r);
    resolve('/masters/cities/lookup', 'city_id', (r) => city = r);
  }

  @override
  void dispose() {
    for (final c in [name, salutation, contact, designation, calling, whatsapp, wechat, emails, address, website, taxId, brands, potentialReason, remarks]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _picker(String label, Map<String, dynamic>? value, String path, ValueChanged<Map<String, dynamic>> onPick, {bool required = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: OutlinedButton.icon(
          icon: const Icon(Icons.place_outlined),
          label: Text(value == null ? '$label${required ? ' *' : ''}' : '$label: ${value['name']}'),
          onPressed: () async {
            final rows = await idNameLookup(widget.ctx, path);
            if (!mounted) return;
            final r = await pickFromList(context, label.toLowerCase(), rows);
            if (r != null) setState(() => onPick(r));
          },
        ),
      );

  Future<void> _save() async {
    final creating = widget.existing == null;
    if (creating && country == null) throw ApiException(message: 'Choose the country.');
    if (creating && widget.supplier && (state == null || city == null)) throw ApiException(message: 'Choose the state and city.');
    String? v(TextEditingController c) => FormKit.v(c);
    final body = <String, dynamic>{
      'company_name': name.text.trim(),
      'contact_salutation': v(salutation),
      'contact_full_name': v(contact),
      'contact_designation': v(designation),
      'contact_calling_number': v(calling),
      'contact_whatsapp_number': v(whatsapp),
      'contact_wechat_number': v(wechat),
      'emails': emails.text.split(RegExp(r'[,;\s]+')).where((s) => s.contains('@')).toList(),
      'address': v(address),
      widget.supplier ? 'primary_website' : 'website': v(website),
      'tax_id_number': v(taxId),
      if (widget.supplier) 'brand_description': v(brands),
      widget.supplier ? 'supplier_grade' : 'buyer_grade': grade,
      'current_status': status,
      'potential': potential,
      'potential_reason': v(potentialReason),
      'overall_remarks': v(remarks),
      if (country != null) 'country_id': '${country!['id']}',
      if (state != null) 'state_id': '${state!['id']}',
      if (city != null) 'city_id': '${city!['id']}',
    };
    if (creating) {
      body.removeWhere((_, value) => value == null);
      await widget.ctx.api.post(widget.path, body: body);
    } else {
      await widget.ctx.api.patch('${widget.path}/${e['id']}', body: body);
    }
  }

  @override
  Widget build(BuildContext context) {
    final what = widget.supplier ? 'supplier' : 'buyer';
    return FormPage(
      title: widget.existing == null ? 'New $what' : 'Edit $what',
      onSave: _save,
      children: [
        FormKit.text(name, 'Company name', required: true),
        _picker('Country', country, '/masters/countries/lookup', (r) => country = r, required: widget.existing == null),
        _picker('State / province', state, '/masters/states/lookup', (r) => state = r, required: widget.supplier && widget.existing == null),
        _picker('City', city, '/masters/cities/lookup', (r) => city = r, required: widget.supplier && widget.existing == null),
        FormKit.text(address, 'Address', lines: 2),
        FormKit.section('Main contact'),
        FormKit.text(salutation, 'Salutation'),
        FormKit.text(contact, 'Contact name'),
        FormKit.text(designation, 'Designation'),
        FormKit.text(calling, 'Calling number', keyboard: TextInputType.phone),
        FormKit.text(whatsapp, 'WhatsApp number', keyboard: TextInputType.phone),
        if (widget.supplier) FormKit.text(wechat, 'WeChat'),
        FormKit.text(emails, 'Emails (comma separated)', keyboard: TextInputType.emailAddress),
        FormKit.section('Business'),
        FormKit.text(website, 'Website', keyboard: TextInputType.url),
        FormKit.text(taxId, 'Tax ID'),
        if (widget.supplier) FormKit.text(brands, 'Brands'),
        FormKit.dropdown<String>('Grade', grade, const {'A': 'A', 'B': 'B', 'C': 'C'}, (x) => setState(() => grade = x)),
        FormKit.dropdown<String>('Current status', status, const {'new': 'New', 'existing': 'Existing'}, (x) => setState(() => status = x)),
        FormKit.dropdown<String>('Potential', potential, const {'yes': 'Yes', 'no': 'No'}, (x) => setState(() => potential = x)),
        if (potential == 'no') FormKit.text(potentialReason, 'Reason (no potential)', required: true),
        FormKit.text(remarks, 'Overall remarks', lines: 2),
      ],
    );
  }
}
