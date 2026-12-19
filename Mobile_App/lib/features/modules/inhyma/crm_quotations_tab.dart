import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/pdf_download.dart';
import '../../auth/state/session_state.dart';
import 'crm_leads_helpers.dart';

/// Quotations tab inside `CrmLeadDetailScreen` matching `CrmLeadsPage.tsx` TAB 5:
/// list quotations, view detail & revision snapshots, create/edit/revise quotation,
/// change status, download PDF, and share via WhatsApp / Email with activity logging.
class CrmLeadQuotationsTab extends StatefulWidget {
  const CrmLeadQuotationsTab({
    super.key,
    required this.ctx,
    required this.lead,
    required this.access,
    required this.onChanged,
  });

  final ErpContext ctx;
  final Map<String, dynamic> lead;
  final CrmLeadAccess access;
  final VoidCallback onChanged;

  @override
  State<CrmLeadQuotationsTab> createState() => _CrmLeadQuotationsTabState();
}

class _CrmLeadQuotationsTabState extends State<CrmLeadQuotationsTab> {
  List<Map<String, dynamic>> _quotes = const [];
  bool _loading = true;
  String? _error;

  String get _leadId => '${widget.lead['id']}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await widget.ctx.api.get('/crm/leads/$_leadId/quotations');
      final raw = d is List ? d : (d is Map ? (d['items'] ?? d['data'] ?? const []) : const []);
      if (mounted) {
        setState(() => _quotes = (raw as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openForm({Map<String, dynamic>? existing, bool isRevision = false}) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => CrmQuotationFormScreen(
        ctx: widget.ctx,
        lead: widget.lead,
        existing: existing,
        isRevision: isRevision,
      ),
    ));
    if (saved == true) {
      widget.onChanged();
      await _load();
    }
  }

  Future<void> _changeStatus(Map<String, dynamic> quote, String nextStatus) async {
    final notesCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Mark quotation as ${Fmt.label(nextStatus)}'),
        content: TextField(controller: notesCtrl, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Notes (optional)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Update')),
        ],
      ),
    );
    final note = notesCtrl.text.trim();
    notesCtrl.dispose();
    if (ok != true) return;
    try {
      await widget.ctx.api.patch('/crm/quotations/${quote['id']}/status', body: {
        'status': nextStatus,
        if (note.isNotEmpty) 'notes': note,
      });
      if (mounted) showSnack(context, 'Quotation status updated to ${Fmt.label(nextStatus)}.');
      widget.onChanged();
      await _load();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _shareWhatsApp(Map<String, dynamic> quote) async {
    final rawPhone = '${quote['customer_phone_snapshot'] ?? widget.lead['normalized_phone'] ?? widget.lead['original_phone'] ?? ''}'.trim();
    final cleanPhone = normalizeWhatsAppPhone(rawPhone);
    if (cleanPhone == null) {
      showSnack(context, 'Missing or invalid customer phone number for WhatsApp.', error: true);
      return;
    }
    final name = '${quote['customer_name_snapshot'] ?? widget.lead['name'] ?? ''}'.trim();
    final curr = '${quote['currency'] ?? 'INR'}';
    final amountStr = formatQuoteCurrency(quote['total_amount'], curr);
    final msg = '${name.isEmpty ? 'Dear Customer,' : 'Dear $name,'}\n\n'
        'Please find our quotation ${quote['quotation_number']} (v${quote['version'] ?? 1}) for $amountStr.\n\n'
        'Regards,\nInhyma Solutions LLP';
    try {
      await launchUrl(Uri.parse('https://wa.me/$cleanPhone?text=${Uri.encodeComponent(msg)}'), mode: LaunchMode.externalApplication);
      await widget.ctx.api.post('/crm/quotations/${quote['id']}/share-activity', body: {
        'channel': 'whatsapp',
        'outcome': 'opened',
        'recipient': '+$cleanPhone',
        'version': toInt(quote['version'], 1),
        'details': 'WhatsApp chat opened with quotation details',
      });
      widget.onChanged();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _shareEmail(Map<String, dynamic> quote) async {
    final recipient = '${quote['customer_email_snapshot'] ?? widget.lead['email'] ?? ''}'.trim();
    final name = '${quote['customer_name_snapshot'] ?? widget.lead['name'] ?? ''}'.trim();
    final ver = toInt(quote['version'], 1);
    final amountStr = formatQuoteCurrency(quote['total_amount'], '${quote['currency'] ?? 'INR'}');
    final subject = 'Quotation ${quote['quotation_number']} (v$ver) — Inhyma Solutions LLP';
    final body = '${name.isEmpty ? 'Dear Customer,' : 'Dear $name,'}\n\n'
        'Please find attached our quotation ${quote['quotation_number']} (v$ver), amounting to $amountStr.\n\n'
        'Regards,\nInhyma Solutions LLP';
    try {
      await openServerPdf(
        context,
        widget.ctx.api,
        '/crm/quotations/${quote['id']}/pdf',
        '${quote['quotation_number']}_v$ver.pdf',
        query: {'version': ver},
      );
      await launchUrl(Uri.parse('mailto:${Uri.encodeComponent(recipient)}?subject=${Uri.encodeComponent(subject)}&body=${Uri.encodeComponent(body)}'));
      await widget.ctx.api.post('/crm/quotations/${quote['id']}/share-activity', body: {
        'channel': 'email',
        'outcome': 'opened',
        if (recipient.isNotEmpty) 'recipient': recipient,
        'version': ver,
        'details': 'Email composer opened; PDF downloaded for manual attachment',
      });
      widget.onChanged();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _openDetailSheet(Map<String, dynamic> quote) async {
    var detail = quote;
    var versions = <Map<String, dynamic>>[];
    var loadingVers = true;
    var tab = 'current';
    var fetched = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setS) {
          if (!fetched) {
            fetched = true;
            Future.wait([
              widget.ctx.api.get('/crm/quotations/${quote['id']}').catchError((_) => quote),
              widget.ctx.api.get('/crm/quotations/${quote['id']}/versions').catchError((_) => const []),
            ]).then((res) {
              if (!sheetCtx.mounted) return;
              final q = res[0] is Map ? Map<String, dynamic>.from(res[0] as Map) : quote;
              final vRaw = res[1] is List ? res[1] as List : (res[1] is Map ? ((res[1] as Map)['items'] ?? const []) : const []);
              setS(() {
                detail = q;
                versions = (vRaw as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
                loadingVers = false;
              });
            });
          }
          final items = (detail['items'] is List ? detail['items'] as List : const []).whereType<Map>().toList();
          final curr = '${detail['currency'] ?? 'INR'}';
          final ver = toInt(detail['version'], 1);
          final status = '${detail['status'] ?? 'draft'}';

          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(sheetCtx).size.height * 0.85,
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${detail['quotation_number'] ?? 'Quotation'} (v$ver)', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                        Text(formatQuoteCurrency(detail['total_amount'], curr), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
                      ]),
                    ),
                    StatusChip(status),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(spacing: 8, runSpacing: 6, children: [
                    OutlinedButton.icon(
                      style: inlineOutlinedStyle(),
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                      label: const Text('PDF'),
                      onPressed: () => openServerPdf(
                        sheetCtx,
                        widget.ctx.api,
                        '/crm/quotations/${detail['id']}/pdf',
                        '${detail['quotation_number']}_v$ver.pdf',
                        query: {'version': ver},
                      ),
                    ),
                    OutlinedButton.icon(
                      style: inlineOutlinedStyle(),
                      icon: const Icon(Icons.chat_outlined, size: 16, color: AppColors.success),
                      label: const Text('WhatsApp'),
                      onPressed: () => _shareWhatsApp(detail),
                    ),
                    OutlinedButton.icon(
                      style: inlineOutlinedStyle(),
                      icon: const Icon(Icons.email_outlined, size: 16),
                      label: const Text('Email'),
                      onPressed: () => _shareEmail(detail),
                    ),
                    if (widget.access.canQuoteLead(widget.lead)) ...[
                      if (status == 'draft')
                        OutlinedButton(
                          style: inlineOutlinedStyle(),
                          onPressed: () {
                            Navigator.pop(sheetCtx);
                            _openForm(existing: detail, isRevision: false);
                          },
                          child: const Text('Edit Draft'),
                        ),
                      OutlinedButton(
                        style: inlineOutlinedStyle(),
                        onPressed: () {
                          Navigator.pop(sheetCtx);
                          _openForm(existing: detail, isRevision: true);
                        },
                        child: const Text('New Revision'),
                      ),
                      PopupMenuButton<String>(
                        onSelected: (s) {
                          Navigator.pop(sheetCtx);
                          _changeStatus(detail, s);
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'sent', child: Text('Mark Sent')),
                          PopupMenuItem(value: 'accepted', child: Text('Mark Accepted')),
                          PopupMenuItem(value: 'rejected', child: Text('Mark Rejected')),
                          PopupMenuItem(value: 'cancelled', child: Text('Mark Cancelled')),
                        ],
                        child: Chip(label: Text('Status: ${Fmt.label(status)}'), avatar: const Icon(Icons.swap_horiz, size: 16)),
                      ),
                    ],
                  ]),
                ),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: 'current', label: Text('Items (${items.length})')),
                    ButtonSegment(value: 'revisions', label: Text('Revisions (${versions.length})')),
                  ],
                  selected: {tab},
                  onSelectionChanged: (s) => setS(() => tab = s.first),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: tab == 'current'
                      ? ListView(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                          children: [
                            DetailSection(title: 'Summary', rows: [
                              ('Subtotal', formatQuoteCurrency(detail['subtotal'], curr)),
                              ('Discount', formatQuoteCurrency(detail['discount_total'], curr)),
                              ('Tax', formatQuoteCurrency(detail['tax_total'], curr)),
                              ('Total', formatQuoteCurrency(detail['total_amount'], curr)),
                              ('Payment terms', Fmt.text(detail['payment_terms'])),
                              ('Delivery terms', Fmt.text(detail['delivery_terms'])),
                              ('Valid until', Fmt.date(detail['valid_until'])),
                              ('Notes', Fmt.text(detail['notes'])),
                            ]),
                            for (final it in items)
                              Card(
                                child: ListTile(
                                  title: Text('${it['product_name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
                                  subtitle: Text(
                                    'Qty ${it['quantity']} ${it['uom'] ?? ''} × ${formatQuoteCurrency(it['unit_price'], curr)} '
                                    '(Disc ${formatQuoteCurrency(it['unit_discount'], curr)} · GST ${it['tax_rate']}%)',
                                  ),
                                  trailing: Text(formatQuoteCurrency(it['total_amount'], curr), style: const TextStyle(fontWeight: FontWeight.w700)),
                                ),
                              ),
                          ],
                        )
                      : loadingVers
                          ? const Center(child: CircularProgressIndicator())
                          : versions.isEmpty
                              ? const EmptyState(icon: Icons.history, title: noDataText, message: 'No prior revisions')
                              : ListView.builder(
                                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                                  itemCount: versions.length,
                                  itemBuilder: (_, i) {
                                    final v = versions[i];
                                    final verNum = toInt(v['version'], 1);
                                    return ListTile(
                                      title: Text('Revision v$verNum · ${v['created_by_name'] ?? ''}'),
                                      subtitle: Text('${v['revision_notes'] ?? 'Snapshot'}\n${Fmt.dateTime(v['created_at'])}'),
                                      isThreeLine: true,
                                      trailing: IconButton(
                                        tooltip: 'Download PDF v$verNum',
                                        icon: const Icon(Icons.picture_as_pdf_outlined),
                                        onPressed: () => openServerPdf(
                                          sheetCtx,
                                          widget.ctx.api,
                                          '/crm/quotations/${detail['id']}/pdf',
                                          '${detail['quotation_number']}_v$verNum.pdf',
                                          query: {'version': verNum},
                                        ),
                                      ),
                                    );
                                  },
                                ),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ErrorBanner(_error!),
          const SizedBox(height: 12),
          OutlinedButton(style: inlineOutlinedStyle(), onPressed: _load, child: const Text('Retry')),
        ]),
      );
    }

    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
        child: Row(children: [
          Expanded(child: Text('Sales Quotations (${_quotes.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
          if (widget.access.canQuoteLead(widget.lead))
            FilledButton.icon(
              style: inlineFilledStyle(),
              onPressed: () => _openForm(),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('New Quotation'),
            ),
        ]),
      ),
      Expanded(
        child: _quotes.isEmpty
            ? RefreshIndicator(
                onRefresh: _load,
                child: ListView(children: const [
                  SizedBox(height: 80),
                  EmptyState(icon: Icons.request_quote_outlined, title: noDataText, message: 'No quotations created for this lead yet'),
                ]),
              )
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  itemCount: _quotes.length,
                  itemBuilder: (_, i) {
                    final q = _quotes[i];
                    final curr = '${q['currency'] ?? 'INR'}';
                    final ver = toInt(q['version'], 1);
                    final items = (q['items'] is List ? q['items'] as List : const []);
                    return RecordCard(
                      title: '${q['quotation_number'] ?? 'Quote'} (v$ver)',
                      trailing: StatusChip('${q['status'] ?? 'draft'}'),
                      lines: [
                        MetaLine(Icons.payments_outlined, '${formatQuoteCurrency(q['total_amount'], curr)} · ${items.length} item(s)'),
                        MetaLine(Icons.event_outlined, 'Date: ${Fmt.date(q['quotation_date'])}${q['valid_until'] != null ? ' · Valid: ${Fmt.date(q['valid_until'])}' : ''}'),
                      ],
                      onTap: () => _openDetailSheet(q),
                    );
                  },
                ),
              ),
      ),
    ]);
  }
}

class _DraftQuoteLine {
  _DraftQuoteLine({
    required this.productId,
    required this.productName,
    this.productCode,
    this.uom = 'Nos',
    this.quantity = 1,
    this.unitPrice = 0,
    this.unitDiscount = 0,
    this.taxRate = 18,
    this.description = '',
    this.specification = '',
    this.demoLink = '',
    this.includeImages = false,
    this.includeSpecifications = true,
  });

  final String productId;
  final String productName;
  final String? productCode;
  String uom;
  double quantity;
  double unitPrice;
  double unitDiscount;
  double taxRate;
  String description;
  String specification;
  String demoLink;
  bool includeImages;
  bool includeSpecifications;

  double get taxable => (quantity * (unitPrice - unitDiscount)).clamp(0, double.infinity);
  double get tax => taxable * (taxRate / 100.0);
  double get total => taxable + tax;
}

class CrmQuotationFormScreen extends StatefulWidget {
  const CrmQuotationFormScreen({
    super.key,
    required this.ctx,
    required this.lead,
    this.existing,
    this.isRevision = false,
  });

  final ErpContext ctx;
  final Map<String, dynamic> lead;
  final Map<String, dynamic>? existing;
  final bool isRevision;

  @override
  State<CrmQuotationFormScreen> createState() => _CrmQuotationFormScreenState();
}

class _CrmQuotationFormScreenState extends State<CrmQuotationFormScreen> {
  final _form = GlobalKey<FormState>();
  late String _currency = '${widget.existing?['currency'] ?? 'INR'}';
  late DateTime? _validUntil = Fmt.parseDate(widget.existing?['valid_until']);
  late final _paymentTerms = TextEditingController(text: '${widget.existing?['payment_terms'] ?? ''}');
  late final _deliveryTerms = TextEditingController(text: '${widget.existing?['delivery_terms'] ?? ''}');
  late final _notes = TextEditingController(text: '${widget.existing?['notes'] ?? ''}');
  late final _terms = TextEditingController(text: '${widget.existing?['terms_and_conditions'] ?? ''}');
  late final _revisionNotes = TextEditingController(
    text: widget.isRevision ? 'Revision ${(widget.existing?['version'] is num ? (widget.existing!['version'] as num).toInt() + 1 : 2)}' : '',
  );
  late final List<_DraftQuoteLine> _lines = _initLines();
  bool _busy = false;
  String? _error;

  List<_DraftQuoteLine> _initLines() {
    final raw = widget.existing?['items'];
    if (raw is! List) return [];
    return raw.whereType<Map>().map((it) {
      return _DraftQuoteLine(
        productId: '${it['product_id']}',
        productName: '${it['product_name'] ?? 'Product'}',
        productCode: it['product_code']?.toString(),
        uom: '${it['uom'] ?? 'Nos'}',
        quantity: (it['quantity'] is num ? (it['quantity'] as num).toDouble() : double.tryParse('${it['quantity']}') ?? 1),
        unitPrice: (it['unit_price'] is num ? (it['unit_price'] as num).toDouble() : double.tryParse('${it['unit_price']}') ?? 0),
        unitDiscount: (it['unit_discount'] is num ? (it['unit_discount'] as num).toDouble() : double.tryParse('${it['unit_discount']}') ?? 0),
        taxRate: (it['tax_rate'] is num ? (it['tax_rate'] as num).toDouble() : double.tryParse('${it['tax_rate']}') ?? 18),
        description: '${it['description'] ?? ''}',
        specification: '${it['specification'] ?? ''}',
        demoLink: '${it['demo_link'] ?? ''}',
        includeImages: it['include_images'] == true,
        includeSpecifications: it['include_specifications'] != false,
      );
    }).toList();
  }

  @override
  void dispose() {
    for (final c in [_paymentTerms, _deliveryTerms, _notes, _terms, _revisionNotes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _addProduct() async {
    final qCtrl = TextEditingController();
    var results = await fetchLookup(widget.ctx, '/crm/products/lookup', query: {'limit': 25});
    if (!mounted) {
      qCtrl.dispose();
      return;
    }
    final picked = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setS) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetCtx).size.height * 0.78,
            child: Column(children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text('Add Product to Quotation', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: TextField(
                  controller: qCtrl,
                  decoration: InputDecoration(
                    hintText: 'Search product name or code…',
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.arrow_forward),
                      onPressed: () async {
                        final list = await fetchLookup(widget.ctx, '/crm/products/lookup', query: {'q': qCtrl.text.trim(), 'limit': 30});
                        if (sheetCtx.mounted) setS(() => results = list);
                      },
                    ),
                  ),
                  onSubmitted: (v) async {
                    final list = await fetchLookup(widget.ctx, '/crm/products/lookup', query: {'q': v.trim(), 'limit': 30});
                    if (sheetCtx.mounted) setS(() => results = list);
                  },
                ),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: results.isEmpty
                    ? const EmptyState(icon: Icons.inventory_2_outlined, title: noDataText)
                    : ListView.builder(
                        itemCount: results.length,
                        itemBuilder: (_, i) {
                          final p = results[i];
                          return ListTile(
                            title: Text('${p['product_name'] ?? ''}'),
                            subtitle: Text([p['product_code'], p['uom'], if (p['standard_price'] != null) 'Std ${p['standard_price']}'].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
                            onTap: () => Navigator.pop(sheetCtx, p),
                          );
                        },
                      ),
              ),
            ]),
          ),
        ),
      ),
    );
    qCtrl.dispose();
    if (picked == null) return;
    setState(() {
      _lines.add(_DraftQuoteLine(
        productId: '${picked['id']}',
        productName: '${picked['product_name'] ?? ''}',
        productCode: picked['product_code']?.toString(),
        uom: '${picked['uom'] ?? 'Nos'}',
        unitPrice: (picked['standard_price'] is num ? (picked['standard_price'] as num).toDouble() : 0),
        taxRate: (picked['gst_percent'] is num ? (picked['gst_percent'] as num).toDouble() : 18),
        description: '${picked['description'] ?? ''}',
        specification: '${picked['specification'] ?? ''}',
      ));
    });
  }

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    if (_lines.isEmpty) {
      setState(() => _error = 'Add at least one product line item.');
      return;
    }
    for (var i = 0; i < _lines.length; i++) {
      final l = _lines[i];
      if (l.quantity <= 0) {
        setState(() => _error = 'Line ${i + 1} (${l.productName}): quantity must be greater than 0.');
        return;
      }
      if (l.unitPrice <= 0) {
        setState(() => _error = 'Line ${i + 1} (${l.productName}): unit price must be greater than 0.');
        return;
      }
      if (l.unitDiscount < 0 || l.unitDiscount > l.unitPrice) {
        setState(() => _error = 'Line ${i + 1} (${l.productName}): discount must be between 0 and unit price.');
        return;
      }
      if (l.taxRate < 0 || l.taxRate > 100) {
        setState(() => _error = 'Line ${i + 1} (${l.productName}): tax rate must be 0–100%.');
        return;
      }
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final items = _lines
          .map((l) => {
                'product_id': l.productId,
                'quantity': l.quantity,
                'unit_price': l.unitPrice,
                'unit_discount': l.unitDiscount,
                'tax_rate': l.taxRate,
                'uom': l.uom,
                if (l.description.trim().isNotEmpty) 'description': l.description.trim(),
                if (l.specification.trim().isNotEmpty) 'specification': l.specification.trim(),
                if (l.demoLink.trim().isNotEmpty) 'demo_link': normalizeWebsite(l.demoLink),
                'include_images': l.includeImages,
                'include_specifications': l.includeSpecifications,
              })
          .toList();

      final body = <String, dynamic>{
        'currency': _currency,
        if (_validUntil != null) 'valid_until': _validUntil!.toUtc().toIso8601String(),
        if (_paymentTerms.text.trim().isNotEmpty) 'payment_terms': _paymentTerms.text.trim(),
        if (_deliveryTerms.text.trim().isNotEmpty) 'delivery_terms': _deliveryTerms.text.trim(),
        if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
        if (_terms.text.trim().isNotEmpty) 'terms_and_conditions': _terms.text.trim(),
        'items': items,
      };

      if (widget.existing != null) {
        await widget.ctx.api.put('/crm/quotations/${widget.existing!['id']}', body: {
          ...body,
          'create_revision': widget.isRevision,
          if (widget.isRevision && _revisionNotes.text.trim().isNotEmpty) 'revision_notes': _revisionNotes.text.trim(),
        });
      } else {
        await widget.ctx.api.post('/crm/leads/${widget.lead['id']}/quotations', body: body);
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final grandTotal = _lines.fold<double>(0, (s, l) => s + l.total);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? 'New Quotation' : (widget.isRevision ? 'New Revision' : 'Edit Quotation')),
      ),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 100), children: [
          if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
          if (widget.isRevision) FormKit.text(_revisionNotes, 'Revision notes'),
          FormKit.dropdown<String>(
            'Currency',
            _currency,
            const {'INR': 'INR (₹)', 'USD': 'USD', 'EUR': 'EUR'},
            (v) => setState(() => _currency = v ?? 'INR'),
          ),
          FormKit.date(context, 'Valid until', _validUntil, (d) => setState(() => _validUntil = d), first: DateTime.now(), last: DateTime.now().add(const Duration(days: 365))),
          FormKit.text(_paymentTerms, 'Payment terms'),
          FormKit.text(_deliveryTerms, 'Delivery terms'),
          Row(children: [
            Expanded(child: FormKit.section('Line items (${_lines.length})')),
            OutlinedButton.icon(style: inlineOutlinedStyle(), onPressed: _addProduct, icon: const Icon(Icons.add, size: 18), label: const Text('Add Product')),
          ]),
          for (var i = 0; i < _lines.length; i++)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text('${i + 1}. ${_lines[i].productName}', style: const TextStyle(fontWeight: FontWeight.w700))),
                    IconButton(
                      icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                      onPressed: () => setState(() => _lines.removeAt(i)),
                    ),
                  ]),
                  Row(children: [
                    Expanded(
                      child: TextFormField(
                        initialValue: '${_lines[i].quantity}',
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(labelText: 'Qty (${_lines[i].uom})', isDense: true),
                        onChanged: (v) => setState(() => _lines[i].quantity = double.tryParse(v) ?? 0),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextFormField(
                        initialValue: _lines[i].unitPrice == 0 ? '' : '${_lines[i].unitPrice}',
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Unit price *', isDense: true),
                        onChanged: (v) => setState(() => _lines[i].unitPrice = double.tryParse(v) ?? 0),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                      child: TextFormField(
                        initialValue: '${_lines[i].unitDiscount}',
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Unit disc.', isDense: true),
                        onChanged: (v) => setState(() => _lines[i].unitDiscount = double.tryParse(v) ?? 0),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextFormField(
                        initialValue: '${_lines[i].taxRate}',
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Tax %', isDense: true),
                        onChanged: (v) => setState(() => _lines[i].taxRate = double.tryParse(v) ?? 0),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 6),
                  Text('Line Total: ${formatQuoteCurrency(_lines[i].total, _currency)}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                ]),
              ),
            ),
          FormKit.text(_notes, 'Quotation notes', lines: 2),
          FormKit.text(_terms, 'Terms & conditions', lines: 3),
          const SizedBox(height: 8),
          Text('Grand Total: ${formatQuoteCurrency(grandTotal, _currency)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        ]),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            onPressed: _busy ? null : _save,
            child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : const Text('Save Quotation'),
          ),
        ),
      ),
    );
  }
}
