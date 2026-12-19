import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'online/online_hub_page.dart';

@pragma('vm:entry-point')
Future<void> plyrgramFirebaseBackgroundHandler(RemoteMessage message) async {
  // The operating system displays notification payloads. Data-only messages
  // can be handled here when the notification UX is added.
  try {
    await Firebase.initializeApp();
  } catch (_) {
    // Firebase is optional until the owner adds the project configuration.
  }
}

class PushNotifications {
  PushNotifications._();

  static bool _ready = false;
  static bool _initializing = false;
  static String? _lastRegisteredToken;
  static StreamSubscription<String>? _tokenSubscription;
  static StreamSubscription<RemoteMessage>? _openedSubscription;

  static Future<void> initialize() async {
    if (_ready || _initializing) return;
    _initializing = true;
    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(plyrgramFirebaseBackgroundHandler);
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(alert: true, badge: true, sound: true);
      _tokenSubscription = messaging.onTokenRefresh.listen((token) {
        _register(token);
      });
      _openedSubscription = FirebaseMessaging.onMessageOpenedApp.listen((message) {
        // Navigation to a specific chat can be attached when deep-link routing is added.
      });
      _ready = true;
      if (PlyrgramApi.sessionActive.value) {
        final token = await messaging.getToken();
        if (token != null && token.isNotEmpty) await _register(token);
      }
    } catch (_) {
      // A missing google-services.json / Firebase project must not prevent
      // normal login or local app functionality.
      _ready = false;
    } finally {
      _initializing = false;
    }
  }

  static Future<void> onSessionChanged() async {
    if (!_ready || !PlyrgramApi.sessionActive.value) return;
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null && token.isNotEmpty) await _register(token);
    } catch (_) {
      // Push registration is best-effort; messaging remains usable without it.
    }
  }

  static Future<void> syncSettings() async {
    if (!_ready || !PlyrgramApi.sessionActive.value) return;
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null && token.isNotEmpty) await _register(token);
    } catch (_) {
      // Preference synchronization is best-effort while offline.
    }
  }

  static Future<void> _register(String token) async {
    if (!PlyrgramApi.sessionActive.value) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final showPreview = prefs.getBool('plyrgram_notify_previews') ?? true;
      await PlyrgramApi.registerPushToken(token,
        platform: Platform.isIOS ? 'ios' : 'android', showPreview: showPreview);
      _lastRegisteredToken = token;
    } catch (_) {
      // The token refresh stream will retry after the next refresh; session
      // restoration also calls onSessionChanged.
    }
  }

  static Future<void> unregisterCurrentDevice() async {
    final token = _lastRegisteredToken ?? await FirebaseMessaging.instance.getToken();
    if (token == null || token.isEmpty) return;
    await PlyrgramApi.unregisterPushToken(token,
      platform: Platform.isIOS ? 'ios' : 'android');
    _lastRegisteredToken = null;
  }

  static Future<void> dispose() async {
    await _tokenSubscription?.cancel();
    await _openedSubscription?.cancel();
  }
}
