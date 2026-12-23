import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/live_events.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';
import 'feed_chats_tab.dart';

/// Inhyma › Feed — two tabs matching the web FeedPage:
/// 1. Announcements: read (marks read), react, comment (add/edit/delete), compose/edit/delete (with departments & media), readership.
/// 2. Chats (Direct Messages): conversation list with live unread count, search colleagues, start new 1:1 chats,
///    send/edit/delete messages & attachments.
class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key, required this.ctx, this.initialTab = 0, this.initialConversationId});
  final ErpContext ctx;
  final int initialTab;
  final String? initialConversationId;
  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this, initialIndex: widget.initialTab.clamp(0, 1));
  final _chatsKey = GlobalKey<FeedChatsTabState>();
  int _postTick = 0;
  int _dmUnread = 0;
  StreamSubscription<LiveEvent>? _live;

  // Web FeedPage: everyone may view and interact unless explicitly denied; creating posts / new DMs needs feed.create.
  bool get _canView => widget.ctx.can('feed.view');
  bool get _canPost => _canView && widget.ctx.can('feed.create');
  bool get _canInteract => _canView && widget.ctx.can('feed.interact');
  bool get _canManage => _canView && widget.ctx.can('feed.manage');

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (mounted) setState(() {});
    });
    _refreshUnread();
    _live = LiveEvents.instance.events.where((e) => e.entity == 'notification' || e.entity.contains('feed')).listen((_) {
      _refreshUnread();
    });
  }

  @override
  void dispose() {
    _live?.cancel();
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _refreshUnread() async {
    if (!_canView) return;
    try {
      final d = await widget.ctx.api.get('/feed/conversations/unread-count');
      if (d is Map && mounted) {
        setState(() => _dmUnread = toInt(d['unread_count']));
      }
    } on ApiException {
      // Non-fatal background counter.
    }
  }

  Future<void> _composePost([Map<String, dynamic>? existing]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PostComposerSheet(ctx: widget.ctx, existing: existing),
    );
    if (saved == true && mounted) setState(() => _postTick++);
  }

  @override
  Widget build(BuildContext context) {
    if (!_canView) {
      return Scaffold(
        appBar: AppBar(title: const Text('Feed')),
        body: const EmptyState(
          icon: Icons.lock_outline,
          title: 'Access Restricted',
          message: 'You do not have permission (feed.view) to access Feed & Broadcasts.',
        ),
      );
    }

    final onChats = _tabs.index == 1;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Feed'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              if (onChats) {
                _chatsKey.currentState?.reload();
              } else {
                setState(() => _postTick++);
              }
              _refreshUnread();
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: [
            const Tab(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.campaign_outlined, size: 18),
                SizedBox(width: 6),
                Text('Announcements'),
              ]),
            ),
            Tab(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.chat_bubble_outline, size: 18),
                const SizedBox(width: 6),
                const Text('Chats'),
                if (_dmUnread > 0) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(10)),
                    child: Text(_dmUnread > 99 ? '99+' : '$_dmUnread', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
                ],
              ]),
            ),
          ],
        ),
      ),
      floatingActionButton: _canPost
          ? (onChats
              ? FloatingActionButton.extended(
                  key: const ValueKey('fab_new_chat'),
                  onPressed: () => _chatsKey.currentState?.openNewChatPicker(),
                  icon: const Icon(Icons.add_comment_outlined),
                  label: const Text('New chat'),
                )
              : FloatingActionButton.extended(
                  key: const ValueKey('fab_new_post'),
                  onPressed: () => _composePost(),
                  icon: const Icon(Icons.campaign_outlined),
                  label: const Text('Post'),
                ))
          : null,
      body: TabBarView(
        controller: _tabs,
        children: [
          PagedList<Map<String, dynamic>>(
            filterKey: _postTick,
            searchHint: 'Search announcements…',
            liveEntities: const {'notification', 'feed', 'feed_post'},
            emptyTitle: 'No announcements yet',
            loader: (page, search, cancel) async {
              const size = 20;
              final d = await widget.ctx.api.get('/feed/posts', query: {'page': page, 'page_size': size, 'search': search}, cancel: cancel) as Map;
              return pageOf(d['items'] as List? ?? const [], page: page, pageSize: size, total: toInt(d['total']));
            },
            itemBuilder: (context, p) => _PostCard(
              ctx: widget.ctx,
              post: p,
              canInteract: _canInteract,
              canCreate: _canPost,
              canManage: _canManage,
              onEdit: () => _composePost(p),
              onChanged: () => setState(() => _postTick++),
            ),
          ),
          FeedChatsTab(
            key: _chatsKey,
            ctx: widget.ctx,
            canCreateChat: _canPost,
            canReply: _canInteract,
            initialConversationId: widget.initialConversationId,
            onUnreadCountChanged: (count) {
              if (mounted && count != _dmUnread) setState(() => _dmUnread = count);
            },
          ),
        ],
      ),
    );
  }
}

// ============================================================================ Announcement Card

class _PostCard extends StatefulWidget {
  const _PostCard({
    required this.ctx,
    required this.post,
    required this.canInteract,
    required this.canCreate,
    required this.canManage,
    required this.onEdit,
    required this.onChanged,
  });

  final ErpContext ctx;
  final Map<String, dynamic> post;
  final bool canInteract;
  final bool canCreate;
  final bool canManage;
  final VoidCallback onEdit;
  final VoidCallback onChanged;

  @override
  State<_PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<_PostCard> {
  late Map<String, dynamic> _reactions = Map<String, dynamic>.from((widget.post['reactions_summary'] ?? const {}) as Map);

  @override
  void didUpdateWidget(covariant _PostCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post != widget.post) {
      _reactions = Map<String, dynamic>.from((widget.post['reactions_summary'] ?? const {}) as Map);
    }
  }

  String get _author {
    final a = widget.post['author'];
    return feedUserName(a, fallback: '${a ?? ''}');
  }

  String get _audienceLabel {
    final p = widget.post;
    if ('${p['audience_type'] ?? 'ALL'}'.toUpperCase() != 'SELECTED') return 'Everyone';
    final depts = (p['targeted_departments'] as List? ?? const []).whereType<Map>().map((d) => '${d['name'] ?? ''}').where((s) => s.isNotEmpty).toList();
    if (depts.isNotEmpty) return depts.join(', ');
    final recips = (p['recipients'] as List? ?? const []).length;
    return recips > 0 ? '$recips recipients' : 'Targeted';
  }

  Future<void> _react(String type) async {
    try {
      final d = await widget.ctx.api.post('/feed/posts/${widget.post['id']}/reactions', body: {'reaction_type': type});
      if (d is Map && mounted) setState(() => _reactions = Map<String, dynamic>.from(d));
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Delete announcement?'),
        content: const Text('This announcement will be permanently removed from the feed.'),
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
      await widget.ctx.api.delete('/feed/posts/${widget.post['id']}');
      if (mounted) {
        showSnack(context, 'Announcement deleted.');
        widget.onChanged();
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.post;
    final counts = Map<String, dynamic>.from((_reactions['counts'] ?? const {}) as Map);
    final mine = '${_reactions['user_reaction'] ?? ''}'.toUpperCase();
    final isAuthor = p['is_author'] == true;
    final canEdit = p['can_edit'] == true || (isAuthor && widget.canCreate);
    final canDelete = p['can_delete'] == true || (isAuthor && (widget.canCreate || widget.canManage)) || (widget.canManage && '${p['status']}' == 'PUBLISHED');
    final canReadership = isAuthor || widget.canManage;
    final attachments = (p['attachments'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final voices = (p['voice_notes'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

    return Card(
      child: InkWell(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => _PostDetail(
            ctx: widget.ctx,
            post: p,
            canInteract: widget.canInteract,
            canReadership: canReadership,
            canManage: widget.canManage,
            onChanged: widget.onChanged,
          ),
        )),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              CircleAvatar(radius: 16, child: Text(_author.isEmpty ? '?' : _author[0].toUpperCase())),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_author, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text('${Fmt.dateTime(p['published_at'] ?? p['created_at'])} · $_audienceLabel', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
                ]),
              ),
              if (p['is_read'] == false) const Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.circle, size: 10, color: AppColors.primary)),
              if (canReadership || canEdit || canDelete)
                PopupMenuButton<String>(
                  onSelected: (v) {
                    if (v == 'readership') showReadershipSheet(context, widget.ctx, '${p['id']}');
                    if (v == 'edit') widget.onEdit();
                    if (v == 'delete') _delete();
                  },
                  itemBuilder: (_) => [
                    if (canReadership) const PopupMenuItem(value: 'readership', child: Text('Readership')),
                    if (canEdit) const PopupMenuItem(value: 'edit', child: Text('Edit')),
                    if (canDelete) const PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: AppColors.danger))),
                  ],
                ),
            ]),
            const SizedBox(height: 10),
            if ((p['title'] ?? '').toString().isNotEmpty) ...[
              Text('${p['title']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: 4),
            ],
            if ((p['content'] ?? '').toString().isNotEmpty)
              Text('${p['content']}', maxLines: 6, overflow: TextOverflow.ellipsis),
            FeedMediaChips(ctx: widget.ctx, attachments: attachments, voiceNotes: voices),
            const SizedBox(height: 8),
            Row(children: [
              for (final r in const [('LIKE', Icons.thumb_up_alt_outlined, 'like'), ('CELEBRATE', Icons.celebration_outlined, 'celebrate'), ('SUPPORT', Icons.volunteer_activism_outlined, 'support')])
                TextButton.icon(
                  onPressed: widget.canInteract ? () => _react(r.$1) : null,
                  icon: Icon(r.$2, size: 18, color: mine == r.$1 ? AppColors.primary : null),
                  label: Text('${counts[r.$3] ?? 0}'),
                ),
              const Spacer(),
              Text('${p['comments_count'] ?? 0} comments', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
            ]),
          ]),
        ),
      ),
    );
  }
}

// ============================================================================ Announcement Detail & Comments

Future<void> showReadershipSheet(BuildContext context, ErpContext ctx, String postId) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.65,
        child: DetailLoader<Map<String, dynamic>>(
          load: () async => Map<String, dynamic>.from(await ctx.api.get('/feed/posts/$postId/readership') as Map),
          builder: (_, data, __) {
            final readers = (data['readers'] as List? ?? const []).whereType<Map>().toList();
            return Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text('Read by ${toInt(data['total_readers'])} people', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              ),
              Expanded(
                child: readers.isEmpty
                    ? const EmptyState(icon: Icons.visibility_outlined, title: noDataText, message: 'No readers yet')
                    : ListView.separated(
                        itemCount: readers.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final r = readers[i];
                          final name = feedUserName(r);
                          return ListTile(
                            leading: CircleAvatar(child: Text(name[0].toUpperCase())),
                            title: Text(name),
                            subtitle: Text([r['employee_code'], r['email']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
                            trailing: Text(Fmt.dateTime(r['read_at']), style: const TextStyle(fontSize: 11, color: AppColors.slate500)),
                          );
                        },
                      ),
              ),
            ]);
          },
        ),
      ),
    ),
  );
}

class _PostDetail extends StatefulWidget {
  const _PostDetail({
    required this.ctx,
    required this.post,
    required this.canInteract,
    required this.canReadership,
    required this.canManage,
    required this.onChanged,
  });

  final ErpContext ctx;
  final Map<String, dynamic> post;
  final bool canInteract;
  final bool canReadership;
  final bool canManage;
  final VoidCallback onChanged;

  @override
  State<_PostDetail> createState() => _PostDetailState();
}

class _PostDetailState extends State<_PostDetail> {
  final _comment = TextEditingController();
  Key _key = UniqueKey();

  @override
  void initState() {
    super.initState();
    widget.ctx.api.post('/feed/posts/${widget.post['id']}/read', body: const {}).then((_) => widget.onChanged()).catchError((_) {});
  }

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _comment.text.trim();
    if (text.isEmpty) return;
    try {
      await widget.ctx.api.post('/feed/posts/${widget.post['id']}/comments', body: {'content': text});
      _comment.clear();
      if (mounted) {
        setState(() => _key = UniqueKey());
        widget.onChanged();
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _editComment(Map c) async {
    final ctrl = TextEditingController(text: '${c['content'] ?? ''}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Edit comment'),
        content: TextField(controller: ctrl, minLines: 1, maxLines: 5, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, ctrl.text.trim().isNotEmpty), child: const Text('Save')),
        ],
      ),
    );
    final updated = ctrl.text.trim();
    ctrl.dispose();
    if (ok != true) return;
    try {
      await widget.ctx.api.patch('/feed/posts/${widget.post['id']}/comments/${c['id']}', body: {'content': updated});
      if (mounted) setState(() => _key = UniqueKey());
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _deleteComment(Map c) async {
    try {
      await widget.ctx.api.delete('/feed/posts/${widget.post['id']}/comments/${c['id']}');
      if (mounted) {
        setState(() => _key = UniqueKey());
        widget.onChanged();
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.post;
    final attachments = (p['attachments'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final voices = (p['voice_notes'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text('${p['title'] ?? 'Announcement'}', overflow: TextOverflow.ellipsis),
        actions: [
          if (widget.canReadership)
            IconButton(
              tooltip: 'Readership',
              icon: const Icon(Icons.visibility_outlined),
              onPressed: () => showReadershipSheet(context, widget.ctx, '${p['id']}'),
            ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: DetailLoader<List<dynamic>>(
            key: _key,
            load: () async {
              final d = await widget.ctx.api.get('/feed/posts/${p['id']}/comments');
              return d is List ? d : (d is Map ? (d['items'] ?? const []) as List : const []);
            },
            builder: (context, comments, _) => ListView(padding: const EdgeInsets.all(14), physics: const AlwaysScrollableScrollPhysics(), children: [
              if ((p['content'] ?? '').toString().isNotEmpty)
                SelectableText('${p['content']}', style: const TextStyle(fontSize: 15, height: 1.4)),
              FeedMediaChips(ctx: widget.ctx, attachments: attachments, voiceNotes: voices),
              const Divider(height: 28),
              Text('Comments (${comments.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
              for (final c in comments.whereType<Map>())
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const CircleAvatar(radius: 14, child: Icon(Icons.person, size: 16)),
                  title: Text('${c['content'] ?? ''}'),
                  subtitle: Text('${feedUserName(c['author'], fallback: '${c['author_name'] ?? ''}')} · ${Fmt.dateTime(c['created_at'])}'),
                  trailing: (c['is_author'] == true && widget.canInteract) || c['can_delete'] == true || widget.canManage
                      ? PopupMenuButton<String>(
                          onSelected: (v) {
                            if (v == 'edit') _editComment(c);
                            if (v == 'delete') _deleteComment(c);
                          },
                          itemBuilder: (_) => [
                            if (c['is_author'] == true && widget.canInteract) const PopupMenuItem(value: 'edit', child: Text('Edit')),
                            if (c['can_delete'] == true || c['is_author'] == true || widget.canManage)
                              const PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: AppColors.danger))),
                          ],
                        )
                      : null,
                ),
            ]),
          ),
        ),
        if (widget.canInteract)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 8),
              child: Row(children: [
                Expanded(child: TextField(controller: _comment, minLines: 1, maxLines: 4, decoration: const InputDecoration(hintText: 'Write a comment…', isDense: true))),
                IconButton(icon: const Icon(Icons.send), onPressed: _send),
              ]),
            ),
          ),
      ]),
    );
  }
}

// ============================================================================ Compose / Edit Announcement

class _PostComposerSheet extends StatefulWidget {
  const _PostComposerSheet({required this.ctx, this.existing});
  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  @override
  State<_PostComposerSheet> createState() => _PostComposerSheetState();
}

class _PostComposerSheetState extends State<_PostComposerSheet> {
  late final _title = TextEditingController(text: '${widget.existing?['title'] ?? ''}');
  late final _content = TextEditingController(text: '${widget.existing?['content'] ?? ''}');
  late String _audience = '${widget.existing?['audience_type'] ?? 'ALL'}'.toUpperCase() == 'SELECTED' ? 'SELECTED' : 'ALL';
  final Set<String> _deptIds = {};
  List<Map<String, dynamic>> _departments = const [];
  final List<Map<String, dynamic>> _existingMedia = [];
  final List<Map<String, dynamic>> _addedMedia = [];
  final Set<String> _removedMediaIds = {};
  bool _uploading = false;
  bool _saving = false;
  String? _error;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    for (final d in (widget.existing?['targeted_departments'] as List? ?? const []).whereType<Map>()) {
      if (d['department_id'] != null) _deptIds.add('${d['department_id']}');
    }
    for (final m in (widget.existing?['attachments'] as List? ?? const []).whereType<Map>()) {
      _existingMedia.add(Map<String, dynamic>.from(m));
    }
    widget.ctx.api.get('/feed/departments/eligible').then((d) {
      if (!mounted) return;
      final list = d is List ? d : const [];
      setState(() => _departments = list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    for (final m in _addedMedia) {
      unawaited(deleteStagedFeedMedia(widget.ctx, m['id']));
    }
    super.dispose();
  }

  Future<void> _attach() async {
    if (_existingMedia.length + _addedMedia.length >= maxFeedMediaPerItem) {
      setState(() => _error = 'Maximum $maxFeedMediaPerItem attachments allowed.');
      return;
    }
    setState(() {
      _uploading = true;
      _error = null;
    });
    final up = await pickAndUploadFeedMedia(context, widget.ctx, scope: 'POST');
    if (mounted) {
      setState(() {
        _uploading = false;
        if (up != null) _addedMedia.add(up);
      });
    }
  }

  Future<void> _save() async {
    final content = _content.text.trim();
    final hasAnyMedia = _existingMedia.isNotEmpty || _addedMedia.isNotEmpty;
    if (content.isEmpty && !hasAnyMedia) {
      setState(() => _error = 'Enter a message or attach a file.');
      return;
    }
    if (_audience == 'SELECTED' && _deptIds.isEmpty) {
      setState(() => _error = 'Select at least one department or choose Everyone.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final title = _title.text.trim();
      if (_isEdit) {
        await widget.ctx.api.patch('/feed/posts/${widget.existing!['id']}', body: {
          'title': title.isEmpty ? null : title,
          'content': content,
          'audience_type': _audience,
          'department_ids': _audience == 'SELECTED' ? _deptIds.toList() : const <String>[],
          if (_addedMedia.isNotEmpty) 'add_media_ids': [for (final m in _addedMedia) '${m['id']}'],
          if (_removedMediaIds.isNotEmpty) 'remove_media_ids': _removedMediaIds.toList(),
        });
      } else {
        await widget.ctx.api.post('/feed/posts', body: {
          if (title.isNotEmpty) 'title': title,
          'content': content,
          'audience_type': _audience,
          'status': 'PUBLISHED',
          if (_audience == 'SELECTED') 'department_ids': _deptIds.toList(),
          if (_addedMedia.isNotEmpty) 'media_ids': [for (final m in _addedMedia) '${m['id']}'],
        });
      }
      _addedMedia.clear();
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(_isEdit ? 'Edit announcement' : 'New announcement', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 12),
              if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
              TextField(controller: _title, decoration: const InputDecoration(labelText: 'Title')),
              const SizedBox(height: 12),
              TextField(controller: _content, minLines: 4, maxLines: 10, decoration: const InputDecoration(labelText: 'Message')),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'ALL', label: Text('Everyone'), icon: Icon(Icons.public, size: 16)),
                  ButtonSegment(value: 'SELECTED', label: Text('Departments'), icon: Icon(Icons.groups_outlined, size: 16)),
                ],
                selected: {_audience},
                onSelectionChanged: (s) => setState(() => _audience = s.first),
              ),
              if (_audience == 'SELECTED' && _departments.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final d in _departments)
                      FilterChip(
                        label: Text('${d['name']} (${toInt(d['member_count'])})', style: const TextStyle(fontSize: 12)),
                        selected: _deptIds.contains('${d['id']}'),
                        onSelected: (sel) => setState(() {
                          final id = '${d['id']}';
                          if (sel) {
                            _deptIds.add(id);
                          } else {
                            _deptIds.remove(id);
                          }
                        }),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              if (_existingMedia.isNotEmpty || _addedMedia.isNotEmpty)
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final m in _existingMedia)
                      InputChip(
                        label: Text('${m['file_name'] ?? 'File'}', style: const TextStyle(fontSize: 12)),
                        onDeleted: () => setState(() {
                          _removedMediaIds.add('${m['id']}');
                          _existingMedia.removeWhere((x) => x['id'] == m['id']);
                        }),
                      ),
                    for (final m in _addedMedia)
                      InputChip(
                        label: Text('${m['file_name'] ?? 'File'}', style: const TextStyle(fontSize: 12)),
                        onDeleted: () async {
                          setState(() => _addedMedia.removeWhere((x) => x['id'] == m['id']));
                          await deleteStagedFeedMedia(widget.ctx, m['id']);
                        },
                      ),
                  ],
                ),
              OutlinedButton.icon(
                icon: _uploading ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.attach_file),
                label: const Text('Attach file or photo'),
                onPressed: _uploading || _saving ? null : _attach,
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _saving || _uploading ? null : _save,
                child: Text(_saving ? 'Saving…' : (_isEdit ? 'Save changes' : 'Publish')),
              ),
            ]),
          ),
        ),
      );
}
