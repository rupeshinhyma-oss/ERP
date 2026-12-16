import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';

/// ERP_Main › Monitoring & Audit › Global Audit Logs — most recent control-plane events
/// (GET /global/audit?limit=), filtered on the phone by text, with full details per event.
class GlobalAuditScreen extends StatelessWidget {
  const GlobalAuditScreen({super.key, required this.ctx});
  final ErpContext ctx;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Global Audit Logs')),
        body: PagedList<Map<String, dynamic>>(
          searchHint: 'Filter by event, actor, target…',
          emptyTitle: 'No audit entries',
          loader: (page, search, cancel) async {
            final d = await ctx.api.get('/global/audit', query: {'limit': 500}, cancel: cancel);
            final all = (d is List ? d : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
            final q = search.toLowerCase();
            final rows = q.isEmpty ? all : all.where((e) => '${e['event_type']} ${e['actor_label']} ${e['target_type']} ${e['target_id']} ${e['details']}'.toLowerCase().contains(q)).toList();
            return pageOf(page == 1 ? rows : const [], page: 1, pageSize: 100000, total: rows.length);
          },
          itemBuilder: (context, e) => RecordCard(
            title: Fmt.label('${e['event_type'] ?? ''}'.toLowerCase().replaceAll('.', ' ')),
            lines: [
              MetaLine(Icons.person_outline, '${e['actor_label'] ?? e['actor_id'] ?? 'system'}  ·  ${Fmt.label(e['actor_type'])}'),
              if (e['target_type'] != null) MetaLine(Icons.adjust, '${Fmt.label(e['target_type'])} ${e['target_id'] ?? ''}'),
              MetaLine(Icons.schedule, Fmt.dateTime(e['created_at'])),
            ],
            onTap: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              showDragHandle: true,
              builder: (c) => SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${e['event_type']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                    const SizedBox(height: 8),
                    if (e['details'] is Map)
                      for (final d in (e['details'] as Map).entries)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            SizedBox(width: 130, child: Text(Fmt.label('${d.key}'), style: const TextStyle(color: AppColors.slate500))),
                            Expanded(child: SelectableText('${d.value}')),
                          ]),
                        )
                    else
                      SelectableText('${e['details'] ?? ''}'),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}
