import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';

/// Inhyma › Feed — company announcements: read (marks as read), react, comment; post when allowed (feed.create).
/// Endpoints: GET/POST /feed/posts, POST /feed/posts/{id}/read|reactions, GET/POST /feed/posts/{id}/comments.
class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  int _tick = 0;

  // Web FeedPage: everyone may read and interact unless explicitly denied; posting needs feed.create.
  bool get _canPost => widget.ctx.can('feed.view') && widget.ctx.can('feed.create');
  bool get _canInteract => widget.ctx.can('feed.view') && widget.ctx.can('feed.interact');

  Future<void> _newPost() async {
    final title = TextEditingController();
    final content = TextEditingController();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('New announcement (everyone)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            TextField(controller: title, decoration: const InputDecoration(labelText: 'Title')),
            const SizedBox(height: 12),
            TextField(controller: content, minLines: 4, maxLines: 10, decoration: const InputDecoration(labelText: 'Message *')),
            const SizedBox(height: 16),
            FilledButton(onPressed: () => Navigator.pop(c, content.text.trim().isNotEmpty), child: const Text('Publish')),
          ]),
        ),
      ),
    );
    final body = {if (title.text.trim().isNotEmpty) 'title': title.text.trim(), 'content': content.text.trim()};
    title.dispose();
    content.dispose();
    if (ok != true) return;
    try {
      await widget.ctx.api.post('/feed/posts', body: body);
      if (mounted) setState(() => _tick++);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Feed')),
      floatingActionButton: _canPost ? FloatingActionButton.extended(onPressed: _newPost, icon: const Icon(Icons.campaign_outlined), label: const Text('Post')) : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: _tick,
        searchHint: 'Search announcements…',
        emptyTitle: 'No announcements yet',
        loader: (page, search, cancel) async {
          const size = 20;
          final d = await widget.ctx.api.get('/feed/posts', query: {'page': page, 'page_size': size, 'search': search}, cancel: cancel) as Map;
          return pageOf(d['items'] as List? ?? const [], page: page, pageSize: size, total: toInt(d['total']));
        },
        itemBuilder: (context, p) => _PostCard(ctx: widget.ctx, post: p, canInteract: _canInteract),
      ),
    );
  }
}

class _PostCard extends StatefulWidget {
  const _PostCard({required this.ctx, required this.post, required this.canInteract});
  final ErpContext ctx;
  final Map<String, dynamic> post;
  final bool canInteract;
  @override
  State<_PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<_PostCard> {
  late Map<String, dynamic> _reactions = Map<String, dynamic>.from((widget.post['reactions_summary'] ?? const {}) as Map);

  String get _author {
    final a = widget.post['author'];
    return a is Map ? '${a['display_name'] ?? a['name'] ?? a['full_name'] ?? ''}' : '${a ?? ''}';
  }

  Future<void> _react(String type) async {
    try {
      final d = await widget.ctx.api.post('/feed/posts/${widget.post['id']}/reactions', body: {'reaction_type': type});
      if (d is Map && mounted) setState(() => _reactions = Map<String, dynamic>.from(d));
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.post;
    final counts = Map<String, dynamic>.from((_reactions['counts'] ?? const {}) as Map);
    final mine = '${_reactions['user_reaction'] ?? ''}'.toUpperCase();
    return Card(
      child: InkWell(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _PostDetail(ctx: widget.ctx, post: p, canInteract: widget.canInteract))),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              CircleAvatar(radius: 16, child: Text(_author.isEmpty ? '?' : _author[0].toUpperCase())),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_author, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(Fmt.dateTime(p['published_at'] ?? p['created_at']), style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
                ]),
              ),
              if (p['is_read'] == false) const Icon(Icons.circle, size: 10, color: AppColors.primary),
            ]),
            const SizedBox(height: 10),
            if ((p['title'] ?? '').toString().isNotEmpty) Text('${p['title']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            Text('${p['content'] ?? ''}', maxLines: 6, overflow: TextOverflow.ellipsis),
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

class _PostDetail extends StatefulWidget {
  const _PostDetail({required this.ctx, required this.post, required this.canInteract});
  final ErpContext ctx;
  final Map<String, dynamic> post;
  final bool canInteract;
  @override
  State<_PostDetail> createState() => _PostDetailState();
}

class _PostDetailState extends State<_PostDetail> {
  final _comment = TextEditingController();
  Key _key = UniqueKey();

  @override
  void initState() {
    super.initState();
    widget.ctx.api.post('/feed/posts/${widget.post['id']}/read', body: const {}).catchError((_) => null);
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
      setState(() => _key = UniqueKey());
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.post;
    return Scaffold(
      appBar: AppBar(title: Text('${p['title'] ?? 'Announcement'}', overflow: TextOverflow.ellipsis)),
      body: Column(children: [
        Expanded(
          child: DetailLoader<List<dynamic>>(
            key: _key,
            load: () async {
              final d = await widget.ctx.api.get('/feed/posts/${p['id']}/comments');
              return d is List ? d : (d is Map ? (d['items'] ?? const []) as List : const []);
            },
            builder: (context, comments, _) => ListView(padding: const EdgeInsets.all(14), physics: const AlwaysScrollableScrollPhysics(), children: [
              SelectableText('${p['content'] ?? ''}', style: const TextStyle(fontSize: 15, height: 1.4)),
              const Divider(height: 28),
              Text('Comments (${comments.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
              for (final c in comments.whereType<Map>())
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const CircleAvatar(radius: 14, child: Icon(Icons.person, size: 16)),
                  title: Text('${c['content'] ?? ''}'),
                  subtitle: Text('${c['author'] is Map ? (c['author']['display_name'] ?? c['author']['name'] ?? '') : (c['author_name'] ?? '')} · ${Fmt.dateTime(c['created_at'])}'),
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
