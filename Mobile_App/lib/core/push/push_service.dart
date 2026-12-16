import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

/// A push message the app received while open, or the one the user tapped.
class PushMessage {
  const PushMessage({required this.title, required this.body, required this.erpKey, required this.link, required this.tapped});
  final String title;
  final String body;
  final String erpKey;
  final String link;
  final bool tapped;
}

/// Firebase Cloud Messaging, entirely optional: if the Firebase config files are not
/// added to the platform projects yet (see README), initialisation fails quietly and
/// the app works normally without push.
class PushService {
  bool _ready = false;
  String? _token;
  final _messages = StreamController<PushMessage>.broadcast();
  final _tokenChanges = StreamController<String>.broadcast();

  bool get isAvailable => _ready;
  String? get token => _token;
  Stream<PushMessage> get messages => _messages.stream;
  Stream<String> get tokenChanges => _tokenChanges.stream;

  Future<void> init() async {
    if (_ready) return;
    try {
      await Firebase.initializeApp();
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission(alert: true, badge: true, sound: true);
      if (settings.authorizationStatus == AuthorizationStatus.denied) return;
      _token = await messaging.getToken();
      messaging.onTokenRefresh.listen((t) {
        _token = t;
        _tokenChanges.add(t);
      });
      FirebaseMessaging.onMessage.listen((m) => _messages.add(_toMessage(m, tapped: false)));
      FirebaseMessaging.onMessageOpenedApp.listen((m) => _messages.add(_toMessage(m, tapped: true)));
      final initial = await messaging.getInitialMessage();
      if (initial != null) {
        scheduleMicrotask(() => _messages.add(_toMessage(initial, tapped: true)));
      }
      _ready = true;
    } catch (e) {
      debugPrint('Push notifications unavailable: $e');
    }
  }

  PushMessage _toMessage(RemoteMessage m, {required bool tapped}) => PushMessage(
        title: m.notification?.title ?? '',
        body: m.notification?.body ?? '',
        erpKey: '${m.data['erp_key'] ?? ''}',
        link: '${m.data['link'] ?? ''}',
        tapped: tapped,
      );

  Future<void> deleteToken() async {
    if (!_ready) return;
    try {
      await FirebaseMessaging.instance.deleteToken();
      _token = await FirebaseMessaging.instance.getToken();
    } catch (_) {}
  }
}
