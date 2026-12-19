import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/live_events.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/file_upload.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../auth/state/session_state.dart';

const int maxFeedMediaPerItem = 10;
const int maxFeedAttachmentBytes = 15 * 1024 * 1024;

String feedUserName(dynamic user, {String fallback = 'Colleague'}) {
  if (user is! Map) return fallback;
  final name = '${user['display_name'] ?? user['full_name'] ?? user['name'] ?? ''}'.trim();
  return name.isEmpty ? fallback : name;
}

String formatFeedTime(dynamic iso) {
  final dt = Fmt.parseDate(iso);
  if (dt == null) return '';
  final now = DateTime.now();
  final isToday = dt.year == now.year && dt.month == now.month && dt.day == now.day;
  if (isToday) {
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final m = dt.minute.toString().padLeft(2, '0');
    final ap = dt.hour >= 12 ? 'PM' : 'AM';
    return '$h:$m $ap';
  }
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${dt.day} ${months[dt.month - 1]}';
}

/// Picks an image or document and uploads it to `POST /feed/media/upload`.
Future<Map<String, dynamic>?> pickAndUploadFeedMedia(
  BuildContext context,
  ErpContext ctx, {
  required String scope,
}) async {
  final picked = await pickFile(context);
  if (picked == null) return null;
  final f = File(picked.path);
  if (await f.exists() && await f.length() > maxFeedAttachmentBytes) {
    if (context.mounted) showSnack(context, '"${picked.name}" exceeds the 15 MB limit.', error: true);
    return null;
  }
  try {
    final form = FormData.fromMap({
      'file': await MultipartFile.fromFile(picked.path, filename: picked.name),
      'scope': scope,
      'media_kind': 'ATTACHMENT',
    });
    final r = await ctx.api.dio.post('/feed/media/upload', data: form);
    final raw = r.data is Map && (r.data as Map)['success'] == true ? (r.data as Map)['data'] : r.data;
    if (raw is Map && raw['id'] != null) return Map<String, dynamic>.from(raw);
    throw ApiException(message: 'Upload returned an unexpected response.');
  } on DioException catch (e) {
    if (context.mounted) showSnack(context, ApiException.fromDio(e).message, error: true);
    return null;
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return null;
  }
}

Future<void> deleteStagedFeedMedia(ErpContext ctx, dynamic id) async {
  if (id == null) return;
  try {
    await ctx.api.delete('/feed/media/$id');
  } on ApiException {
    // Non-fatal cleanup.
  }
}

/// Downloads an authorized Feed attachment or voice note and opens it with the device handler.
Future<void> openFeedMedia(BuildContext context, ErpContext ctx, Map<String, dynamic> media) async {
  final id = '${media['id'] ?? ''}'.trim();
  if (id.isEmpty) return;
  final fileName = '${media['file_name'] ?? 'attachment'}'.trim();
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(SnackBar(content: Text('Opening $fileName…'), duration: const Duration(seconds: 20)));
  try {
    final r = await ctx.api.dio.get<List<int>>(
      '/feed/media/$id',
      queryParameters: const {'download': true},
      options: Options(responseType: ResponseType.bytes, followRedirects: true),
    );
    final type = ('${media['file_type'] ?? r.headers.value('content-type') ?? 'application/octet-stream'}').split(';').first.trim();
    final safeName = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    final hasExt = safeName.contains('.') && !safeName.endsWith('.');
    final fallbackExt = switch (type) {
      'application/pdf' => '.pdf',
      'image/png' => '.png',
      'image/jpeg' => '.jpg',
      'image/webp' => '.webp',
      'audio/mpeg' => '.mp3',
      'audio/ogg' => '.ogg',
      'audio/mp4' => '.m4a',
      _ => '',
    };
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$safeName${hasExt ? '' : fallbackExt}');
    await file.writeAsBytes(r.data ?? const []);
    messenger.hideCurrentSnackBar();
    final res = await OpenFilex.open(file.path, type: type.isEmpty ? null : type);
    if (res.type != ResultType.done && context.mounted) {
      showSnack(context, 'No app found to open $fileName.', error: true);
    }
  } on DioException catch (e) {
    messenger.hideCurrentSnackBar();
    if (context.mounted) showSnack(context, ApiException.fromDio(e).message, error: true);
  }
}

class FeedMediaChips extends StatelessWidget {
  const FeedMediaChips({super.key, required this.ctx, required this.attachments, required this.voiceNotes, this.darkBackground = false});
  final ErpContext ctx;
  final List<Map<String, dynamic>> attachments;
  final List<Map<String, dynamic>> voiceNotes;
  final bool darkBackground;

  @override
  Widget build(BuildContext context) {
    if (attachments.isEmpty && voiceNotes.isEmpty) return const SizedBox.shrink();
    final fg = darkBackground ? Colors.white : AppColors.primary;
    final bg = darkBackground ? Colors.white.withValues(alpha: 0.16) : AppColors.primary.withValues(alpha: 0.08);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final a in attachments)
            ActionChip(
              backgroundColor: bg,
              side: BorderSide.none,
              avatar: Icon(Icons.attach_file, size: 16, color: fg),
              label: Text('${a['file_name'] ?? 'Attachment'}', style: TextStyle(fontSize: 12, color: fg), overflow: TextOverflow.ellipsis),
              onPressed: () => openFeedMedia(context, ctx, a),
            ),
          for (final v in voiceNotes)
            ActionChip(
              backgroundColor: bg,
              side: BorderSide.none,
              avatar: Icon(Icons.mic_none, size: 16, color: fg),
              label: Text(
                v['duration_seconds'] != null ? 'Voice (${v['duration_seconds']}s)' : '${v['file_name'] ?? 'Voice note'}',
                style: TextStyle(fontSize: 12, color: fg),
              ),
              onPressed: () => openFeedMedia(context, ctx, v),
            ),
        ],
      ),
    );
  }
}

// ============================================================================ Chats Tab (Direct Messages)

Widget _chatErrorView(String message, VoidCallback onRetry) => EmptyState(
      icon: Icons.error_outline,
      title: 'Could not load chats',
      message: message,
      action: FilledButton.tonalIcon(onPressed: onRetry, icon: const Icon(Icons.refresh), label: const Text('Retry')),
    );

class FeedChatsTab extends StatefulWidget {
  const FeedChatsTab({
    super.key,
    required this.ctx,
    required this.canCreateChat,
    required this.canReply,
    this.initialConversationId,
    required this.onUnreadCountChanged,
  });

  final ErpContext ctx;
  final bool canCreateChat;
  final bool canReply;
  final String? initialConversationId;
  final ValueChanged<int> onUnreadCountChanged;

  @override
  State<FeedChatsTab> createState() => FeedChatsTabState();
}

class FeedChatsTabState extends State<FeedChatsTab> with AutomaticKeepAliveClientMixin {
  final _search = TextEditingController();
  List<Map<String, dynamic>> _conversations = const [];
  bool _loading = true;
  String? _error;
  Timer? _poll;
  StreamSubscription<LiveEvent>? _live;
  bool _openedInitial = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    reload();
    _poll = Timer.periodic(const Duration(seconds: 12), (_) => reload(silent: true));
    _live = LiveEvents.instance.events.where((e) => e.entity == 'notification' || e.entity.contains('feed')).listen((_) {
      reload(silent: true);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _live?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> reload({bool silent = false}) async {
    if (!silent && mounted && _conversations.isEmpty) setState(() => _loading = true);
    try {
      final results = await Future.wait([
        widget.ctx.api.get('/feed/conversations', query: const {'page': 1, 'page_size': 50}),
        widget.ctx.api.get('/feed/conversations/unread-count').catchError((_) => null),
      ]);
      if (!mounted) return;
      final d = results[0];
      final rawItems = d is Map ? (d['items'] as List? ?? const []) : (d is List ? d : const []);
      final items = rawItems.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      final unread = results[1] is Map ? toInt((results[1] as Map)['unread_count']) : items.fold<int>(0, (s, c) => s + toInt(c['unread_count']));
      setState(() {
        _conversations = items;
        _error = null;
        _loading = false;
      });
      widget.onUnreadCountChanged(unread);
      _maybeOpenInitial();
    } on ApiException catch (e) {
      if (mounted && !silent) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  Future<void> _maybeOpenInitial() async {
    final targetId = widget.initialConversationId?.trim();
    if (_openedInitial || targetId == null || targetId.isEmpty || !mounted) return;
    _openedInitial = true;
    Map<String, dynamic>? match;
    for (final c in _conversations) {
      if ('${c['id']}' == targetId) {
        match = c;
        break;
      }
    }
    if (match == null) {
      try {
        final d = await widget.ctx.api.get('/feed/conversations/$targetId');
        if (d is Map) match = Map<String, dynamic>.from(d);
      } on ApiException catch (e) {
        if (mounted) showSnack(context, e.message, error: true);
        return;
      }
    }
    if (match != null && mounted) await _openThread(match);
  }

  Future<void> _openThread(Map<String, dynamic> conv) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ChatThreadScreen(
        ctx: widget.ctx,
        conversation: conv,
        canReply: widget.canReply,
        onChanged: () => reload(silent: true),
      ),
    ));
    if (mounted) reload(silent: true);
  }

  Future<void> openNewChatPicker() async {
    if (!widget.canCreateChat) {
      showSnack(context, 'You do not have permission (feed.create) to start new chats.', error: true);
      return;
    }
    final recipient = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _NewChatSheet(ctx: widget.ctx),
    );
    if (recipient == null || !mounted) return;
    try {
      final d = await widget.ctx.api.post('/feed/conversations', body: {'recipient_id': '${recipient['id']}'});
      if (d is Map && mounted) {
        final conv = Map<String, dynamic>.from(d);
        await reload(silent: true);
        if (mounted) await _openThread(conv);
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  String _preview(Map<String, dynamic> c) {
    final text = '${c['last_message_preview'] ?? ''}'.trim();
    final meId = widget.ctx.profile?.id;
    final prefix = meId != null && '${c['last_message_sender_id'] ?? ''}' == meId ? 'You: ' : '';
    if (text.isNotEmpty) return '$prefix$text';
    final last = c['last_message'];
    if (last is Map) {
      final body = '${last['content'] ?? ''}'.trim();
      if (body.isNotEmpty) return '$prefix$body';
      if ((last['voice_notes'] as List? ?? const []).isNotEmpty) return '${prefix}Voice message';
      if ((last['attachments'] as List? ?? const []).isNotEmpty) return '${prefix}Attachment';
    }
    return 'No messages yet';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final q = _search.text.trim().toLowerCase();
    final shown = q.isEmpty
        ? _conversations
        : _conversations.where((c) {
            final other = c['other_participant'];
            final name = feedUserName(other).toLowerCase();
            final dept = '${other is Map ? (other['department_name'] ?? '') : ''}'.toLowerCase();
            final prev = _preview(c).toLowerCase();
            return name.contains(q) || dept.contains(q) || prev.contains(q);
          }).toList();

    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        child: TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Search chats, colleague, department…',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _search.text.isEmpty ? null : IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() => _search.clear())),
            isDense: true,
          ),
        ),
      ),
      Expanded(
        child: RefreshIndicator(
          onRefresh: () => reload(),
          child: _loading && _conversations.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : _error != null && _conversations.isEmpty
                  ? _chatErrorView(_error!, reload)
                  : shown.isEmpty
                      ? ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                          SizedBox(
                            height: MediaQuery.of(context).size.height * 0.55,
                            child: EmptyState(
                              icon: Icons.chat_bubble_outline,
                              title: q.isNotEmpty ? 'No matching chats' : 'No direct messages yet',
                              message: q.isNotEmpty
                                  ? 'Try a different colleague name or message keyword.'
                                  : 'Private 1-to-1 conversations with colleagues appear here.',
                              action: q.isEmpty && widget.canCreateChat
                                  ? FilledButton.icon(onPressed: openNewChatPicker, icon: const Icon(Icons.add_comment_outlined), label: const Text('Start conversation'))
                                  : null,
                            ),
                          ),
                        ])
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 96),
                          physics: const AlwaysScrollableScrollPhysics(),
                          itemCount: shown.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 6),
                          itemBuilder: (context, i) {
                            final c = shown[i];
                            final other = c['other_participant'];
                            final name = feedUserName(other);
                            final dept = other is Map ? '${other['department_name'] ?? ''}'.trim() : '';
                            final unread = toInt(c['unread_count']);
                            final time = formatFeedTime(c['last_message_at'] ?? c['updated_at']);
                            return Card(
                              child: ListTile(
                                onTap: () => _openThread(c),
                                leading: CircleAvatar(
                                  backgroundColor: unread > 0 ? AppColors.primary : null,
                                  foregroundColor: unread > 0 ? Colors.white : null,
                                  child: Text(name.isEmpty ? '?' : name[0].toUpperCase()),
                                ),
                                title: Row(children: [
                                  Expanded(
                                    child: Text(
                                      name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontWeight: unread > 0 ? FontWeight.w700 : FontWeight.w600),
                                    ),
                                  ),
                                  if (time.isNotEmpty) Text(time, style: TextStyle(fontSize: 11, color: unread > 0 ? AppColors.primary : AppColors.slate500)),
                                ]),
                                subtitle: Row(children: [
                                  Expanded(
                                    child: Text(
                                      dept.isNotEmpty ? '$dept · ${_preview(c)}' : _preview(c),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontWeight: unread > 0 ? FontWeight.w600 : FontWeight.normal),
                                    ),
                                  ),
                                  if (unread > 0)
                                    Container(
                                      margin: const EdgeInsets.only(left: 8),
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(10)),
                                      child: Text(unread > 99 ? '99+' : '$unread', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                                    ),
                                ]),
                              ),
                            );
                          },
                        ),
        ),
      ),
    ]);
  }
}

// ============================================================================ New Chat Picker

class _NewChatSheet extends StatefulWidget {
  const _NewChatSheet({required this.ctx});
  final ErpContext ctx;
  @override
  State<_NewChatSheet> createState() => _NewChatSheetState();
}

class _NewChatSheetState extends State<_NewChatSheet> {
  final _q = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _rows = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetch('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _fetch(String q) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await widget.ctx.api.get('/feed/recipients/eligible', query: {if (q.trim().isNotEmpty) 'query': q.trim(), 'limit': 40});
      final meId = widget.ctx.profile?.id;
      final rows = (d is List ? d : const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((e) => meId == null || '${e['id']}' != meId)
          .toList();
      if (mounted) {
        setState(() {
          _rows = rows;
          _loading = false;
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.78,
          child: Column(children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Start direct message', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: TextField(
                controller: _q,
                autofocus: true,
                decoration: const InputDecoration(hintText: 'Search colleague by name, code, email…', prefixIcon: Icon(Icons.search), isDense: true),
                onChanged: (v) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 250), () => _fetch(v));
                },
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? _chatErrorView(_error!, () => _fetch(_q.text))
                      : _rows.isEmpty
                          ? const EmptyState(icon: Icons.person_search_outlined, title: 'No colleagues found')
                          : ListView.separated(
                              itemCount: _rows.length,
                              separatorBuilder: (_, __) => const Divider(height: 1),
                              itemBuilder: (_, i) {
                                final r = _rows[i];
                                final name = feedUserName(r);
                                final meta = [r['department_name'], r['employee_code'], r['email']].where((e) => e != null && '$e'.trim().isNotEmpty).join(' · ');
                                return ListTile(
                                  leading: CircleAvatar(child: Text(name[0].toUpperCase())),
                                  title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
                                  subtitle: meta.isEmpty ? null : Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  onTap: () => Navigator.pop(context, r),
                                );
                              },
                            ),
            ),
          ]),
        ),
      );
}

// ============================================================================ Chat Thread Screen

class ChatThreadScreen extends StatefulWidget {
  const ChatThreadScreen({
    super.key,
    required this.ctx,
    required this.conversation,
    required this.canReply,
    required this.onChanged,
  });

  final ErpContext ctx;
  final Map<String, dynamic> conversation;
  final bool canReply;
  final VoidCallback onChanged;

  @override
  State<ChatThreadScreen> createState() => _ChatThreadScreenState();
}

class _ChatThreadScreenState extends State<ChatThreadScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<Map<String, dynamic>> _pendingMedia = [];
  List<Map<String, dynamic>> _messages = const [];
  bool _loading = true;
  bool _sending = false;
  bool _uploading = false;
  String? _error;
  Timer? _poll;
  StreamSubscription<LiveEvent>? _live;

  String get _convId => '${widget.conversation['id']}';

  @override
  void initState() {
    super.initState();
    _load(markRead: true, scrollToEnd: true);
    _poll = Timer.periodic(const Duration(seconds: 8), (_) => _load(silent: true, markRead: true));
    _live = LiveEvents.instance.events.where((e) => e.entity == 'notification' || e.entity.contains('feed')).listen((_) {
      _load(silent: true, markRead: true);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _live?.cancel();
    for (final m in _pendingMedia) {
      unawaited(deleteStagedFeedMedia(widget.ctx, m['id']));
    }
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _load({bool silent = false, bool markRead = false, bool scrollToEnd = false}) async {
    if (!silent && mounted && _messages.isEmpty) setState(() => _loading = true);
    try {
      final d = await widget.ctx.api.get('/feed/conversations/$_convId/messages', query: const {'page': 1, 'page_size': 100});
      if (!mounted) return;
      final raw = d is Map ? (d['items'] as List? ?? const []) : (d is List ? d : const []);
      final list = raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      final hadCount = _messages.length;
      setState(() {
        _messages = list;
        _error = null;
        _loading = false;
      });
      if (scrollToEnd || list.length > hadCount) _scrollBottom();
      if (markRead) {
        await widget.ctx.api.post('/feed/conversations/$_convId/read', body: const {}).catchError((_) => null);
        widget.onChanged();
      }
    } on ApiException catch (e) {
      if (mounted && !silent) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  Future<void> _attach() async {
    if (_pendingMedia.length >= maxFeedMediaPerItem) {
      showSnack(context, 'You can attach at most $maxFeedMediaPerItem files per message.', error: true);
      return;
    }
    setState(() => _uploading = true);
    final uploaded = await pickAndUploadFeedMedia(context, widget.ctx, scope: 'DIRECT_MESSAGE');
    if (mounted) {
      setState(() {
        _uploading = false;
        if (uploaded != null) _pendingMedia.add(uploaded);
      });
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if ((text.isEmpty && _pendingMedia.isEmpty) || _sending || _uploading) return;
    setState(() => _sending = true);
    try {
      final d = await widget.ctx.api.post('/feed/conversations/$_convId/messages', body: {
        'content': text,
        if (_pendingMedia.isNotEmpty) 'media_ids': [for (final m in _pendingMedia) '${m['id']}'],
      });
      if (!mounted) return;
      _input.clear();
      _pendingMedia.clear();
      if (d is Map) {
        setState(() => _messages = [..._messages, Map<String, dynamic>.from(d)]);
        _scrollBottom();
      } else {
        await _load(silent: true, scrollToEnd: true);
      }
      widget.onChanged();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _editMessage(Map<String, dynamic> msg) async {
    final c = TextEditingController(text: '${msg['content'] ?? ''}');
    final hasMedia = (msg['attachments'] as List? ?? const []).isNotEmpty || (msg['voice_notes'] as List? ?? const []).isNotEmpty;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Edit message'),
        content: TextField(controller: c, minLines: 1, maxLines: 5, autofocus: true, decoration: const InputDecoration(labelText: 'Message')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, hasMedia || c.text.trim().isNotEmpty), child: const Text('Save')),
        ],
      ),
    );
    final updatedText = c.text.trim();
    c.dispose();
    if (ok != true) return;
    try {
      final d = await widget.ctx.api.patch('/feed/messages/${msg['id']}', body: {'content': updatedText});
      if (d is Map && mounted) {
        final next = Map<String, dynamic>.from(d);
        setState(() => _messages = [for (final m in _messages) '${m['id']}' == '${msg['id']}' ? next : m]);
        widget.onChanged();
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _deleteMessage(Map<String, dynamic> msg) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Delete message?'),
        content: const Text('This message will be permanently removed from the conversation.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.ctx.api.delete('/feed/messages/${msg['id']}');
      if (mounted) {
        setState(() => _messages = _messages.where((m) => '${m['id']}' != '${msg['id']}').toList());
        widget.onChanged();
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _showMessageActions(Map<String, dynamic> msg, bool isMine) async {
    final text = '${msg['content'] ?? ''}'.trim();
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (text.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Copy text'),
              onTap: () {
                Clipboard.setData(ClipboardData(text: text));
                Navigator.pop(c);
                showSnack(context, 'Copied.');
              },
            ),
          if (isMine && widget.canReply) ...[
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit message'),
              onTap: () {
                Navigator.pop(c);
                _editMessage(msg);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: AppColors.danger),
              title: const Text('Delete message', style: TextStyle(color: AppColors.danger)),
              onTap: () {
                Navigator.pop(c);
                _deleteMessage(msg);
              },
            ),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final other = widget.conversation['other_participant'];
    final name = feedUserName(other);
    final dept = other is Map ? '${other['department_name'] ?? ''}'.trim() : '';
    final meId = widget.ctx.profile?.id;

    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          if (dept.isNotEmpty) Text(dept, style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
        ]),
        actions: [IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: () => _load(markRead: true))],
      ),
      body: Column(children: [
        Expanded(
          child: _loading && _messages.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : _error != null && _messages.isEmpty
                  ? _chatErrorView(_error!, () => _load(markRead: true, scrollToEnd: true))
                  : _messages.isEmpty
                      ? const EmptyState(icon: Icons.waving_hand_outlined, title: noDataText, message: 'Send a direct message to start this conversation.')
                      : RefreshIndicator(
                          onRefresh: () => _load(markRead: true),
                          child: ListView.builder(
                            controller: _scroll,
                            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                            physics: const AlwaysScrollableScrollPhysics(),
                            itemCount: _messages.length,
                            itemBuilder: (context, i) {
                              final m = _messages[i];
                              final isMine = m['is_sender'] == true || (meId != null && '${m['sender_id'] ?? ''}' == meId);
                              final text = '${m['content'] ?? ''}'.trim();
                              final attachments = (m['attachments'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
                              final voices = (m['voice_notes'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
                              return Align(
                                alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
                                child: GestureDetector(
                                  onLongPress: () => _showMessageActions(m, isMine),
                                  child: Container(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
                                    decoration: BoxDecoration(
                                      color: isMine ? AppColors.primary : Theme.of(context).colorScheme.surfaceContainerHighest,
                                      borderRadius: BorderRadius.only(
                                        topLeft: const Radius.circular(14),
                                        topRight: const Radius.circular(14),
                                        bottomLeft: Radius.circular(isMine ? 14 : 4),
                                        bottomRight: Radius.circular(isMine ? 4 : 14),
                                      ),
                                    ),
                                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      if (text.isNotEmpty)
                                        SelectableText(
                                          text,
                                          style: TextStyle(color: isMine ? Colors.white : null, fontSize: 14.5, height: 1.35),
                                        ),
                                      FeedMediaChips(ctx: widget.ctx, attachments: attachments, voiceNotes: voices, darkBackground: isMine),
                                      const SizedBox(height: 4),
                                      Row(mainAxisSize: MainAxisSize.min, children: [
                                        Text(
                                          formatFeedTime(m['created_at']),
                                          style: TextStyle(fontSize: 10.5, color: isMine ? Colors.white70 : AppColors.slate500),
                                        ),
                                        if (m['is_edited'] == true) ...[
                                          const SizedBox(width: 4),
                                          Text('· edited', style: TextStyle(fontSize: 10.5, fontStyle: FontStyle.italic, color: isMine ? Colors.white70 : AppColors.slate500)),
                                        ],
                                      ]),
                                    ]),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
        ),
        if (!widget.canReply)
          const SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Text('Direct messaging replies are disabled for your account.', style: TextStyle(color: AppColors.slate500, fontSize: 12)),
            ),
          )
        else
          SafeArea(
            top: false,
            child: Material(
              elevation: 2,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (_pendingMedia.isNotEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final m in _pendingMedia)
                          InputChip(
                            label: Text('${m['file_name'] ?? 'File'}', style: const TextStyle(fontSize: 12)),
                            onDeleted: () async {
                              setState(() => _pendingMedia.removeWhere((x) => x['id'] == m['id']));
                              await deleteStagedFeedMedia(widget.ctx, m['id']);
                            },
                          ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 6, 6, 8),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    IconButton(
                      tooltip: 'Attach file or photo',
                      icon: _uploading ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.attach_file),
                      onPressed: _uploading || _sending ? null : _attach,
                    ),
                    Expanded(
                      child: TextField(
                        controller: _input,
                        minLines: 1,
                        maxLines: 5,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(hintText: 'Write a message…', isDense: true),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Send',
                      icon: _sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send),
                      color: AppColors.primary,
                      onPressed: _sending || _uploading ? null : _send,
                    ),
                  ]),
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}
