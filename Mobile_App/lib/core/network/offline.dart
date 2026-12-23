import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// What happened offline (shown by the app as snack bars / banners).
enum OfflineEventKind { queued, flushed, failed, servedFromCache, online }

class OfflineEvent {
  const OfflineEvent(this.kind, {this.count = 0, this.message});
  final OfflineEventKind kind;
  final int count;
  final String? message;
}

/// One write made without a connection, replayed in order when the phone is back online.
class QueuedWrite {
  QueuedWrite({
    required this.id,
    required this.erpKey,
    required this.method,
    required this.path,
    this.query,
    this.body,
    required this.createdAt,
    this.status = 'pending',
    this.error,
    this.attempts = 0,
  });

  final String id;
  final String erpKey;
  final String method;
  final String path;
  final Map<String, dynamic>? query;
  final Object? body;
  final DateTime createdAt;
  String status; // pending | failed
  String? error;
  int attempts;

  Map<String, dynamic> toJson() => {
        'id': id,
        'erp': erpKey,
        'method': method,
        'path': path,
        'query': query,
        'body': body,
        'created': createdAt.toIso8601String(),
        'status': status,
        'error': error,
        'attempts': attempts,
      };

  factory QueuedWrite.fromJson(Map<String, dynamic> j) => QueuedWrite(
        id: '${j['id']}',
        erpKey: '${j['erp']}',
        method: '${j['method']}',
        path: '${j['path']}',
        query: j['query'] is Map ? Map<String, dynamic>.from(j['query'] as Map) : null,
        body: j['body'],
        createdAt: DateTime.tryParse('${j['created']}') ?? DateTime.now(),
        status: '${j['status'] ?? 'pending'}',
        error: j['error']?.toString(),
        attempts: (j['attempts'] as num?)?.toInt() ?? 0,
      );

  /// Short human description, e.g. "PATCH /technical-tasks/…/status".
  String get label {
    final parts = path.split('/').where((p) => p.isNotEmpty).map((p) => RegExp(r'^[0-9a-f-]{20,}$').hasMatch(p) ? '…' : p).join('/');
    return '${method.toUpperCase()} /$parts';
  }
}

/// Offline support shared by every ApiClient:
///  * GET responses are cached (last 150) so screens you have opened still show data without signal;
///  * JSON writes that fail because there is no connection are queued and replayed in order later.
/// Stored in SharedPreferences (tokens never go here; request bodies are business data the user typed).
class OfflineStore {
  OfflineStore._();
  static final instance = OfflineStore._();

  static const _cacheKey = 'offline.cache.v1';
  static const _queueKey = 'offline.queue.v1';
  static const _maxCache = 150;

  SharedPreferences? _prefs;
  final Map<String, Map<String, dynamic>> _cache = {};
  final List<QueuedWrite> _queue = [];
  final _events = StreamController<OfflineEvent>.broadcast();
  Timer? _saveTimer;

  Stream<OfflineEvent> get events => _events.stream;
  List<QueuedWrite> get queue => List.unmodifiable(_queue);
  int get pendingCount => _queue.where((q) => q.status == 'pending').length;
  int get failedCount => _queue.where((q) => q.status == 'failed').length;

  Future<void> load() async {
    if (_prefs != null) return;
    _prefs = await SharedPreferences.getInstance();
    try {
      final c = jsonDecode(_prefs!.getString(_cacheKey) ?? '{}');
      if (c is Map) c.forEach((k, v) => _cache['$k'] = Map<String, dynamic>.from(v as Map));
    } catch (_) {}
    try {
      final q = jsonDecode(_prefs!.getString(_queueKey) ?? '[]');
      if (q is List) _queue.addAll(q.whereType<Map>().map((e) => QueuedWrite.fromJson(Map<String, dynamic>.from(e))));
    } catch (_) {}
  }

  void emit(OfflineEvent e) => _events.add(e);

  // ------------------------------------------------------------------ cache
  static String keyFor(String erpKey, String path, Map<String, dynamic>? query) {
    final q = (query ?? const {}).entries.where((e) => e.value != null && '${e.value}'.isNotEmpty).map((e) => '${e.key}=${e.value}').toList()..sort();
    return '$erpKey|$path?${q.join('&')}';
  }

  void put(String key, dynamic body) {
    if (body == null) return;
    _cache.remove(key);
    _cache[key] = {'t': DateTime.now().toIso8601String(), 'b': body};
    while (_cache.length > _maxCache) {
      _cache.remove(_cache.keys.first);
    }
    _scheduleSave();
  }

  dynamic get(String key) => _cache[key]?['b'];

  void clearFor(String erpKey) {
    _cache.removeWhere((k, _) => k.startsWith('$erpKey|'));
    _scheduleSave();
  }

  // ------------------------------------------------------------------ queue
  QueuedWrite enqueue({required String erpKey, required String method, required String path, Map<String, dynamic>? query, Object? body}) {
    final w = QueuedWrite(id: const Uuid().v4(), erpKey: erpKey, method: method, path: path, query: query, body: body, createdAt: DateTime.now());
    _queue.add(w);
    _scheduleSave(immediate: true);
    emit(const OfflineEvent(OfflineEventKind.queued));
    return w;
  }

  void remove(String id) {
    _queue.removeWhere((q) => q.id == id);
    _scheduleSave(immediate: true);
  }

  void clearQueue() {
    _queue.clear();
    _scheduleSave(immediate: true);
  }

  void retryFailed() {
    for (final q in _queue) {
      if (q.status == 'failed') {
        q.status = 'pending';
        q.error = null;
      }
    }
    _scheduleSave(immediate: true);
  }

  void markFailed(QueuedWrite w, String message) {
    w
      ..status = 'failed'
      ..error = message
      ..attempts += 1;
    _scheduleSave(immediate: true);
  }

  void _scheduleSave({bool immediate = false}) {
    _saveTimer?.cancel();
    _saveTimer = Timer(Duration(milliseconds: immediate ? 0 : 800), () {
      final p = _prefs;
      if (p == null) return;
      p.setString(_cacheKey, jsonEncode(_cache));
      p.setString(_queueKey, jsonEncode(_queue.map((q) => q.toJson()).toList()));
    });
  }
}
