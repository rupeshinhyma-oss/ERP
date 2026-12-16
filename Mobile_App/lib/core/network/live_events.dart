import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

/// A change pushed by the ERP over `/api/v1/events/live` (same feed the web's liveClient.ts uses).
class LiveEvent {
  const LiveEvent({required this.erpKey, required this.eventType, required this.entity, required this.entityId});
  final String erpKey;
  final String eventType;
  final String entity;
  final String entityId;
}

/// One live connection for the active ERP: subscribes to module channels and the user's own channel,
/// reconnects with back-off, and re-opens with the fresh token after a token renewal.
class LiveEvents {
  LiveEvents._();
  static final instance = LiveEvents._();

  /// Module channels worth following on the phone (backend events/channels.py names); a channel the user may
  /// not see is simply refused by the server.
  static const moduleChannels = [
    'technical_tasks', 'tasks', 'companies', 'inventory', 'inquiries', 'suppliers', 'buyers', 'products',
  ];

  final _events = StreamController<LiveEvent>.broadcast();
  Stream<LiveEvent> get events => _events.stream;

  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  Timer? _retry;
  String? _erpKey;
  String? _apiBase;
  String? Function()? _token;
  String? _userId;
  int _attempt = 0;
  String? _connectedWith;

  void connect({required String erpKey, required String apiBase, required String? Function() token, required String? userId}) {
    if (_erpKey == erpKey && _apiBase == apiBase && _connectedWith == token()) return;
    disconnect();
    _erpKey = erpKey;
    _apiBase = apiBase;
    _token = token;
    _userId = userId;
    _open();
  }

  /// Call after a token renewal so the socket re-authenticates.
  void refreshToken() {
    if (_erpKey == null || _connectedWith == _token?.call()) return;
    _channel?.sink.close();
  }

  void disconnect() {
    _retry?.cancel();
    _sub?.cancel();
    _channel?.sink.close();
    _channel = null;
    _erpKey = null;
    _connectedWith = null;
  }

  void _open() {
    final base = _apiBase;
    final token = _token?.call();
    if (base == null || token == null || token.isEmpty) return;
    final wsBase = base.replaceFirst(RegExp(r'^http'), 'ws');
    final uri = Uri.parse('$wsBase/api/v1/events/live?token=${Uri.encodeQueryComponent(token)}');
    try {
      final ch = WebSocketChannel.connect(uri);
      _channel = ch;
      _connectedWith = token;
      for (final m in moduleChannels) {
        ch.sink.add(jsonEncode({'action': 'subscribe', 'channel': 'module:$m'}));
      }
      if (_userId != null && _userId!.isNotEmpty) ch.sink.add(jsonEncode({'action': 'subscribe', 'channel': 'user:$_userId'}));
      _sub = ch.stream.listen(_onMessage, onDone: _scheduleRetry, onError: (_) => _scheduleRetry(), cancelOnError: true);
    } catch (_) {
      _scheduleRetry();
    }
  }

  void _onMessage(dynamic raw) {
    _attempt = 0;
    try {
      final m = jsonDecode('$raw');
      if (m is Map && m['entity'] != null && m['event_type'] != null) {
        _events.add(LiveEvent(erpKey: _erpKey ?? '', eventType: '${m['event_type']}', entity: '${m['entity']}', entityId: '${m['entity_id'] ?? ''}'));
      }
    } catch (_) {}
  }

  void _scheduleRetry() {
    if (_erpKey == null) return;
    _retry?.cancel();
    final seconds = [2, 5, 10, 30, 60][_attempt.clamp(0, 4)];
    _attempt++;
    _retry = Timer(Duration(seconds: seconds), _open);
  }
}
