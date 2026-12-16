import 'package:flutter/material.dart';

import '../../features/auth/state/session_state.dart';
import '../network/api_exception.dart';

/// Fetches a lookup list (`GET /masters/.../lookup` or list endpoints) tolerating
/// bare lists as well as `{items: [...]}` envelopes.
Future<List<Map<String, dynamic>>> fetchLookup(ErpContext ctx, String path, {Map<String, dynamic>? query}) async {
  try {
    final d = await ctx.api.get(path, query: query);
    final list = d is List ? d : (d is Map ? (d['items'] ?? d['data'] ?? const []) : const []);
    return (list as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  } on ApiException {
    return const [];
  }
}

String lookupLabel(Map<String, dynamic> r) =>
    '${r['name'] ?? r['label'] ?? r['display_name'] ?? r['full_name'] ?? r['company_name'] ?? r['zone_name'] ?? r['product_name'] ?? ''}'.trim();

/// Searchable single-item bottom sheet picker.
Future<Map<String, dynamic>?> showSearchPicker(
  BuildContext context, {
  required String title,
  required List<Map<String, dynamic>> rows,
  String Function(Map<String, dynamic>)? labelOf,
}) {
  final label = labelOf ?? lookupLabel;
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) {
      var q = '';
      return StatefulBuilder(
        builder: (c, setS) {
          final lower = q.trim().toLowerCase();
          final shown = rows.where((r) => lower.isEmpty || label(r).toLowerCase().contains(lower)).take(200).toList();
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(c).size.height * 0.75,
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: TextField(
                    autofocus: true,
                    decoration: InputDecoration(hintText: 'Search $title…', prefixIcon: const Icon(Icons.search), isDense: true),
                    onChanged: (v) => setS(() => q = v),
                  ),
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (_, i) => ListTile(title: Text(label(shown[i])), onTap: () => Navigator.pop(c, shown[i])),
                  ),
                ),
              ]),
            ),
          );
        },
      );
    },
  );
}

/// Searchable multi-select bottom sheet picker returning selected IDs.
Future<Set<String>?> showMultiPicker(
  BuildContext context, {
  required String title,
  required List<Map<String, dynamic>> rows,
  required Set<String> selectedIds,
  String Function(Map<String, dynamic>)? labelOf,
}) {
  final label = labelOf ?? lookupLabel;
  final current = {...selectedIds};
  return showModalBottomSheet<Set<String>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) {
      var q = '';
      return StatefulBuilder(
        builder: (c, setS) {
          final lower = q.trim().toLowerCase();
          final shown = rows.where((r) => lower.isEmpty || label(r).toLowerCase().contains(lower)).take(200).toList();
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(c).size.height * 0.8,
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Row(children: [
                    Expanded(child: Text('$title (${current.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                    TextButton(onPressed: () => setS(() => current.clear()), child: const Text('Clear')),
                    FilledButton(onPressed: () => Navigator.pop(c, current), child: const Text('Done')),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: TextField(
                    decoration: InputDecoration(hintText: 'Search $title…', prefixIcon: const Icon(Icons.search), isDense: true),
                    onChanged: (v) => setS(() => q = v),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (_, i) {
                      final r = shown[i];
                      final id = '${r['id']}';
                      return CheckboxListTile(
                        value: current.contains(id),
                        title: Text(label(r)),
                        onChanged: (v) => setS(() => v == true ? current.add(id) : current.remove(id)),
                      );
                    },
                  ),
                ),
              ]),
            ),
          );
        },
      );
    },
  );
}

/// Auto-prefixes `https://` on bare domains (consistent with Inhyma web Companies & Suppliers).
String? normalizeWebsite(String? raw) {
  final s = (raw ?? '').trim();
  if (s.isEmpty) return null;
  if (s.startsWith('http://') || s.startsWith('https://')) return s;
  return 'https://$s';
}
