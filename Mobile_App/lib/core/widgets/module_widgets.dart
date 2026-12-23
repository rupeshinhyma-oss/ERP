import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../network/api_client.dart';
import '../network/api_exception.dart';
import '../theme/app_theme.dart';
import '../utils/format.dart';

/// Colour for any workflow status used across modules.
Color statusColor(String? status) {
  final s = (status ?? '').toLowerCase().replaceAll(' ', '_');
  if (s.contains('cancel') || s == 'inactive' || s == 'out_of_stock' || s == 'rejected') return AppColors.danger;
  if (s.contains('pending') || s == 'new' || s == 'draft' || s == 'low_stock') return AppColors.warning;
  if (s.contains('complete') || s == 'lr' || s == 'dispatched' || s == 'confirmed' || s == 'active' || s == 'paid' || s == 'in_stock') {
    return AppColors.success;
  }
  if (s.contains('approved') || s.contains('confirmed') || s.contains('gatepass')) return AppColors.info;
  return AppColors.slate500;
}

class StatusChip extends StatelessWidget {
  const StatusChip(this.status, {super.key, this.label});
  final String? status;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final c = statusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Text(label ?? Fmt.label(status), style: TextStyle(color: c, fontSize: 11.5, fontWeight: FontWeight.w600)),
    );
  }
}

/// A stage/status tab with its count.
class StageTab {
  const StageTab({required this.key, required this.label, this.count, this.amount});
  final String key;
  final String label;
  final int? count;
  final double? amount;
}

/// Horizontally scrolling stage tabs (the web's status tab bar).
class StageTabs extends StatelessWidget {
  const StageTabs({super.key, required this.tabs, required this.selected, required this.onSelect});
  final List<StageTab> tabs;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 46,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          itemCount: tabs.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) {
            final t = tabs[i];
            return ChoiceChip(
              label: Text(t.count == null ? t.label : '${t.label}  ${t.count}'),
              selected: t.key == selected,
              onSelected: (_) => onSelect(t.key),
              visualDensity: VisualDensity.compact,
            );
          },
        ),
      );
}

/// Standard list card: title line + trailing chip, secondary lines, footer.
class RecordCard extends StatelessWidget {
  const RecordCard({super.key, required this.title, this.trailing, this.lines = const [], this.footer, this.onTap, this.leading});
  final String title;
  final Widget? trailing;
  final Widget? leading;
  final List<Widget> lines;
  final Widget? footer;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (leading != null) ...[leading!, const SizedBox(width: 12)],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15))),
                    if (trailing != null) ...[const SizedBox(width: 8), trailing!],
                  ]),
                  for (final l in lines) Padding(padding: const EdgeInsets.only(top: 4), child: l),
                  if (footer != null) ...[const SizedBox(height: 8), footer!],
                ]),
              ),
            ]),
          ),
        ),
      );
}

/// Small grey icon + text line used inside cards.
class MetaLine extends StatelessWidget {
  const MetaLine(this.icon, this.text, {super.key, this.color});
  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Row(children: [
        Icon(icon, size: 14, color: color ?? AppColors.slate400),
        const SizedBox(width: 6),
        Expanded(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: color ?? AppColors.slate600))),
      ]);
}

/// Titled card of label/value rows for detail screens. Rows with empty values are hidden.
class DetailSection extends StatelessWidget {
  const DetailSection({super.key, required this.title, required this.rows, this.trailing});
  final String title;
  final List<(String, String?)> rows;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final visible = rows.where((r) => r.$2 != null && r.$2!.trim().isNotEmpty && r.$2 != '-' && r.$2 != 'null').toList();
    if (visible.isEmpty && trailing == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
              if (trailing != null) trailing!,
            ]),
            const SizedBox(height: 6),
            for (final r in visible)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 130, child: Text(r.$1, style: const TextStyle(color: AppColors.slate500, fontSize: 13))),
                  Expanded(child: SelectableText(r.$2!, style: const TextStyle(fontSize: 13.5))),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Phone number with one-tap call and WhatsApp.
class PhoneActions extends StatelessWidget {
  const PhoneActions({super.key, required this.phone, this.label});
  final String? phone;
  final String? label;

  static String digits(String p) => p.replaceAll(RegExp(r'[^0-9+]'), '');

  @override
  Widget build(BuildContext context) {
    final p = (phone ?? '').trim();
    if (p.isEmpty || p == '-') return const SizedBox.shrink();
    final d = digits(p);
    final wa = d.startsWith('+') ? d.substring(1) : (d.length == 10 ? '91$d' : d);
    return Row(children: [
      Expanded(child: Text(label == null ? p : '$label: $p', style: const TextStyle(fontSize: 13.5))),
      IconButton(tooltip: 'Call', icon: const Icon(Icons.call_outlined, color: AppColors.success), onPressed: () => launchUrl(Uri.parse('tel:$d'))),
      IconButton(
        tooltip: 'WhatsApp',
        icon: const Icon(Icons.chat_outlined, color: AppColors.success),
        onPressed: () => launchUrl(Uri.parse('https://wa.me/$wa'), mode: LaunchMode.externalApplication),
      ),
    ]);
  }
}

/// Opens a file URL returned by the backend (relative paths are resolved against the ERP origin).
Future<void> openFileUrl(String apiBase, String? url) async {
  if (url == null || url.isEmpty) return;
  final full = url.startsWith('http') ? url : '$apiBase${url.startsWith('/') ? '' : '/'}$url';
  await launchUrl(Uri.parse(full), mode: LaunchMode.externalApplication);
}

/// One option in a [FilterSheet] dropdown.
class FilterField {
  const FilterField({required this.key, required this.label, required this.options});
  final String key;
  final String label;

  /// value -> label (value '' = any)
  final Map<String, String> options;
}

/// Bottom sheet with dropdown filters; returns the new filter map (or null when dismissed).
Future<Map<String, String>?> showFilterSheet(BuildContext context, {required List<FilterField> fields, required Map<String, String> current}) {
  final values = Map<String, String>.from(current);
  return showModalBottomSheet<Map<String, String>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Filters', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            for (final f in fields) ...[
              DropdownButtonFormField<String>(
                value: f.options.containsKey(values[f.key]) ? values[f.key] : '',
                isExpanded: true,
                decoration: InputDecoration(labelText: f.label, isDense: true),
                items: [
                  if (!f.options.containsKey('')) const DropdownMenuItem(value: '', child: Text('All')),
                  for (final e in f.options.entries) DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => values[f.key] = v ?? ''),
              ),
              const SizedBox(height: 12),
            ],
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx, <String, String>{}), child: const Text('Clear'))),
              const SizedBox(width: 12),
              Expanded(child: FilledButton(onPressed: () => Navigator.pop(ctx, values..removeWhere((_, v) => v.isEmpty)), child: const Text('Apply'))),
            ]),
          ]),
        ),
      ),
    ),
  );
}

/// AppBar filter icon with a badge showing how many filters are active.
class FilterButton extends StatelessWidget {
  const FilterButton({super.key, required this.count, required this.onPressed});
  final int count;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Filters',
        onPressed: onPressed,
        icon: Badge(isLabelVisible: count > 0, label: Text('$count'), child: const Icon(Icons.filter_list)),
      );
}

/// Loads a detail record once, with loading / error / retry states.
class DetailLoader<T> extends StatefulWidget {
  const DetailLoader({super.key, required this.load, required this.builder});
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload) builder;
  @override
  State<DetailLoader<T>> createState() => _DetailLoaderState<T>();
}

class _DetailLoaderState<T> extends State<DetailLoader<T>> {
  T? _data;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = _data == null;
      _error = null;
    });
    try {
      final d = await widget.load();
      if (mounted) setState(() => _data = d);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_data == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline, size: 48, color: AppColors.slate400),
            const SizedBox(height: 8),
            Text(_error is ApiException ? (_error as ApiException).message : '$_error', textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _reload, child: const Text('Try again')),
          ]),
        ),
      );
    }
    return RefreshIndicator(onRefresh: _reload, child: widget.builder(context, _data as T, _reload));
  }
}

/// Builds a [PageResult] from a plain item list + total (for endpoints with custom paging shapes).
PageResult<Map<String, dynamic>> pageOf(List<dynamic> raw, {required int page, required int pageSize, required int total}) {
  final items = raw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
  final pages = pageSize > 0 ? (total + pageSize - 1) ~/ pageSize : 1;
  return PageResult(
    items: items,
    page: page,
    pageSize: pageSize,
    totalRecords: total,
    totalPages: pages,
    hasNext: page < pages && items.isNotEmpty,
  );
}

int toInt(dynamic v, [int fallback = 0]) => v is int ? v : (v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? fallback);

/// Shows every remaining simple field of a record (for documents with many optional columns),
/// so nothing the web shows is hidden on the phone.
class OtherFields extends StatelessWidget {
  const OtherFields({super.key, required this.data, required this.exclude, this.title = 'More details'});
  final Map<String, dynamic> data;
  final Set<String> exclude;
  final String title;

  @override
  Widget build(BuildContext context) {
    final rows = <(String, String?)>[];
    data.forEach((k, v) {
      if (exclude.contains(k) || k == 'id' || k.endsWith('_id') || v == null || v is Map || v is List) return;
      final text = '$v'.trim();
      if (text.isEmpty) return;
      final looksDate = RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(text);
      rows.add((Fmt.label(k), looksDate ? (text.length > 10 ? Fmt.dateTime(text) : Fmt.date(text)) : (v is bool ? (v ? 'Yes' : 'No') : text)));
    });
    return DetailSection(title: title, rows: rows);
  }
}
