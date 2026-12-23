import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/file_upload.dart';
import '../../auth/state/session_state.dart';

const taskStatuses = <(String, String)>[
  ('', 'All'),
  ('TODO', 'To do'),
  ('IN_PROGRESS', 'In progress'),
  ('REVIEW', 'In review'),
  ('ON_HOLD', 'On hold'),
  ('PENDING_APPROVAL', 'Pending approval'),
  ('DONE', 'Done'),
];

const taskPriorities = <(String, String)>[
  ('LOW', 'Low'),
  ('MEDIUM', 'Medium'),
  ('HIGH', 'High'),
  ('CRITICAL', 'Critical'),
];

const taskIssueTypes = <(String, String)>[
  ('TASK', 'Task'),
  ('BUG', 'Bug'),
  ('IMPROVEMENT', 'Improvement'),
  ('STORY', 'Story'),
  ('EPIC', 'Epic'),
  ('APPROVAL', 'Approval'),
];

const taskDependencyTypes = <(String, String)>[
  ('BLOCKS', 'Blocks'),
  ('BLOCKED_BY', 'Blocked by'),
  ('RELATES_TO', 'Relates to'),
];

const taskQuickEmojis = ['👍', '❤️', '🎉', '🚀', '👀'];

String taskStatusLabel(String? s) =>
    taskStatuses.firstWhere((t) => t.$1 == s, orElse: () => (s ?? '', Fmt.label(s))).$2;

String taskStatusChipKind(String? s) => switch (s) {
      'DONE' => 'completed',
      'ON_HOLD' => 'pending',
      'PENDING_APPROVAL' => 'pending',
      'REVIEW' => 'approved',
      'IN_PROGRESS' => 'approved',
      _ => 'neutral',
    };

String taskUserName(dynamic u, {String fallback = 'User'}) {
  if (u is! Map) return fallback;
  final nested = u['user'];
  if (nested is Map) return taskUserName(nested, fallback: fallback);
  final s = '${u['name'] ?? u['display_name'] ?? u['full_name'] ?? u['user_name'] ?? u['username'] ?? u['email'] ?? ''}'.trim();
  return s.isEmpty ? fallback : s;
}

String taskUserId(dynamic u) {
  if (u is! Map) return '';
  return '${u['user_id'] ?? u['id'] ?? ''}'.trim();
}

Color parseHexColor(String? hex, {Color fallback = AppColors.primary}) {
  final raw = (hex ?? '').trim().replaceFirst('#', '');
  if (raw.length == 6) {
    final v = int.tryParse('FF$raw', radix: 16);
    if (v != null) return Color(v);
  }
  return fallback;
}

bool isTaskOverdue(Map<String, dynamic> t) {
  if ('${t['status']}' == 'DONE') return false;
  final due = Fmt.parseDate(t['due_date']);
  if (due == null) return false;
  final today = DateTime.now();
  final dueDay = DateTime(due.year, due.month, due.day);
  final todayDay = DateTime(today.year, today.month, today.day);
  return dueDay.isBefore(todayDay);
}

/// Uploads a task attachment (`POST /tasks/upload-file`, max 10 MB).
Future<Map<String, dynamic>?> pickAndUploadTaskFile(BuildContext context, ErpContext ctx) async {
  final picked = await pickFile(context);
  if (picked == null) return null;
  final file = File(picked.path);
  if (await file.exists() && await file.length() > 10 * 1024 * 1024) {
    if (context.mounted) showSnack(context, '"${picked.name}" exceeds the 10 MB task upload limit.', error: true);
    return null;
  }
  try {
    final form = FormData.fromMap({'file': await MultipartFile.fromFile(picked.path, filename: picked.name)});
    final r = await ctx.api.dio.post('/tasks/upload-file', data: form);
    final raw = r.data is Map && (r.data as Map)['success'] == true ? (r.data as Map)['data'] : r.data;
    if (raw is Map && raw['file_url'] != null) return Map<String, dynamic>.from(raw);
    throw ApiException(message: 'Upload failed: missing file URL.');
  } on DioException catch (e) {
    if (context.mounted) showSnack(context, ApiException.fromDio(e).message, error: true);
    return null;
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return null;
  }
}

/// Downloads and opens a task attachment or audio URL using authenticated `Dio`.
Future<void> openTaskUrlFile(BuildContext context, ErpContext ctx, String? url, String fileName, {String? mimeType}) async {
  final raw = (url ?? '').trim();
  if (raw.isEmpty) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(SnackBar(content: Text('Opening $fileName…'), duration: const Duration(seconds: 20)));
  try {
    final target = raw.startsWith('http')
        ? raw
        : (raw.startsWith('/api/v1') ? '${ctx.target.apiBase}$raw' : (raw.startsWith('/') ? '${ctx.target.apiBase}$raw' : raw));
    final r = await ctx.api.dio.get<List<int>>(target, options: Options(responseType: ResponseType.bytes, followRedirects: true));
    final type = (mimeType ?? r.headers.value('content-type') ?? 'application/octet-stream').split(';').first.trim();
    final safeName = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    final hasExt = safeName.contains('.') && !safeName.endsWith('.');
    final fallbackExt = switch (type) {
      'application/pdf' => '.pdf',
      'image/png' => '.png',
      'image/jpeg' => '.jpg',
      'image/webp' => '.webp',
      'audio/webm' => '.webm',
      'audio/ogg' => '.ogg',
      'audio/mp4' => '.m4a',
      'audio/mpeg' => '.mp3',
      _ => '',
    };
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/$safeName${hasExt ? '' : fallbackExt}');
    await f.writeAsBytes(r.data ?? const []);
    messenger.hideCurrentSnackBar();
    final res = await OpenFilex.open(f.path, type: type.isEmpty ? null : type);
    if (res.type != ResultType.done && context.mounted) {
      showSnack(context, 'No app found on this phone to open $fileName.', error: true);
    }
  } on DioException catch (e) {
    messenger.hideCurrentSnackBar();
    if (context.mounted) showSnack(context, ApiException.fromDio(e).message, error: true);
  }
}

/// Modal prompting for mandatory `hold_reason` and optional `hold_until` date (matches `PutTaskOnHoldModal`).
Future<({String reason, DateTime? holdUntil})?> showHoldTaskDialog(
  BuildContext context, {
  String? initialReason,
  DateTime? initialHoldUntil,
}) async {
  final c = TextEditingController(text: initialReason ?? '');
  DateTime? until = initialHoldUntil;
  String? err;
  final res = await showDialog<({String reason, DateTime? holdUntil})>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, setD) => AlertDialog(
        title: const Text('Put task on hold'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              controller: c,
              minLines: 2,
              maxLines: 4,
              autofocus: true,
              decoration: InputDecoration(labelText: 'Hold reason *', errorText: err),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              icon: const Icon(Icons.event_outlined),
              label: Text(until == null ? 'Hold until date (optional)' : 'Hold until: ${Fmt.date(until!.toIso8601String())}'),
              onPressed: () async {
                final now = DateTime.now();
                final picked = await showDatePicker(
                  context: d,
                  firstDate: DateTime(now.year, now.month, now.day),
                  lastDate: DateTime(now.year + 3),
                  initialDate: until ?? now.add(const Duration(days: 1)),
                );
                if (picked != null) setD(() => until = picked);
              },
            ),
            if (until != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: () => setD(() => until = null), child: const Text('Clear date')),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final r = c.text.trim();
              if (r.isEmpty) {
                setD(() => err = 'Hold reason is required.');
                return;
              }
              Navigator.pop(d, (reason: r, holdUntil: until));
            },
            child: const Text('Confirm hold'),
          ),
        ],
      ),
    ),
  );
  c.dispose();
  return res;
}

Future<String?> showCompletionNotesDialog(BuildContext context) async {
  final c = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Mark task completed'),
      content: TextField(controller: c, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Completion notes (optional)')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Complete')),
      ],
    ),
  );
  final txt = c.text.trim();
  c.dispose();
  if (ok != true) return null;
  return txt;
}

/// Interactive status transition helper reused by list, Kanban, and Task Detail.
Future<bool> changeTaskStatusInteractive(BuildContext context, ErpContext ctx, Map<String, dynamic> task, String nextStatus) async {
  final current = '${task['status'] ?? ''}';
  if (nextStatus == current) return false;
  String? holdReason;
  DateTime? holdUntil;
  String? completionNotes;
  if (nextStatus == 'ON_HOLD') {
    final res = await showHoldTaskDialog(
      context,
      initialReason: task['hold_reason']?.toString(),
      initialHoldUntil: Fmt.parseDate(task['hold_until']),
    );
    if (res == null) return false;
    holdReason = res.reason;
    holdUntil = res.holdUntil;
  } else if (nextStatus == 'DONE') {
    final res = await showCompletionNotesDialog(context);
    if (res == null) return false;
    if (res.isNotEmpty) completionNotes = res;
  }
  try {
    await ctx.api.patch('/tasks/${task['id']}', body: {
      'status': nextStatus,
      if (holdReason != null) 'hold_reason': holdReason,
      if (holdUntil != null) 'hold_until': Fmt.apiDate(holdUntil),
      if (completionNotes != null) 'completion_notes': completionNotes,
      if (task['version'] is int) 'version': task['version'],
    });
    if (context.mounted) showSnack(context, 'Moved to ${taskStatusLabel(nextStatus)}.');
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
}

/// Reusable emoji reaction bar for tasks and comments.
class TaskReactionsRow extends StatelessWidget {
  const TaskReactionsRow({super.key, required this.reactions, required this.onToggle});
  final List<dynamic> reactions;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final byEmoji = <String, Map<String, dynamic>>{
      for (final r in reactions.whereType<Map>()) '${r['emoji']}': Map<String, dynamic>.from(r),
    };
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final e in taskQuickEmojis)
          Builder(builder: (_) {
            final info = byEmoji[e];
            final count = info == null ? 0 : ((info['count'] as num?)?.toInt() ?? 0);
            final reacted = info?['has_reacted'] == true;
            return FilterChip(
              visualDensity: VisualDensity.compact,
              selected: reacted,
              label: Text(count > 0 ? '$e $count' : e, style: const TextStyle(fontSize: 12.5)),
              onSelected: (_) => onToggle(e),
            );
          }),
      ],
    );
  }
}
