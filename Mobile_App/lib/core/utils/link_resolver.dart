import '../../features/shell/nav_models.dart';

/// Turns a web link stored on a notification / push (e.g. "/technical-task/view/42", "/users",
/// "/sales/process?id=…") into the app route of the matching module ("/m/technical-tasks").
/// Longest matching menu path wins; unknown links fall back to the home screen.
String routeForLink(String erpKey, String? link) {
  final raw = (link ?? '').trim();
  if (raw.isEmpty) return '/home';
  final uri = Uri.tryParse(raw);
  final path = uri?.path ?? raw;
  String? bestKey;
  var bestLen = 0;
  for (final section in navFor(erpKey)) {
    for (final item in section.items) {
      for (final leaf in item.isGroup ? item.children! : [item]) {
        final p = leaf.path;
        if (p.isEmpty || leaf.key == 'dashboard') continue;
        final root = p.split('/').where((s) => s.isNotEmpty).take(2).join('/');
        final candidates = {p, '/${p.split('/').where((s) => s.isNotEmpty).first}', '/$root'};
        for (final c in candidates) {
          if ((path == c || path.startsWith('$c/')) && c.length > bestLen) {
            bestLen = c.length;
            bestKey = leaf.key;
          }
        }
      }
    }
  }
  if (bestKey == null) return '/home';
  final params = <String, String>{...uri?.queryParameters ?? const {}};
  if (bestKey == 'technical-tasks' && !params.containsKey('id') && !params.containsKey('task_id')) {
    final segs = path.split('/').where((s) => s.isNotEmpty).toList();
    if (segs.length >= 2 && (segs[0] == 'technical-task' || segs[0] == 'technical-tasks')) {
      final last = segs.last;
      if (last != 'list' && last != 'view' && last != 'detail' && last != 'technical-task' && last != 'technical-tasks') {
        params['id'] = last;
      }
    }
  }
  final encodedQuery = params.entries.map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}').join('&');
  return '/m/$bestKey${encodedQuery.isNotEmpty ? '?$encodedQuery' : ''}';
}
