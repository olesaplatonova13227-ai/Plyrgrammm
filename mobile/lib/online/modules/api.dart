part of '../online_hub_page.dart';

class PlyrgramApi {
  static const _urlKey = 'plyrgram_api_url';
  static const _tokenKey = 'plyrgram_access_token';
  static const _userKey = 'plyrgram_username';
  static const _secureStorage = FlutterSecureStorage();
  static final ValueNotifier<bool> sessionActive = ValueNotifier<bool>(false);

  static Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();
  static Future<String> get baseUrl async =>
      (await _prefs).getString(_urlKey) ?? 'https://YOUR_API_HOST';
  static Future<String?> get token => _secureStorage.read(key: _tokenKey);
  static Future<String?> get username => _secureStorage.read(key: _userKey);

  static Future<void> saveBaseUrl(String value) async {
    final normalized = value.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(normalized);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw const FormatException('Укажи полный адрес API, например https://api.example.com');
    }
    if (uri.scheme != 'https' && uri.host != '10.0.2.2' && uri.host != 'localhost') {
      throw const FormatException('Для реального сервера используй HTTPS. HTTP допустим только для локального теста.');
    }
    await (await _prefs).setString(_urlKey, normalized);
  }

  static Future<void> registerPushToken(String pushToken, {String platform = 'android', bool showPreview = true}) async {
    await request('/devices/push-token', method: 'POST', body: {
      'token': pushToken,
      'platform': platform,
      'device_name': 'PlyrGram mobile',
      'show_preview': showPreview,
    });
  }

  static Future<void> unregisterPushToken(String pushToken, {String platform = 'android'}) async {
    final base = await baseUrl;
    final accessToken = await token;
    if (accessToken == null || base.contains('YOUR_API_HOST')) return;
    final uri = Uri.parse('$base/devices/push-token');
    final response = await http.delete(uri, headers: {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $accessToken',
    }, body: jsonEncode({'token': pushToken, 'platform': platform})).timeout(const Duration(seconds: 15));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Не удалось отвязать push-токен: HTTP ${response.statusCode}');
    }
  }

  static Future<void> saveSession(String accessToken, String user) async {
    await _secureStorage.write(key: _tokenKey, value: accessToken);
    await _secureStorage.write(key: _userKey, value: user);
    sessionActive.value = true;
  }

  static Future<void> signOut() async {
    try {
      // Remove this device's FCM token before clearing the account session.
      try {
        final pushToken = await FirebaseMessaging.instance.getToken();
        if (pushToken != null && pushToken.isNotEmpty) {
          await unregisterPushToken(pushToken, platform: Platform.isIOS ? 'ios' : 'android');
        }
      } catch (_) {
        // Firebase may be unconfigured; normal sign-out must still work.
      }
      if (await token != null) {
        await request('/auth/logout', method: 'POST');
      }
    } catch (_) {
      // Always clear local credentials, even when the server is unreachable.
    } finally {
      await _secureStorage.delete(key: _tokenKey);
      await _secureStorage.delete(key: _userKey);
      sessionActive.value = false;
    }
  }

  static Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? body,
    bool auth = true,
  }) async {
    final base = await baseUrl;
    if (base.contains('YOUR_API_HOST')) {
      throw Exception('Сначала укажи адрес опубликованного Plyrgram API в настройках подключения.');
    }
    final uri = Uri.parse('$base$path');
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (auth) {
      final accessToken = await token;
      if (accessToken == null) throw Exception('Войди в аккаунт PlyrGram.');
      headers['Authorization'] = 'Bearer $accessToken';
    }
    late http.Response response;
    switch (method.toUpperCase()) {
      case 'GET':
        response = await http.get(uri, headers: headers).timeout(const Duration(seconds: 20));
        break;
      case 'POST':
        response = await http.post(uri, headers: headers, body: jsonEncode(body ?? {})).timeout(const Duration(seconds: 20));
        break;
      case 'PUT':
        response = await http.put(uri, headers: headers, body: jsonEncode(body ?? {})).timeout(const Duration(seconds: 20));
        break;
      case 'PATCH':
        response = await http.patch(uri, headers: headers, body: jsonEncode(body ?? {})).timeout(const Duration(seconds: 20));
        break;
      case 'DELETE':
        response = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 20));
        break;
      default:
        throw ArgumentError.value(method, 'method', 'Unsupported HTTP method');
    }
    final decoded = response.body.isEmpty ? <String, dynamic>{} : jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = decoded['detail']?.toString() ?? 'HTTP ${response.statusCode}';
      throw Exception(detail);
    }
    return decoded;
  }


  static Future<Map<String, dynamic>> uploadAttachment(
    int chatId, Uint8List bytes, String fileName,
  ) async {
    final base = await baseUrl;
    final accessToken = await token;
    if (accessToken == null) throw Exception('Войди в аккаунт PlyrGram.');
    if (base.contains('YOUR_API_HOST')) throw Exception('Сначала настрой адрес API.');
    final request = http.MultipartRequest('POST', Uri.parse('$base/chats/$chatId/attachments'));
    request.headers['Authorization'] = 'Bearer $accessToken';
    request.files.add(http.MultipartFile.fromBytes('upload', bytes, filename: fileName));
    final response = await request.send().timeout(const Duration(seconds: 60));
    final body = await response.stream.bytesToString();
    final decoded = body.isEmpty ? <String, dynamic>{} : jsonDecode(body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(decoded['detail']?.toString() ?? 'HTTP ${response.statusCode}');
    }
    return decoded;
  }

  static Future<List<Map<String, dynamic>>> getStickerPacks() async {
    final result = await request('/stickers/packs');
    return (result['packs'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  static Future<Map<String, List<String>>> getStickerPreferences() async {
    final result = await request('/stickers/preferences');
    return {
      'favorites': (result['favorites'] as List? ?? const []).map((v) => v.toString()).toList(),
      'recent': (result['recent'] as List? ?? const []).map((v) => v.toString()).toList(),
    };
  }

  static Future<void> saveStickerPreferences({
    required List<String> favorites,
    required List<String> recent,
  }) async {
    await request('/stickers/preferences', method: 'PUT', body: {
      'favorites': favorites.take(200).toList(),
      'recent': recent.take(50).toList(),
    });
  }

  static Future<Map<String, dynamic>> importTelegramStickerPack(String packUrl) =>
      request('/stickers/import-telegram', method: 'POST', body: {'pack_url': packUrl});

  static Future<Map<String, dynamic>> sendStickerItem(int chatId, String itemId, {int? replyToId}) =>
      request('/chats/$chatId/stickers/$itemId', method: 'POST', body: {
        if (replyToId != null) 'reply_to_id': replyToId,
      });

  static Future<void> removeStickerPack(String packId) async {
    await request('/stickers/packs/$packId', method: 'DELETE');
  }

  static Future<Uint8List> downloadStickerItem(String itemId) async {
    final base = await baseUrl;
    final accessToken = await token;
    if (accessToken == null) throw Exception('Войди в аккаунт PlyrGram.');
    if (base.contains('YOUR_API_HOST')) throw Exception('Сначала настрой адрес API.');
    final response = await http.get(Uri.parse('$base/stickers/items/$itemId'), headers: {
      'Authorization': 'Bearer $accessToken',
    }).timeout(const Duration(seconds: 30));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Не удалось загрузить стикер: HTTP ${response.statusCode}');
    }
    return response.bodyBytes;
  }

  static Future<Map<String, dynamic>> uploadProfileAvatar(Uint8List bytes, String fileName) async {
    final base = await baseUrl;
    final accessToken = await token;
    if (accessToken == null) throw Exception('Войди в аккаунт PlyrGram.');
    if (base.contains('YOUR_API_HOST')) throw Exception('Сначала настрой адрес API.');
    final request = http.MultipartRequest('POST', Uri.parse('$base/me/avatar'));
    request.headers['Authorization'] = 'Bearer $accessToken';
    request.files.add(http.MultipartFile.fromBytes('upload', bytes, filename: fileName));
    final response = await request.send().timeout(const Duration(seconds: 30));
    final body = await response.stream.bytesToString();
    final decoded = body.isEmpty ? <String, dynamic>{} : jsonDecode(body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(decoded['detail']?.toString() ?? 'Не удалось загрузить аватар');
    }
    return decoded;
  }

  static Future<Uint8List> downloadProfileAvatar(String username) async {
    final base = await baseUrl;
    final accessToken = await token;
    if (accessToken == null) throw Exception('Войди в аккаунт PlyrGram.');
    final response = await http.get(
      Uri.parse('$base/users/${Uri.encodeComponent(username)}/avatar'),
      headers: {'Authorization': 'Bearer $accessToken'},
    ).timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Не удалось загрузить фотографию профиля');
    }
    return response.bodyBytes;
  }

  static Future<Uint8List> downloadAttachment(String attachmentId) async {
    final base = await baseUrl;
    final accessToken = await token;
    if (accessToken == null) throw Exception('Войди в аккаунт PlyrGram.');
    if (base.contains('YOUR_API_HOST')) throw Exception('Сначала настрой адрес API.');
    final response = await http.get(
      Uri.parse('$base/attachments/${Uri.encodeComponent(attachmentId)}'),
      headers: {'Authorization': 'Bearer $accessToken'},
    ).timeout(const Duration(seconds: 60));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String message = 'Не удалось скачать файл';
      try {
        message = (jsonDecode(response.body) as Map<String, dynamic>)['detail']?.toString() ?? message;
      } catch (_) {}
      throw Exception(message);
    }
    return response.bodyBytes;
  }


  static Future<Map<String, dynamic>> uploadStoryMedia(
    Uint8List bytes, String fileName, {required String caption, required int backgroundIndex,
    required String visibility}
  ) async {
    final base = await baseUrl;
    final accessToken = await token;
    if (accessToken == null) throw Exception('Войди в аккаунт PlyrGram.');
    if (base.contains('YOUR_API_HOST')) throw Exception('Сначала настрой адрес API.');
    final request = http.MultipartRequest('POST', Uri.parse('$base/stories/media'));
    request.headers['Authorization'] = 'Bearer $accessToken';
    request.fields['caption'] = caption;
    request.fields['background_index'] = backgroundIndex.toString();
    request.fields['visibility'] = visibility;
    request.files.add(http.MultipartFile.fromBytes('upload', bytes, filename: fileName));
    final response = await request.send().timeout(const Duration(seconds: 90));
    final body = await response.stream.bytesToString();
    final decoded = body.isEmpty ? <String, dynamic>{} : jsonDecode(body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(decoded['detail']?.toString() ?? 'HTTP ${response.statusCode}');
    }
    return decoded;
  }

  static Future<Uint8List> downloadStoryMedia(String storyId) async {
    final base = await baseUrl;
    final accessToken = await token;
    if (accessToken == null) throw Exception('Войди в аккаунт PlyrGram.');
    if (base.contains('YOUR_API_HOST')) throw Exception('Сначала настрой адрес API.');
    final response = await http.get(
      Uri.parse('$base/stories/${Uri.encodeComponent(storyId)}/media'),
      headers: {'Authorization': 'Bearer $accessToken'},
    ).timeout(const Duration(seconds: 90));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String message = 'История недоступна';
      try { message = (jsonDecode(response.body) as Map<String, dynamic>)['detail']?.toString() ?? message; } catch (_) {}
      throw Exception(message);
    }
    return response.bodyBytes;
  }

  static Future<String> storyMediaUrl(String storyId) async {
    final base = await baseUrl;
    return '$base/stories/${Uri.encodeComponent(storyId)}/media';
  }

  static Future<WebSocketChannel> connectChat(int chatId) async {
    final base = await baseUrl;
    final accessToken = await token;
    if (accessToken == null) throw Exception('Не выполнен вход');
    final uri = Uri.parse(base).replace(
      scheme: base.startsWith('https:') ? 'wss' : 'ws',
      path: '${Uri.parse(base).path}/ws/chats/$chatId',
      query: null,
    );
    final socket = WebSocketChannel.connect(uri);
    await socket.ready;
    socket.sink.add(jsonEncode({'token': accessToken}));
    return socket;
  }
}
