import 'package:flutter/material.dart';

import '../../../../core/widgets/form_kit.dart';
import '../../../auth/state/session_state.dart';

/// Create (POST /companies) or edit (PATCH /companies/{id}) a company with the fields used day to day
/// on the web form; the rest stay as they are when editing.
class CompanyFormScreen extends StatefulWidget {
  const CompanyFormScreen({super.key, required this.ctx, this.existing});
  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  @override
  State<CompanyFormScreen> createState() => _CompanyFormScreenState();
}

class _CompanyFormScreenState extends State<CompanyFormScreen> {
  late final Map<String, dynamic> e = widget.existing ?? const {};
  late final name = TextEditingController(text: e['company_name']?.toString());
  late final salutation = TextEditingController(text: e['contact_salutation']?.toString());
  late final contact = TextEditingController(text: e['contact_full_name']?.toString());
  late final designation = TextEditingController(text: e['contact_designation']?.toString());
  late final calling = TextEditingController(text: e['contact_calling_number']?.toString());
  late final whatsapp = TextEditingController(text: e['contact_whatsapp_number']?.toString());
  late final emails = TextEditingController(text: e['emails'] is List ? (e['emails'] as List).join(', ') : e['emails']?.toString());
  late final address = TextEditingController(text: e['address']?.toString());
  late final area = TextEditingController(text: e['area']?.toString());
  late final town = TextEditingController(text: e['town']?.toString());
  late final district = TextEditingController(text: e['district']?.toString());
  late final pincode = TextEditingController(text: e['pincode']?.toString());
  late final gst = TextEditingController(text: e['tax_id_number']?.toString());
  late final business = TextEditingController(text: e['product_manufacture_or_supply']?.toString());
  late final potentialReason = TextEditingController(text: e['potential_reason']?.toString());
  late final remarks = TextEditingController(text: e['overall_remarks']?.toString());
  late String? companyType = e['company_type']?.toString();
  late String? grade = e['company_grade']?.toString();
  late String? status = e['current_status']?.toString();
  late String? potential = e['potential']?.toString();

  @override
  void dispose() {
    for (final c in [name, salutation, contact, designation, calling, whatsapp, emails, address, area, town, district, pincode, gst, business, potentialReason, remarks]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    String? v(TextEditingController c) => FormKit.v(c);
    final body = <String, dynamic>{
      'company_name': name.text.trim(),
      'company_type': companyType,
      'contact_salutation': v(salutation),
      'contact_full_name': v(contact),
      'contact_designation': v(designation),
      'contact_calling_number': v(calling),
      'contact_whatsapp_number': v(whatsapp),
      'emails': emails.text.split(RegExp(r'[,;\s]+')).where((s) => s.contains('@')).toList(),
      'address': v(address),
      'area': v(area),
      'town': v(town),
      'district': v(district),
      'pincode': v(pincode),
      'tax_id_number': v(gst),
      'product_manufacture_or_supply': v(business),
      'company_grade': grade,
      'current_status': status,
      'potential': potential,
      'potential_reason': v(potentialReason),
      'overall_remarks': v(remarks),
    };
    if (widget.existing == null) {
      body.removeWhere((_, value) => value == null);
      await widget.ctx.api.post('/companies', body: body);
    } else {
      await widget.ctx.api.patch('/companies/${e['id']}', body: body);
    }
  }

  @override
  Widget build(BuildContext context) => FormPage(
        title: widget.existing == null ? 'New company' : 'Edit company',
        onSave: _save,
        children: [
          FormKit.text(name, 'Company name', required: true),
          FormKit.dropdown<String>('Company type', companyType, const {'manufacturer': 'Manufacturer', 'trader': 'Trader', 'dealer': 'Dealer', 'agent': 'Agent'}, (x) => setState(() => companyType = x)),
          FormKit.section('Main contact'),
          FormKit.text(salutation, 'Salutation (Mr / Ms)'),
          FormKit.text(contact, 'Contact name'),
          FormKit.text(designation, 'Designation'),
          FormKit.text(calling, 'Calling number', keyboard: TextInputType.phone),
          FormKit.text(whatsapp, 'WhatsApp number', keyboard: TextInputType.phone),
          FormKit.text(emails, 'Emails (comma separated)', keyboard: TextInputType.emailAddress),
          FormKit.section('Address'),
          FormKit.text(address, 'Address', lines: 2),
          FormKit.text(area, 'Area'),
          FormKit.text(town, 'Town'),
          FormKit.text(district, 'District'),
          FormKit.text(pincode, 'Pincode', keyboard: TextInputType.number),
          FormKit.text(gst, 'GST / Tax ID'),
          FormKit.section('Business'),
          FormKit.text(business, 'Manufactures / supplies', lines: 2),
          FormKit.dropdown<String>('Grade', grade, const {'A': 'A', 'B': 'B', 'C': 'C'}, (x) => setState(() => grade = x)),
          FormKit.dropdown<String>('Current status', status, const {'new': 'New', 'existing': 'Existing', 'active': 'Active', 'inactive': 'Inactive'}, (x) => setState(() => status = x)),
          FormKit.dropdown<String>('Potential', potential, const {'yes': 'Yes', 'no': 'No'}, (x) => setState(() => potential = x)),
          if (potential == 'no') FormKit.text(potentialReason, 'Reason (no potential)', required: true),
          FormKit.text(remarks, 'Overall remarks', lines: 2),
        ],
      );
}
