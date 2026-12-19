part of '../online_hub_page.dart';

class OnlineChatPage extends StatefulWidget {
  final int chatId;
  final String title;
  final String? peerUsername;
  final bool isGroup;
  final bool isChannel;
  final VoidCallback onWalletChanged;
  const OnlineChatPage({super.key, required this.chatId, required this.title, required this.peerUsername, this.isGroup = false, this.isChannel = false, required this.onWalletChanged});

  @override
  State<OnlineChatPage> createState() => _OnlineChatPageState();
}

class _OnlineChatPageState extends State<OnlineChatPage> with WidgetsBindingObserver {
  final input = TextEditingController();
  final scroll = ScrollController();
  final messages = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> pinnedMessages = [];
  WebSocketChannel? channel;
  StreamSubscription? subscription;
  bool busy = false;
  String? error;
  int? replyToId;
  String? replyPreview;
  String? chatWallpaper;
  Timer? _reconnectTimer;
  bool _connecting = false;
  bool _manuallyPaused = false;
  bool _disposed = false;
  int _reconnectAttempt = 0;
  int _socketGeneration = 0;
  final AudioRecorder _voiceRecorder = AudioRecorder();
  final AudioPlayer _voicePlayer = AudioPlayer();
  bool _recordingVoice = false;
  String? _playingVoiceId;
  StreamSubscription<void>? _voiceCompleteSubscription;
  Timer? _draftSaveTimer;
  bool _draftReady = false;
  List<Map<String, dynamic>> _mentionMembers = [];
  List<Map<String, dynamic>> _mentionSuggestions = [];
  int? _mentionStart;

  String? signedInUsername;
  String get _draftStorageKey => 'plyrgram_chat_draft_${widget.chatId}';
  String get _draftReplyStorageKey => '${_draftStorageKey}_reply';
  Future<void> _draftSyncQueue = Future<void>.value();

  @override
  void initState() {
    super.initState();
    input.addListener(_scheduleDraftSave);
    input.addListener(_updateMentionSuggestions);
    WidgetsBinding.instance.addObserver(this);
    if (widget.isGroup) _loadMentionMembers();
    _restoreDraft();
    _load();
    _connect();
    _loadChatWallpaper();
    PlyrgramApi.username.then((value) {
      if (mounted) setState(() {
        signedInUsername = value;
        _mentionMembers = _mentionMembers.where((member) => member['username'] != value).toList();
      });
    });
  }


  Future<void> _loadMentionMembers() async {
    try {
      final result = await PlyrgramApi.request('/chats/${widget.chatId}/members');
      final rows = (result['members'] as List? ?? const [])
          .whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
      if (mounted) setState(() => _mentionMembers = rows
          .where((member) => member['username'] != signedInUsername).toList());
      _updateMentionSuggestions();
    } catch (_) {
      // Mention completion is optional; sending messages remains available.
    }
  }

  void _updateMentionSuggestions() {
    if (!mounted || !widget.isGroup) return;
    final selection = input.selection;
    if (!selection.isValid || !selection.isCollapsed) {
      if (_mentionSuggestions.isNotEmpty) setState(() { _mentionSuggestions = []; _mentionStart = null; });
      return;
    }
    final cursor = selection.baseOffset;
    if (cursor < 0 || cursor > input.text.length) return;
    final before = input.text.substring(0, cursor);
    final match = RegExp(r'(^|\s)@([A-Za-z0-9_]{0,32})$').firstMatch(before);
    if (match == null) {
      if (_mentionSuggestions.isNotEmpty) setState(() { _mentionSuggestions = []; _mentionStart = null; });
      return;
    }
    final query = (match.group(2) ?? '').toLowerCase();
    final start = match.start + (match.group(1)?.length ?? 0);
    final suggestions = _mentionMembers.where((member) =>
      member['username']?.toString().toLowerCase().startsWith(query) == true
    ).take(6).toList();
    setState(() { _mentionStart = start; _mentionSuggestions = suggestions; });
  }

  void _insertMention(Map<String, dynamic> member) {
    final start = _mentionStart;
    if (start == null) return;
    final cursor = input.selection.baseOffset;
    final username = member['username']?.toString() ?? '';
    final nextText = '${input.text.substring(0, start)}@$username ${input.text.substring(cursor)}';
    final nextCursor = start + username.length + 2;
    input.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextCursor),
    );
    setState(() { _mentionSuggestions = []; _mentionStart = null; });
  }

  Future<void> _restoreDraft() async {
    try {
      final remote = await PlyrgramApi.request('/chats/${widget.chatId}/draft');
      final draft = remote['content']?.toString() ?? '';
      final rawReply = remote['reply_to_id'];
      final replyId = rawReply is num ? rawReply.toInt() : null;
      if (mounted && input.text.isEmpty) {
        input.value = TextEditingValue(
          text: draft,
          selection: TextSelection.collapsed(offset: draft.length),
        );
        if (replyId != null) {
          setState(() {
            replyToId = replyId;
            replyPreview = 'Сообщение #$replyId';
          });
        }
      }
      final prefs = await SharedPreferences.getInstance();
      if (draft.trim().isEmpty && replyId == null) {
        await prefs.remove(_draftStorageKey);
        await prefs.remove(_draftReplyStorageKey);
      } else {
        await prefs.setString(_draftStorageKey, draft);
        if (replyId == null) {
          await prefs.remove(_draftReplyStorageKey);
        } else {
          await prefs.setInt(_draftReplyStorageKey, replyId);
        }
      }
    } catch (_) {
      // When offline, restore the last device-local copy instead.
      try {
        final prefs = await SharedPreferences.getInstance();
        final draft = prefs.getString(_draftStorageKey) ?? '';
        final replyId = prefs.getInt(_draftReplyStorageKey);
        if (mounted && input.text.isEmpty && (draft.isNotEmpty || replyId != null)) {
          input.value = TextEditingValue(
            text: draft,
            selection: TextSelection.collapsed(offset: draft.length),
          );
          if (replyId != null) {
            setState(() {
              replyToId = replyId;
              replyPreview = 'Сообщение #$replyId';
            });
          }
        }
      } catch (_) {
        // Missing local storage is equivalent to having no draft.
      }
    } finally {
      _draftReady = true;
      if (mounted && (input.text.isNotEmpty || replyToId != null)) {
        _scheduleDraftSave();
      }
    }
  }

  void _scheduleDraftSave() {
    if (!_draftReady || _disposed) return;
    final value = input.text;
    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(const Duration(milliseconds: 400), () {
      unawaited(_storeDraft(value));
    });
  }

  Future<void> _storeDraft(String value) async {
    final replyId = replyToId;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (value.trim().isEmpty && replyId == null) {
        await prefs.remove(_draftStorageKey);
        await prefs.remove(_draftReplyStorageKey);
      } else {
        await prefs.setString(_draftStorageKey, value);
        if (replyId == null) {
          await prefs.remove(_draftReplyStorageKey);
        } else {
          await prefs.setInt(_draftReplyStorageKey, replyId);
        }
      }
    } catch (_) {
      // Local cache is best-effort; try the account-level copy independently.
    }

    // Serialize writes so a slow older request cannot overwrite a newer draft.
    _draftSyncQueue = _draftSyncQueue.then((_) async {
      try {
        await PlyrgramApi.request('/chats/${widget.chatId}/draft', method: 'POST', body: {
          'content': value,
          'reply_to_id': replyId,
        });
      } catch (_) {
        // Keep the local copy. The next edit/reopen will retry synchronization.
      }
    });
    await _draftSyncQueue;
  }

  Future<void> _clearDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_draftStorageKey);
      await prefs.remove(_draftReplyStorageKey);
    } catch (_) {
      // Continue with the server clear even when the local cache is unavailable.
    }
    _draftSyncQueue = _draftSyncQueue.then((_) async {
      try {
        await PlyrgramApi.request('/chats/${widget.chatId}/draft', method: 'POST', body: {
          'content': '',
          'reply_to_id': null,
        });
      } catch (_) {
        // A server-side draft can be cleared on the next successful sync.
      }
    });
    await _draftSyncQueue;
  }

  @override
  void dispose() {
    _disposed = true;
    _draftSaveTimer?.cancel();
    if (_draftReady) unawaited(_storeDraft(input.text));
    input.removeListener(_scheduleDraftSave);
    input.removeListener(_updateMentionSuggestions);
    WidgetsBinding.instance.removeObserver(this);
    _reconnectTimer?.cancel();
    _socketGeneration++;
    subscription?.cancel();
    channel?.sink.close();
    _voiceCompleteSubscription?.cancel();
    _voiceRecorder.dispose();
    _voicePlayer.dispose();
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _manuallyPaused = false;
      if (channel == null && !_connecting) _connect();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _manuallyPaused = true;
      _reconnectTimer?.cancel();
      _socketGeneration++;
      subscription?.cancel();
      subscription = null;
      channel?.sink.close();
      channel = null;
    }
  }

  void _scheduleReconnect() {
    if (_disposed || _manuallyPaused || !mounted || _reconnectTimer?.isActive == true) return;
    final seconds = (1 << _reconnectAttempt.clamp(0, 5)).clamp(1, 30).toInt();
    _reconnectAttempt++;
    if (mounted) setState(() => error = 'Связь потеряна. Повторное подключение через ${seconds} с…');
    _reconnectTimer = Timer(Duration(seconds: seconds), () {
      _reconnectTimer = null;
      if (!_disposed && !_manuallyPaused && mounted) _connect();
    });
  }

  Future<void> _loadChatWallpaper() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('plyrgram_chat_wallpaper');
    if (saved != null && RegExp(r'^assets/plyrgram/wallpapers/wallpaper_(?:0[1-9]|1[0-9]|20)\.jpg$').hasMatch(saved)) {
      if (mounted) setState(() => chatWallpaper = saved);
    }
  }

  Future<void> _load() async {
    try {
      final data = await PlyrgramApi.request('/chats/${widget.chatId}/messages');
      if (mounted) setState(() { messages..clear()..addAll((data['messages'] as List).cast<Map<String, dynamic>>()); });
      await _markRead();
      if (widget.isGroup) await _refreshPins();
      _scrollBottom();
    } catch (e) { if (mounted) setState(() => error = e.toString()); }
  }

  Future<void> _connect() async {
    if (_disposed || _manuallyPaused || !mounted || _connecting || channel != null) return;
    _connecting = true;
    final generation = ++_socketGeneration;
    try {
      final socket = await PlyrgramApi.connectChat(widget.chatId);
      if (_disposed || _manuallyPaused || !mounted || generation != _socketGeneration) {
        await socket.sink.close();
        return;
      }
      channel = socket;
      _reconnectAttempt = 0;
      if (mounted) setState(() => error = null);
      subscription = socket.stream.listen((raw) {
        if (_disposed || generation != _socketGeneration) return;
        try {
          final event = jsonDecode(raw.toString()) as Map<String, dynamic>;
          if (event['event'] == 'read_receipt') {
            final receipt = event['data'] as Map<String, dynamic>;
            final readerId = receipt['reader_id'];
            final readerUsername = receipt['reader_username']?.toString();
            final lastReadId = (receipt['last_read_message_id'] as num?)?.toInt();
            if (lastReadId != null && readerUsername != signedInUsername && mounted) {
              setState(() {
                for (final message in messages) {
                  final messageId = (message['id'] as num?)?.toInt() ?? 0;
                  if (message['sender_username'] == signedInUsername && messageId <= lastReadId) {
                    final readBy = (message['read_by'] as List? ?? []).toList();
                    if (readerId != null && !readBy.contains(readerId)) readBy.add(readerId);
                    message['read_by'] = readBy;
                  }
                }
              });
            }
          } else if (event['event'] == 'message' || event['event'] == 'reaction' ||
              event['event'] == 'message_edited' || event['event'] == 'message_deleted') {
            final data = event['data'] as Map<String, dynamic>;
            if (mounted) {
              setState(() {
                final index = messages.indexWhere((m) => m['id'] == data['id']);
                if (index >= 0) {
                  messages[index] = data;
                } else {
                  messages.add(data);
                }
              });
              _scrollBottom();
              if (event['event'] == 'message') _markRead();
            }
          }
        } catch (_) {
          // Ignore malformed realtime events; the next sync restores server state.
        }
      }, onError: (Object e) {
        if (generation != _socketGeneration || _disposed) return;
        channel = null;
        subscription = null;
        _scheduleReconnect();
      }, onDone: () {
        if (generation != _socketGeneration || _disposed) return;
        channel = null;
        subscription = null;
        _scheduleReconnect();
      }, cancelOnError: true);

      // Reconcile messages missed while the socket was offline.
      await _load();
    } catch (e) {
      if (!_disposed && mounted && generation == _socketGeneration) {
        channel = null;
        subscription = null;
        setState(() => error = 'Не удалось подключить чат: $e');
        _scheduleReconnect();
      }
    } finally {
      _connecting = false;
    }
  }

  Future<void> _markRead() async {
    try {
      await PlyrgramApi.request('/chats/${widget.chatId}/read', method: 'POST');
    } catch (_) {
      // A revoked session or an inaccessible chat is handled by the next API call.
    }
  }

  void _scrollBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.animateTo(scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    });
  }


  Future<void> _chooseChatWallpaper() async {
    final wallpapers = List.generate(20, (index) =>
      'assets/plyrgram/wallpapers/wallpaper_${(index + 1).toString().padLeft(2, '0')}.jpg');
    final selected = await showModalBottomSheet<String>(
      context: context, isScrollControlled: true, backgroundColor: _onlinePanel,
      builder: (sheetContext) => SafeArea(child: SizedBox(
        height: MediaQuery.of(context).size.height * .62,
        child: GridView.builder(
          padding: const EdgeInsets.all(12),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3, crossAxisSpacing: 8, mainAxisSpacing: 8,
          ),
          itemCount: wallpapers.length,
          itemBuilder: (_, index) => InkWell(
            onTap: () => Navigator.pop(sheetContext, wallpapers[index]),
            child: ClipRRect(borderRadius: BorderRadius.circular(12),
              child: Image.asset(wallpapers[index], fit: BoxFit.cover)),
          ),
        ),
      )),
    );
    if (selected == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('plyrgram_chat_wallpaper', selected);
    if (mounted) setState(() => chatWallpaper = selected);
  }

  Future<void> _refreshPins() async {
    if (!widget.isGroup) return;
    try {
      final result = await PlyrgramApi.request('/chats/${widget.chatId}/pins');
      if (mounted) setState(() => pinnedMessages = (result['pins'] as List).cast<Map<String, dynamic>>());
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  void _notice(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }


  // ignore: unused_element
  Future<void> _reportPeer() async {
    final username = widget.peerUsername;
    if (username == null || username.isEmpty) { _notice('Нельзя пожаловаться на этот чат'); return; }
    final reasonController = TextEditingController();
    final detailsController = TextEditingController();
    final payload = await showDialog<Map<String, String>>(context: context, builder: (c) => AlertDialog(
      title: Text('Пожаловаться на @$username'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: reasonController, maxLength: 80,
          decoration: const InputDecoration(labelText: 'Причина', hintText: 'Например: спам')),
        TextField(controller: detailsController, maxLength: 500, maxLines: 3,
          decoration: const InputDecoration(labelText: 'Подробности')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, {
          'reason': reasonController.text.trim(), 'details': detailsController.text.trim(),
        }), child: const Text('Отправить')),
      ],
    ));
    reasonController.dispose(); detailsController.dispose();
    if (payload == null) return;
    if ((payload['reason'] ?? '').length < 3) { _notice('Укажи причину жалобы'); return; }
    try {
      await PlyrgramApi.request('/reports', method: 'POST', body: {
        'username': username, ...payload,
      });
      _notice('Жалоба отправлена создателю PlyrGram');
    } catch (e) { _notice(e.toString()); }
  }

  Future<bool> _currentUserIsGroupAdmin() async {
    try {
      final username = signedInUsername ?? await PlyrgramApi.username;
      if (username == null || username.isEmpty) return false;
      final result = await PlyrgramApi.request('/chats/${widget.chatId}/members');
      final members = (result['members'] as List).cast<Map<String, dynamic>>();
      return members.any((member) =>
        member['username']?.toString().toLowerCase() == username.toLowerCase() &&
        member['role'] == 'admin');
    } catch (_) {
      return false;
    }
  }

  Future<void> _showGroupTools() async {
    final isAdmin = await _currentUserIsGroupAdmin();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: _onlinePanel,
      builder: (sheetContext) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.people_alt_outlined, color: _onlineViolet),
          title: const Text('Участники группы'), onTap: () {
            Navigator.pop(sheetContext); _showGroupMembers();
          }),
        if (isAdmin) ListTile(leading: const Icon(Icons.person_add_alt_1, color: _onlineViolet),
          title: const Text('Добавить участника'), onTap: () {
            Navigator.pop(sheetContext); _addGroupMember();
          }),
        if (isAdmin) ListTile(leading: const Icon(Icons.edit_outlined, color: _onlineViolet),
          title: const Text('Переименовать группу'), onTap: () {
            Navigator.pop(sheetContext); _renameGroup();
          }),
        ListTile(leading: const Icon(Icons.push_pin_outlined, color: _onlineViolet),
          title: const Text('Закреплённые сообщения'), onTap: () {
            Navigator.pop(sheetContext); _showPinnedMessages();
          }),
        ListTile(leading: const Icon(Icons.logout_rounded, color: Colors.orangeAccent),
          title: const Text('Покинуть группу'), onTap: () {
            Navigator.pop(sheetContext); _leaveGroup();
          }),
      ])),
    );
  }

  Future<void> _addGroupMember() async {
    final controller = TextEditingController();
    final username = await showDialog<String>(context: context, builder: (c) => AlertDialog(
      title: const Text('Добавить участника'),
      content: TextField(controller: controller, autofocus: true, decoration: const InputDecoration(labelText: 'Имя пользователя')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, controller.text.trim().replaceFirst(RegExp(r'^@'), '')),
          child: const Text('Добавить')),
      ],
    ));
    controller.dispose();
    if (username == null || username.isEmpty) return;
    try {
      await PlyrgramApi.request('/chats/${widget.chatId}/members', method: 'POST',
        body: {'usernames': [username]});
      _notice('Участник добавлен');
    } catch (e) { _notice(e.toString()); }
  }

  Future<void> _renameGroup() async {
    final controller = TextEditingController(text: widget.title);
    final title = await showDialog<String>(context: context, builder: (c) => AlertDialog(
      title: const Text('Название группы'),
      content: TextField(controller: controller, maxLength: 80),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, controller.text.trim()), child: const Text('Сохранить')),
      ],
    ));
    controller.dispose();
    if (title == null || title.length < 2) return;
    try {
      await PlyrgramApi.request('/chats/${widget.chatId}', method: 'PATCH', body: {'title': title});
      if (mounted) setState(() {});
      _notice('Название сохранено. Оно обновится в списке чатов после возврата.');
    } catch (e) { _notice(e.toString()); }
  }

  Future<void> _showUserProfile(String username) async {
    try {
      final profile = await PlyrgramApi.request('/users/${Uri.encodeComponent(username)}');
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context, isScrollControlled: true, backgroundColor: _onlinePanel,
        builder: (sheetContext) => SafeArea(child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ProfileAvatar(
              username: username,
              avatarUrl: profile['avatar_url']?.toString(),
              avatarId: profile['avatar_id']?.toString(),
              fallbackText: profile['display_name']?.toString() ?? username,
              radius: 38,
            ),
            const SizedBox(height: 12),
            Text(profile['display_name']?.toString() ?? username,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            Text('@${profile['username'] ?? username}', style: const TextStyle(color: _onlineMuted)),
            if (profile['is_verified'] == true) const Padding(
              padding: EdgeInsets.only(top: 6), child: Icon(Icons.verified, color: _onlineViolet, size: 18)),
            if ((profile['bio']?.toString() ?? '').isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 12), child: Text(profile['bio'].toString(), textAlign: TextAlign.center)),
            if (profile['phone_id'] != null)
              Padding(padding: const EdgeInsets.only(top: 8), child: Text('ID: ${profile['phone_id']}', style: const TextStyle(color: _onlineMuted))),
            const SizedBox(height: 16),
            if (profile['common_groups'] is List && (profile['common_groups'] as List).isNotEmpty)
              Align(alignment: Alignment.centerLeft, child: Text(
                'Общие группы: ${(profile['common_groups'] as List).map((g) => g['title']).join(', ')}',
                maxLines: 2, overflow: TextOverflow.ellipsis)),
            const SizedBox(height: 12),
            if (profile['is_self'] != true) Row(children: [
              if (profile['is_contact'] != true) Expanded(child: OutlinedButton.icon(
                onPressed: () async {
                  try {
                    await PlyrgramApi.request('/contacts', method: 'POST', body: {'username': username});
                    if (mounted) Navigator.pop(sheetContext);
                    _notice('Добавлено в контакты');
                  } catch (e) { _notice(e.toString()); }
                }, icon: const Icon(Icons.person_add_alt_1), label: const Text('В контакты'))),
              if (profile['is_contact'] == true) Expanded(child: OutlinedButton.icon(
                onPressed: () async {
                  try {
                    await PlyrgramApi.request('/contacts/${Uri.encodeComponent(username)}', method: 'DELETE');
                    if (mounted) Navigator.pop(sheetContext);
                    _notice('Удалено из контактов');
                  } catch (e) { _notice(e.toString()); }
                }, icon: const Icon(Icons.person_remove_alt_1), label: const Text('Убрать контакт'))),
              const SizedBox(width: 8),
              Expanded(child: FilledButton.icon(
                onPressed: () async {
                  Navigator.pop(sheetContext);
                  try {
                    final chat = await PlyrgramApi.request('/chats/direct', method: 'POST', body: {'username': username});
                    if (!mounted) return;
                    Navigator.push(context, MaterialPageRoute(builder: (_) => OnlineChatPage(
                      chatId: chat['id'] as int, title: profile['display_name']?.toString() ?? username,
                      peerUsername: username, onWalletChanged: widget.onWalletChanged)));
                  } catch (e) { _notice(e.toString()); }
                }, icon: const Icon(Icons.chat_bubble_outline), label: const Text('Написать'))),
            ]),
            if (profile['is_self'] != true) Align(alignment: Alignment.centerRight, child: TextButton.icon(
              onPressed: () async {
                final confirm = await showDialog<bool>(context: sheetContext, builder: (c) => AlertDialog(
                  title: const Text('Заблокировать пользователя?'),
                  content: Text('@$username не сможет взаимодействовать с тобой в PlyrGram.'),
                  actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
                    FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Заблокировать'))],
                ));
                if (confirm != true) return;
                try {
                  await PlyrgramApi.request('/me/blocked', method: 'POST', body: {'username': username});
                  if (mounted) Navigator.pop(sheetContext);
                  _notice('Пользователь заблокирован');
                } catch (e) { _notice(e.toString()); }
              }, icon: const Icon(Icons.block, color: Colors.redAccent), label: const Text('Заблокировать', style: TextStyle(color: Colors.redAccent)))),
          ]),
        )),
      );
    } catch (e) { _notice(e.toString()); }
  }

  Future<void> _showGroupMembers() async {
    try {
      final result = await PlyrgramApi.request('/chats/${widget.chatId}/members');
      final members = (result['members'] as List).cast<Map<String, dynamic>>();
      final username = signedInUsername ?? await PlyrgramApi.username;
      final isAdmin = members.any((member) =>
        member['username']?.toString().toLowerCase() == username?.toLowerCase() &&
        member['role'] == 'admin');
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context, isScrollControlled: true, backgroundColor: _onlinePanel,
        builder: (sheetContext) => SafeArea(child: SizedBox(
          height: MediaQuery.of(context).size.height * .65,
          child: Column(children: [
            const Padding(padding: EdgeInsets.all(16), child: Text('Участники группы',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18))),
            Expanded(child: ListView(children: members.map((member) => ListTile(
              onTap: () {
                Navigator.pop(sheetContext);
                _showUserProfile(member['username'].toString());
              },
              leading: ProfileAvatar(
                username: member['username'].toString(),
                avatarUrl: member['avatar_url']?.toString(),
                avatarId: member['avatar_id']?.toString(),
                fallbackText: member['display_name']?.toString() ?? '?',
              ),
              title: Text(member['display_name']?.toString() ?? member['username'].toString()),
              subtitle: Text('@${member['username']} · ${member['role'] == 'admin' ? 'администратор' : 'участник'}'),
              trailing: isAdmin ? PopupMenuButton<String>(
                onSelected: (action) async {
                  Navigator.pop(sheetContext);
                  final name = member['username'].toString();
                  try {
                    if (action == 'promote' || action == 'demote') {
                      await PlyrgramApi.request('/chats/${widget.chatId}/members/$name/role',
                        method: 'PATCH', body: {'role': action == 'promote' ? 'admin' : 'member'});
                      _notice('Роль обновлена');
                    } else if (action == 'remove') {
                      await PlyrgramApi.request('/chats/${widget.chatId}/members/$name', method: 'DELETE');
                      _notice('Участник удалён');
                    }
                  } catch (e) { _notice(e.toString()); }
                },
                itemBuilder: (_) => [
                  if (member['role'] != 'admin') const PopupMenuItem(value: 'promote', child: Text('Назначить администратором')),
                  if (member['role'] == 'admin') const PopupMenuItem(value: 'demote', child: Text('Снять права администратора')),
                  const PopupMenuItem(value: 'remove', child: Text('Удалить из группы')),
                ],
              ) : null,
            )).toList())),
          ]),
        )),
      );
    } catch (e) { _notice(e.toString()); }
  }

  Future<void> _showChannelComments(Map<String, dynamic> post) async {
    final postId = post['id'] as int?;
    if (postId == null) return;
    final controller = TextEditingController();
    int? replyTo;
    try {
      final initial = await PlyrgramApi.request(
        '/channels/${widget.chatId}/posts/$postId/comments');
      var comments = (initial['comments'] as List).cast<Map<String, dynamic>>();
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context, isScrollControlled: true, backgroundColor: _onlinePanel,
        builder: (sheetContext) => StatefulBuilder(builder: (sheetContext, refreshSheet) {
          Future<void> reload() async {
            final data = await PlyrgramApi.request(
              '/channels/${widget.chatId}/posts/$postId/comments');
            refreshSheet(() => comments = (data['comments'] as List).cast<Map<String, dynamic>>());
          }
          Future<void> send() async {
            final value = controller.text.trim();
            if (value.isEmpty) return;
            try {
              await PlyrgramApi.request(
                '/channels/${widget.chatId}/posts/$postId/comments', method: 'POST',
                body: {'content': value, if (replyTo != null) 'parent_comment_id': replyTo},
              );
              controller.clear();
              refreshSheet(() => replyTo = null);
              await reload();
            } catch (e) {
              if (sheetContext.mounted) ScaffoldMessenger.of(sheetContext)
                .showSnackBar(SnackBar(content: Text(e.toString())));
            }
          }
          return SafeArea(child: SizedBox(
            height: MediaQuery.of(context).size.height * .72,
            child: Column(children: [
              const Padding(padding: EdgeInsets.all(16), child: Text('Комментарии канала',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
              Expanded(child: comments.isEmpty
                ? const Center(child: Text('Комментариев пока нет'))
                : ListView.builder(itemCount: comments.length, itemBuilder: (_, index) {
                    final comment = comments[index];
                    final deleted = comment['deleted'] == true;
                    return ListTile(
                      contentPadding: EdgeInsets.only(left: comment['parent_comment_id'] == null ? 16 : 34, right: 12),
                      leading: CircleAvatar(radius: 17, child: Text((comment['author_username']?.toString().isNotEmpty == true
                        ? comment['author_username'].toString()[0] : '?').toUpperCase())),
                      title: Text('@${comment['author_username'] ?? ''}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      subtitle: Text(deleted ? 'Комментарий удалён' : comment['content']?.toString() ?? ''),
                      trailing: deleted ? null : PopupMenuButton<String>(onSelected: (action) async {
                        if (action == 'reply') refreshSheet(() => replyTo = comment['id'] as int);
                        if (action == 'delete') {
                          try {
                            await PlyrgramApi.request(
                              '/channels/${widget.chatId}/posts/$postId/comments/${comment['id']}', method: 'DELETE');
                            await reload();
                          } catch (e) { if (sheetContext.mounted) ScaffoldMessenger.of(sheetContext)
                            .showSnackBar(SnackBar(content: Text(e.toString()))); }
                        }
                      }, itemBuilder: (_) => [
                        const PopupMenuItem(value: 'reply', child: Text('Ответить')),
                        if (comment['is_mine'] == true)
                          const PopupMenuItem(value: 'delete', child: Text('Удалить')),
                      ]),
                    );
                  })),
              if (replyTo != null) ListTile(dense: true,
                title: Text('Ответ на комментарий #$replyTo'),
                trailing: IconButton(onPressed: () => refreshSheet(() => replyTo = null), icon: const Icon(Icons.close))),
              Padding(padding: EdgeInsets.fromLTRB(12, 4, 12, 12 + MediaQuery.of(sheetContext).viewInsets.bottom),
                child: Row(children: [
                  Expanded(child: TextField(controller: controller, minLines: 1, maxLines: 3,
                    decoration: const InputDecoration(hintText: 'Написать комментарий', border: OutlineInputBorder()))),
                  const SizedBox(width: 8),
                  IconButton.filled(onPressed: send, icon: const Icon(Icons.send_rounded)),
                ])),
            ]),
          ));
        }),
      );
    } catch (e) { if (mounted) _notice(e.toString()); }
    finally { controller.dispose(); }
  }

  Future<void> _showPinnedMessages() async {
    await _refreshPins();
    if (!mounted) return;
    if (pinnedMessages.isEmpty) { _notice('Закреплённых сообщений пока нет'); return; }
    await showModalBottomSheet<void>(
      context: context, backgroundColor: _onlinePanel,
      builder: (sheetContext) => SafeArea(child: ListView(
        shrinkWrap: true,
        children: [
          const ListTile(title: Text('Закреплённые сообщения', style: TextStyle(fontWeight: FontWeight.w800))),
          ...pinnedMessages.map((pin) {
            final message = pin['message'] as Map<String, dynamic>;
            return ListTile(
              leading: const Icon(Icons.push_pin_outlined, color: _onlineViolet),
              title: Text(message['content']?.toString() ?? 'Сообщение', maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text('@${message['sender_username'] ?? ''}'),
              trailing: IconButton(
                tooltip: 'Открепить',
                icon: const Icon(Icons.close_rounded),
                onPressed: () async {
                  Navigator.pop(sheetContext);
                  try {
                    await PlyrgramApi.request('/chats/${widget.chatId}/pins/${message['id']}', method: 'DELETE');
                    await _refreshPins();
                  } catch (e) { _notice(e.toString()); }
                },
              ),
            );
          }),
        ],
      )),
    );
  }

  Future<void> _leaveGroup() async {
    final yes = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Покинуть группу?'),
      content: const Text('Ты больше не сможешь читать сообщения этой группы.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Покинуть')),
      ],
    ));
    if (yes != true) return;
    try {
      if (widget.isChannel) {
        await PlyrgramApi.request('/channels/${widget.chatId}/subscribe', method: 'DELETE');
      } else {
        final username = await PlyrgramApi.username;
        await PlyrgramApi.request('/chats/${widget.chatId}/members/${Uri.encodeComponent(username ?? '')}', method: 'DELETE');
      }
      if (mounted) Navigator.pop(context);
    } catch (e) { _notice(e.toString()); }
  }

  Future<void> _pinMessage(Map<String, dynamic> message) async {
    try {
      await PlyrgramApi.request('/chats/${widget.chatId}/pins/${message['id']}', method: 'POST');
      await _refreshPins();
      _notice('Сообщение закреплено для группы');
    } catch (e) { _notice(e.toString()); }
  }

  Future<void> _forwardOnlineMessage(Map<String, dynamic> message) async {
    if (message['type'] != 'text' || message['deleted'] == true) {
      _notice('Пока пересылаются только текстовые сообщения.');
      return;
    }
    try {
      final result = await PlyrgramApi.request('/chats?folder=Все');
      final targets = (result['chats'] as List).cast<Map<String, dynamic>>()
        .where((chat) => chat['id'] != widget.chatId).toList();
      if (!mounted) return;
      if (targets.isEmpty) { _notice('Нет других чатов для пересылки.'); return; }
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: _onlinePanel,
        builder: (sheetContext) => SafeArea(child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Переслать в чат', style: TextStyle(fontWeight: FontWeight.w800))),
            ...targets.map((chat) => ListTile(
              leading: CircleAvatar(child: Icon(chat['is_channel'] == true
                ? Icons.campaign_outlined : chat['is_group'] == true ? Icons.groups_outlined : Icons.person)),
              title: Text(chat['title']?.toString() ?? 'Чат'),
              subtitle: Text(chat['is_channel'] == true ? 'Канал' : chat['is_group'] == true ? 'Группа' : 'Личный чат'),
              onTap: () async {
                Navigator.pop(sheetContext);
                try {
                  await PlyrgramApi.request('/messages/${message['id']}/forward', method: 'POST',
                    body: {'target_chat_id': chat['id']});
                  _notice('Сообщение переслано в «${chat['title']}»');
                } catch (e) { _notice(e.toString()); }
              },
            )),
          ],
        )),
      );
    } catch (e) { _notice(e.toString()); }
  }

  Widget _buildMessageText(String value) {
    final mentionPattern = RegExp(r'(?<![A-Za-z0-9_])@[A-Za-z0-9_]{3,32}\b');
    final matches = mentionPattern.allMatches(value).toList();
    if (matches.isEmpty) return Text(value);
    final spans = <TextSpan>[];
    var cursor = 0;
    for (final match in matches) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: value.substring(cursor, match.start)));
      }
      spans.add(TextSpan(
        text: match.group(0),
        style: const TextStyle(color: Color(0xFFB99AFF), fontWeight: FontWeight.w800),
      ));
      cursor = match.end;
    }
    if (cursor < value.length) spans.add(TextSpan(text: value.substring(cursor)));
    return RichText(text: TextSpan(style: DefaultTextStyle.of(context).style, children: spans));
  }

  Future<void> _showMessageActions(Map<String, dynamic> message) async {
    final isMine = message['sender_username'] == signedInUsername;
    await showModalBottomSheet<void>(context: context, backgroundColor: _onlinePanel,
      builder: (sheetContext) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.reply_rounded, color: _onlineViolet), title: const Text('Ответить'),
          onTap: () { setState(() { replyToId = message['id'] as int; replyPreview = message['content'].toString(); }); _scheduleDraftSave(); Navigator.pop(sheetContext); }),
        ListTile(leading: const Icon(Icons.add_reaction_outlined, color: _onlineViolet), title: const Text('Реакция'),
          onTap: () { Navigator.pop(sheetContext); _react(message); }),
        if (message['type'] == 'text' && message['deleted'] != true)
          ListTile(leading: const Icon(Icons.forward_rounded, color: _onlineViolet), title: const Text('Переслать'),
            onTap: () { Navigator.pop(sheetContext); _forwardOnlineMessage(message); }),
        if (widget.isGroup && !message['deleted'])
          ListTile(leading: const Icon(Icons.push_pin_outlined, color: _onlineViolet), title: const Text('Закрепить в группе'),
            onTap: () { Navigator.pop(sheetContext); _pinMessage(message); }),
        if (isMine && message['type'] == 'text') ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Изменить'),
          onTap: () { Navigator.pop(sheetContext); _editOnlineMessage(message); }),
        if (isMine) ListTile(leading: const Icon(Icons.delete_outline, color: Colors.redAccent), title: const Text('Удалить'),
          onTap: () { Navigator.pop(sheetContext); _deleteOnlineMessage(message); }),
      ])));
  }

  Future<void> _editOnlineMessage(Map<String, dynamic> message) async {
    final editor = TextEditingController(text: message['content']?.toString() ?? '');
    final text = await showDialog<String>(context: context, builder: (c) => AlertDialog(
      title: const Text('Изменить сообщение'), content: TextField(controller: editor, maxLines: 4),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, editor.text.trim()), child: const Text('Сохранить'))],
    ));
    editor.dispose();
    if (text == null || text.isEmpty) return;
    try {
      final updated = await PlyrgramApi.request('/messages/${message['id']}', method: 'PATCH', body: {'content': text});
      final index = messages.indexWhere((m) => m['id'] == updated['id']);
      if (mounted && index >= 0) setState(() => messages[index] = updated);
    } catch (e) { if (mounted) setState(() => error = e.toString()); }
  }

  Future<void> _deleteOnlineMessage(Map<String, dynamic> message) async {
    try {
      final updated = await PlyrgramApi.request('/messages/${message['id']}', method: 'DELETE');
      final index = messages.indexWhere((m) => m['id'] == updated['id']);
      if (mounted && index >= 0) setState(() => messages[index] = updated);
    } catch (e) { if (mounted) setState(() => error = e.toString()); }
  }

  Future<void> _send() async {
    final value = input.text.trim();
    if (value.isEmpty || busy) return;
    setState(() => busy = true);
    try {
      final message = await PlyrgramApi.request('/chats/${widget.chatId}/messages', method: 'POST', body: {
        'content': value, if (replyToId != null) 'reply_to_id': replyToId,
      });
      if (mounted && !messages.any((m) => m['id'] == message['id'])) setState(() => messages.add(message));
      final composerWasUnchanged = input.text.trim() == value;
      if (composerWasUnchanged) input.clear();
      if (mounted) setState(() { replyToId = null; replyPreview = null; });
      _draftSaveTimer?.cancel();
      if (composerWasUnchanged) {
        await _clearDraft();
      } else {
        _scheduleDraftSave();
      }
      _scrollBottom();
    } catch (e) { if (mounted) setState(() => error = e.toString()); }
    if (mounted) setState(() => busy = false);
  }


  Future<void> _scheduleCurrentMessage() async {
    final content = input.text.trim();
    if (content.isEmpty || busy) {
      _notice('Сначала напишите сообщение');
      return;
    }
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: now.add(const Duration(minutes: 5)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
      helpText: 'Дата отправки',
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now.add(const Duration(minutes: 10))),
      helpText: 'Время отправки',
    );
    if (time == null || !mounted) return;
    final localDate = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    if (!localDate.isAfter(DateTime.now().add(const Duration(minutes: 1)))) {
      _notice('Выберите время минимум через одну минуту');
      return;
    }
    setState(() => busy = true);
    try {
      final created = await PlyrgramApi.request(
        '/chats/${widget.chatId}/scheduled-messages',
        method: 'POST',
        body: {'content': content, 'scheduled_at': localDate.toUtc().toIso8601String()},
      );
      if (!mounted) return;
      if (input.text.trim() == content) input.clear();
      setState(() { replyToId = null; replyPreview = null; });
      _draftSaveTimer?.cancel();
      await _clearDraft();
      final sentAt = DateTime.tryParse(created['scheduled_at']?.toString() ?? '')?.toLocal();
      _notice('Сообщение запланировано: ${sentAt == null ? 'дата сохранена' : MaterialLocalizations.of(context).formatFullDate(sentAt)} в ${sentAt == null ? '' : TimeOfDay.fromDateTime(sentAt).format(context)}');
    } catch (e) {
      if (mounted) _notice(e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _showScheduledMessages() async {
    try {
      final response = await PlyrgramApi.request('/chats/${widget.chatId}/scheduled-messages');
      if (!mounted) return;
      final items = (response['scheduled_messages'] as List? ?? const [])
          .whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: _onlinePanel,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(child: SizedBox(
          height: MediaQuery.of(sheetContext).size.height * .6,
          child: Column(children: [
            const ListTile(title: Text('Запланированные сообщения', style: TextStyle(fontWeight: FontWeight.w800))),
            Expanded(child: items.isEmpty
              ? const Center(child: Text('Запланированных сообщений нет'))
              : ListView.builder(itemCount: items.length, itemBuilder: (_, index) {
                  final item = items[index];
                  final date = DateTime.tryParse(item['scheduled_at']?.toString() ?? '')?.toLocal();
                  return ListTile(
                    leading: const Icon(Icons.schedule_rounded, color: _onlineViolet),
                    title: Text(item['content']?.toString() ?? '', maxLines: 3, overflow: TextOverflow.ellipsis),
                    subtitle: Text(date == null ? 'Дата отправки' : '${MaterialLocalizations.of(context).formatFullDate(date)} · ${TimeOfDay.fromDateTime(date).format(context)}'),
                    trailing: IconButton(
                      tooltip: 'Отменить отправку', icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () async {
                        try {
                          await PlyrgramApi.request('/scheduled-messages/${item['id']}', method: 'DELETE');
                          if (sheetContext.mounted) Navigator.pop(sheetContext);
                          if (mounted) _showScheduledMessages();
                        } catch (e) {
                          if (sheetContext.mounted) ScaffoldMessenger.of(sheetContext).showSnackBar(SnackBar(content: Text(e.toString())));
                        }
                      },
                    ),
                  );
                })),
          ]),
        )),
      );
    } catch (e) {
      if (mounted) _notice(e.toString());
    }
  }

  Future<void> _toggleVoiceRecording() async {
    if (busy) return;
    if (_recordingVoice) {
      try {
        final path = await _voiceRecorder.stop();
        if (mounted) setState(() => _recordingVoice = false);
        if (path == null) return;
        final file = File(path);
        if (!await file.exists()) { _notice('Запись не найдена'); return; }
        final bytes = await file.readAsBytes();
        if (bytes.length < 44 || bytes.length > 15 * 1024 * 1024) {
          _notice('Запись пустая или превышает 15 МБ');
          return;
        }
        setState(() => busy = true);
        final message = await PlyrgramApi.uploadAttachment(widget.chatId, bytes, 'voice_${DateTime.now().millisecondsSinceEpoch}.wav');
        if (mounted && !messages.any((m) => m['id'] == message['id'])) {
          setState(() => messages.add(message));
          _scrollBottom();
        }
        await file.delete();
      } catch (e) {
        if (mounted) _notice('Не удалось отправить голосовое сообщение: $e');
      } finally {
        if (mounted) setState(() { busy = false; _recordingVoice = false; });
      }
      return;
    }
    try {
      if (!await _voiceRecorder.hasPermission()) {
        _notice('Разреши PlyrGram доступ к микрофону в настройках телефона');
        return;
      }
      final directory = await getTemporaryDirectory();
      final path = '${directory.path}/plyrgram_voice_${DateTime.now().millisecondsSinceEpoch}.wav';
      await _voiceRecorder.start(
        const RecordConfig(encoder: AudioEncoder.wav, sampleRate: 16000, numChannels: 1),
        path: path,
      );
      if (mounted) setState(() => _recordingVoice = true);
    } catch (e) {
      if (mounted) _notice('Не удалось начать запись: $e');
    }
  }

  Future<void> _playVoiceMessage(Map<String, dynamic> payload) async {
    final id = payload['attachment_id']?.toString();
    if (id == null || id.isEmpty) return;
    try {
      if (_playingVoiceId == id) {
        await _voicePlayer.pause();
        if (mounted) setState(() => _playingVoiceId = null);
        return;
      }
      final bytes = await PlyrgramApi.downloadAttachment(id);
      await _voicePlayer.stop();
      await _voicePlayer.play(BytesSource(bytes, mimeType: 'audio/wav'));
      if (mounted) setState(() => _playingVoiceId = id);
      await _voiceCompleteSubscription?.cancel();
      _voiceCompleteSubscription = _voicePlayer.onPlayerComplete.listen((_) {
        if (mounted) setState(() => _playingVoiceId = null);
      });
    } catch (e) {
      if (mounted) _notice('Не удалось воспроизвести запись: $e');
    }
  }

  Future<void> _sendAttachment() async {
    if (busy) return;
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp', 'pdf', 'txt', 'mp4'],
      );
      if (file == null) return;
      final size = await file.length();
      if (size == null || size == 0) { _notice('Не удалось прочитать файл'); return; }
      final isVideo = file.name.toLowerCase().endsWith('.mp4');
      final maxSize = isVideo ? 50 * 1024 * 1024 : 15 * 1024 * 1024;
      if (size > maxSize) { _notice(isVideo ? 'Видео должно быть не больше 50 МБ' : 'Максимальный размер файла — 15 МБ'); return; }
      final bytes = await file.readAsBytes();
      setState(() => busy = true);
      final message = await PlyrgramApi.uploadAttachment(widget.chatId, bytes, file.name);
      if (mounted && !messages.any((m) => m['id'] == message['id'])) {
        setState(() => messages.add(message));
        _scrollBottom();
      }
    } catch (e) {
      if (mounted) _notice(e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String _formatAttachmentSize(dynamic value) {
    final bytes = (value as num?)?.toInt() ?? 0;
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} КБ';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} МБ';
  }

  Future<void> _downloadAttachment(Map<String, dynamic> payload) async {
    final id = payload['attachment_id']?.toString();
    final name = payload['file_name']?.toString() ?? 'PlyrGram-file';
    if (id == null || id.isEmpty) { _notice('Не найден ID вложения'); return; }
    try {
      final bytes = await PlyrgramApi.downloadAttachment(id);
      final saved = await FilePicker.saveFile(fileName: name, bytes: bytes);
      if (saved != null && mounted) _notice('Файл сохранён');
    } catch (e) { _notice(e.toString()); }
  }

  Future<void> _sendEmoji() async {
    if (busy) return;
    const labels = <String, String>{
      'all': 'Все', 'classic': 'Классика', 'emotions': 'Эмоции',
      'gestures': 'Жесты', 'animals': 'Животные', 'food': 'Еда',
      'nature_travel_objects': 'Природа и другое',
    };
    final allAssets = <String>[
      ...plyrgramEmojiCategories.values.expand((items) => items),
    ];
    String selectedCategory = 'all';
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _onlinePanel,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, updateSheet) {
          final visibleAssets = selectedCategory == 'all'
              ? allAssets
              : (plyrgramEmojiCategories[selectedCategory] ?? const <String>[]);
          return SafeArea(child: SizedBox(
            height: MediaQuery.of(context).size.height * .72,
            child: Column(children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text('Эмодзи PlyrGram',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 19)),
              ),
              SizedBox(height: 44, child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                children: labels.entries.map((entry) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: ChoiceChip(
                    label: Text(entry.value),
                    selected: selectedCategory == entry.key,
                    onSelected: (_) => updateSheet(() => selectedCategory = entry.key),
                  ),
                )).toList(),
              )),
              Expanded(child: GridView.builder(
                padding: const EdgeInsets.all(12),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 6, crossAxisSpacing: 7, mainAxisSpacing: 7,
                ),
                itemCount: visibleAssets.length,
                itemBuilder: (_, index) => InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => Navigator.pop(sheetContext, visibleAssets[index]),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Image.asset(visibleAssets[index], fit: BoxFit.contain),
                  ),
                ),
              )),
            ]),
          ));
        },
      ),
    );
    if (selected == null || !mounted) return;
    try {
      final message = await PlyrgramApi.request('/chats/${widget.chatId}/messages', method: 'POST', body: {
        'content': 'Эмодзи', 'message_type': 'emoji', 'payload': {'asset_path': selected},
      });
      if (mounted && !messages.any((m) => m['id'] == message['id'])) {
        setState(() => messages.add(message));
        _scrollBottom();
      }
    } catch (e) { if (mounted) setState(() => error = e.toString()); }
  }

  Future<void> _sendSticker() async {
    if (busy) return;
    final prefs = await SharedPreferences.getInstance();
    const favoritesKey = 'plyrgram_favorite_stickers_v1';
    const recentKey = 'plyrgram_recent_stickers_v1';
    final favorites = <String>{...(prefs.getStringList(favoritesKey) ?? const <String>[])};
    var recent = <String>[...(prefs.getStringList(recentKey) ?? const <String>[])];
    List<Map<String, dynamic>> importedPacks = [];
    try { importedPacks = await PlyrgramApi.getStickerPacks(); } catch (_) {}
    try {
      final synced = await PlyrgramApi.getStickerPreferences();
      favorites.addAll(synced['favorites'] ?? const <String>[]);
      recent = [...(synced['recent'] ?? const <String>[]), ...recent].toSet().toList();
      final installedRemoteIds = importedPacks.expand((pack) =>
        (pack['items'] as List? ?? const []).whereType<Map>().map((item) => 'remote:${item['id']}')).toSet();
      favorites.removeWhere((value) => value.startsWith('remote:') && !installedRemoteIds.contains(value));
      recent.removeWhere((value) => value.startsWith('remote:') && !installedRemoteIds.contains(value));
      await prefs.setStringList(favoritesKey, favorites.toList()..sort());
      await prefs.setStringList(recentKey, recent);
      await PlyrgramApi.saveStickerPreferences(favorites: favorites.toList(), recent: recent);
    } catch (_) {
      // Local cache remains usable when offline or before the server migration is deployed.
    }
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _onlinePanel,
      builder: (sheetContext) {
        String query = '';
        String activeSet = 'all';
        final searchController = TextEditingController();
        return StatefulBuilder(builder: (context, updateSheet) {
          final sets = <String, String>{
            'all': 'Все', 'recent': 'Недавние', 'favorites': 'Избранное',
            'set_1': 'PlyrGram 1', 'set_2': 'PlyrGram 2',
            'set_3': 'PlyrGram 3', 'set_4': 'PlyrGram 4',
            for (final pack in importedPacks) pack['id'].toString(): pack['title'].toString(),
          };
          final localAssets = plyrgramStickerAssetPaths
              .map((asset) => <String, dynamic>{'kind': 'asset', 'asset': asset}).toList();
          final remoteItems = importedPacks.expand((pack) =>
            (pack['items'] as List? ?? const []).whereType<Map>().map((item) => <String, dynamic>{
              'kind': 'remote', 'id': item['id']?.toString() ?? '',
              'pack_id': pack['id']?.toString() ?? '',
              'content_type': item['content_type']?.toString() ?? 'image/webp',
              'emoji': item['emoji']?.toString() ?? '', 'pack_title': pack['title']?.toString() ?? '',
            })).toList();
          List<Map<String, dynamic>> base;
          if (activeSet == 'favorites' || activeSet == 'recent') {
            final values = activeSet == 'favorites' ? favorites.toList() : recent;
            base = values.map((value) {
              if (value.startsWith('remote:')) {
                final id = value.substring(7);
                return remoteItems.firstWhere((item) => item['id'] == id,
                    orElse: () => <String, dynamic>{'kind': 'missing'});
              }
              return <String, dynamic>{'kind': 'asset', 'asset': value};
            }).where((item) => item['kind'] != 'missing').toList();
          } else if (activeSet == 'all') {
            base = [...localAssets, ...remoteItems];
          } else if (activeSet.startsWith('set_')) {
            final packNumber = int.tryParse(activeSet.substring(4)) ?? 1;
            base = plyrgramStickerAssetPaths.asMap().entries
                .where((entry) => (entry.key ~/ 20) + 1 == packNumber)
                .map((entry) => <String, dynamic>{'kind': 'asset', 'asset': entry.value}).toList();
          } else {
            base = remoteItems.where((item) => item['kind'] == 'remote' &&
                item['pack_id'] == activeSet).toList();
          }
          final visible = base.where((item) {
            if (query.trim().isEmpty) return true;
            final searchable = '${item['asset'] ?? ''} ${item['emoji'] ?? ''} ${item['pack_title'] ?? ''}'.toLowerCase();
            return searchable.contains(query.trim().toLowerCase());
          }).toList();
          return SafeArea(child: SizedBox(
            height: MediaQuery.of(context).size.height * .80,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                child: Row(children: [
                  const Expanded(child: Text('Стикеры PlyrGram и Telegram',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18))),
                  TextButton.icon(
                    onPressed: () async {
                      final controller = TextEditingController();
                      final link = await showDialog<String>(context: context,
                        builder: (dialogContext) => AlertDialog(
                          title: const Text('Добавить набор Telegram'),
                          content: TextField(controller: controller, autofocus: true,
                            decoration: const InputDecoration(
                              hintText: 'https://t.me/addstickers/… или addemoji/…',
                              labelText: 'Ссылка на набор'),
                          ),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Отмена')),
                            FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('Добавить')),
                          ],
                        ));
                      controller.dispose();
                      if (link == null || link.isEmpty) return;
                      try {
                        await PlyrgramApi.importTelegramStickerPack(link);
                        final refreshed = await PlyrgramApi.getStickerPacks();
                        updateSheet(() { importedPacks = refreshed; activeSet = refreshed.isEmpty ? 'all' : refreshed.first['id'].toString(); });
                        if (mounted) ScaffoldMessenger.of(this.context).showSnackBar(
                          const SnackBar(content: Text('Набор стикеров добавлен')));
                      } catch (e) {
                        if (mounted) ScaffoldMessenger.of(this.context).showSnackBar(
                          SnackBar(content: Text('Не удалось добавить набор: $e')));
                      }
                    },
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Добавить'),
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: TextField(
                  controller: searchController,
                  onChanged: (value) => updateSheet(() => query = value),
                  decoration: InputDecoration(
                    hintText: 'Поиск по эмодзи или названию набора',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: query.isEmpty ? null : IconButton(
                      onPressed: () { searchController.clear(); updateSheet(() => query = ''); },
                      icon: const Icon(Icons.close_rounded)),
                    filled: true, fillColor: const Color(0xFF252B3A),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  ),
                ),
              ),
              SizedBox(height: 44, child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                children: sets.entries.map((entry) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: GestureDetector(
                    onLongPress: importedPacks.any((pack) => pack['id'].toString() == entry.key)
                      ? () async {
                          final confirm = await showDialog<bool>(context: context,
                            builder: (dialogContext) => AlertDialog(
                              title: const Text('Удалить набор?'),
                              content: Text('«${entry.value}» будет удалён из твоей библиотеки. Уже отправленные стикеры останутся в чатах.'),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Отмена')),
                                FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Удалить')),
                              ],
                            ));
                          if (confirm != true) return;
                          try {
                            await PlyrgramApi.removeStickerPack(entry.key);
                            final refreshed = await PlyrgramApi.getStickerPacks();
                            updateSheet(() { importedPacks = refreshed; if (activeSet == entry.key) activeSet = 'all'; });
                          } catch (e) {
                            if (mounted) ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(content: Text('Не удалось удалить набор: $e')));
                          }
                        }
                      : null,
                    child: ChoiceChip(
                      label: Text(entry.value, overflow: TextOverflow.ellipsis), selected: activeSet == entry.key,
                      onSelected: (_) => updateSheet(() => activeSet = entry.key),
                    ),
                  ),
                )).toList(),
              )),
              Expanded(child: visible.isEmpty
                ? Center(child: Text(activeSet == 'favorites' ? 'Пока нет избранных стикеров' :
                    importedPacks.isEmpty && activeSet == 'all'
                      ? 'Добавь набор по ссылке Telegram или выбери стикер PlyrGram'
                      : 'Ничего не найдено',
                    style: const TextStyle(color: _onlineMuted)))
                : GridView.builder(
                    padding: const EdgeInsets.all(12),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 4, crossAxisSpacing: 8, mainAxisSpacing: 8,
                    ),
                    itemCount: visible.length,
                    itemBuilder: (_, index) {
                      final item = visible[index];
                      final isRemote = item['kind'] == 'remote';
                      final value = isRemote ? 'remote:${item['id']}' : item['asset'].toString();
                      final isFavorite = favorites.contains(value);
                      return Stack(children: [
                        Positioned.fill(child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => Navigator.pop(sheetContext, value),
                          child: Container(
                            decoration: BoxDecoration(color: const Color(0xFF252B3A), borderRadius: BorderRadius.circular(12)),
                            padding: const EdgeInsets.all(5),
                            child: isRemote
                              ? PlyrgramStickerPreview(item: item)
                              : Image.asset(value, fit: BoxFit.contain),
                          ),
                        )),
                        Positioned(right: 1, top: 1, child: IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero, constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                          tooltip: isFavorite ? 'Убрать из избранного' : 'В избранное',
                          onPressed: () async {
                            updateSheet(() {
                              if (isFavorite) { favorites.remove(value); }
                              else { favorites.add(value); }
                            });
                            final sortedFavorites = favorites.toList()..sort();
                            await prefs.setStringList(favoritesKey, sortedFavorites);
                            try {
                              await PlyrgramApi.saveStickerPreferences(
                                favorites: sortedFavorites, recent: recent,
                              );
                            } catch (_) {
                              if (mounted) ScaffoldMessenger.of(this.context).showSnackBar(
                                const SnackBar(content: Text('Избранное сохранено на этом устройстве; синхронизация пока недоступна')),
                              );
                            }
                          },
                          icon: Icon(isFavorite ? Icons.star_rounded : Icons.star_border_rounded,
                            size: 19, color: isFavorite ? const Color(0xFFFFD166) : Colors.white70),
                        )),
                      ]);
                    },
                  )),
            ]),
          ));
        });
      },
    );
    if (selected == null || !mounted) return;
    setState(() => busy = true);
    try {
      final message = selected.startsWith('remote:')
          ? await PlyrgramApi.sendStickerItem(widget.chatId, selected.substring(7), replyToId: replyToId)
          : await PlyrgramApi.request(
              '/chats/${widget.chatId}/messages', method: 'POST',
              body: {
                'content': 'Стикер', 'message_type': 'sticker',
                'payload': {'asset_path': selected},
                if (replyToId != null) 'reply_to_id': replyToId,
              },
            );
      recent = <String>[selected, ...recent].toSet().take(50).toList();
      await prefs.setStringList(recentKey, recent);
      try {
        await PlyrgramApi.saveStickerPreferences(
          favorites: favorites.toList()..sort(), recent: recent,
        );
      } catch (_) {
        // Recent sticker remains in local history until sync is available.
      }
      if (mounted && !messages.any((m) => m['id'] == message['id'])) {
        setState(() { messages.add(message); replyToId = null; replyPreview = null; });
        _scrollBottom();
      }
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _react(Map<String, dynamic> message) async {
    const reactions = ['❤️', '🔥', '👍', '😂', '👏', '✨', '🎉', '🥰'];
    final chosen = await showModalBottomSheet<String>(context: context,
      backgroundColor: _onlinePanel,
      builder: (context) => SafeArea(child: Padding(padding: const EdgeInsets.all(18),
        child: Wrap(spacing: 14, runSpacing: 12, children: reactions.map((emoji) => InkWell(
          onTap: () => Navigator.pop(context, emoji),
          child: Padding(padding: const EdgeInsets.all(6), child: Text(emoji, style: const TextStyle(fontSize: 28))),
        )).toList()))));
    if (chosen == null) return;
    try {
      final updated = await PlyrgramApi.request('/messages/${message['id']}/reactions',
        method: 'POST', body: {'emoji': chosen});
      final index = messages.indexWhere((m) => m['id'] == updated['id']);
      if (mounted && index >= 0) setState(() => messages[index] = updated);
    } catch (e) { if (mounted) setState(() => error = e.toString()); }
  }

  Future<void> _sendGift() async {
    try {
      final data = await PlyrgramApi.request('/gifts');
      final gifts = (data['gifts'] as List).cast<Map<String, dynamic>>();
      if (!mounted) return;
      await showModalBottomSheet<void>(context: context, isScrollControlled: true, backgroundColor: _onlinePanel,
        builder: (sheetContext) => SafeArea(child: SizedBox(height: MediaQuery.of(context).size.height * .72,
          child: Column(children: [
            const Padding(padding: EdgeInsets.all(16), child: Text('Подарки Plyrgram', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20))),
            Expanded(child: ListView.builder(itemCount: gifts.length, itemBuilder: (_, i) {
              final gift = gifts[i];
              return ListTile(leading: Text(gift['emoji'].toString(), style: const TextStyle(fontSize: 29)),
                title: Text(gift['name'].toString()), subtitle: Text('${gift['rarity']} · ${gift['price']} тестовых ⭐'),
                trailing: const Icon(Icons.send_rounded, color: _onlineViolet),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  await _confirmGift(gift);
                });
            })),
          ]))));
    } catch (e) { if (mounted) setState(() => error = e.toString()); }
  }

  Future<String?> _chooseGiftRecipient() async {
    if (widget.peerUsername != null) return widget.peerUsername;
    try {
      final data = await PlyrgramApi.request('/chats/${widget.chatId}/members');
      final members = (data['members'] as List).cast<Map<String, dynamic>>()
        .where((m) => m['username'] != signedInUsername).toList();
      if (!mounted || members.isEmpty) return null;
      return await showModalBottomSheet<String>(context: context, backgroundColor: _onlinePanel,
        builder: (c) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(padding: EdgeInsets.all(14), child: Text('Кому отправить подарок?', style: TextStyle(fontWeight: FontWeight.w800))),
          ...members.map((m) => ListTile(leading: const CircleAvatar(child: Icon(Icons.person)),
            title: Text(m['display_name'].toString()), subtitle: Text('@${m['username']}'),
            onTap: () => Navigator.pop(c, m['username'].toString()))),
        ])));
    } catch (e) { if (mounted) setState(() => error = e.toString()); return null; }
  }

  Future<void> _confirmGift(Map<String, dynamic> gift) async {
    final yes = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Отправить подарок?'),
      content: Text('${gift['emoji']} ${gift['name']}\nЦена: ${gift['price']} тестовых Plyr Stars. Баллы не имеют денежной стоимости.'),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Отправить'))],
    ));
    if (yes != true) return;
    final recipient = await _chooseGiftRecipient();
    if (recipient == null) return;
    try {
      final response = await PlyrgramApi.request('/chats/${widget.chatId}/gifts', method: 'POST', body: {
        'gift_id': gift['id'], 'receiver_username': recipient, 'background_index': 0, 'pattern_index': 0,
      });
      final message = response['message'] as Map<String, dynamic>;
      if (mounted && !messages.any((m) => m['id'] == message['id'])) setState(() => messages.add(message));
      widget.onWalletChanged(); _scrollBottom();
    } catch (e) { if (mounted) setState(() => error = e.toString()); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(widget.title, style: const TextStyle(fontSize: 16)),
      Text(widget.isChannel ? 'Канал · публикации администраторов'
        : widget.isGroup ? 'Групповой онлайн-чат'
        : '@${widget.peerUsername} · online chat',
        style: const TextStyle(fontSize: 11, color: _onlineMuted)),
    ]), actions: [
      if (widget.isGroup) IconButton(tooltip: 'Управление группой', onPressed: _showGroupTools,
        icon: const Icon(Icons.group_outlined)),
      IconButton(tooltip: 'Обновить', onPressed: _load, icon: const Icon(Icons.refresh)),
      IconButton(tooltip: 'Фон чата', onPressed: _chooseChatWallpaper, icon: const Icon(Icons.wallpaper_outlined)),
    ]),
    body: Column(children: [
      if (widget.isGroup && pinnedMessages.isNotEmpty)
        Material(color: _onlineViolet.withValues(alpha: .14), child: ListTile(
          dense: true, leading: const Icon(Icons.push_pin_rounded, color: _onlineViolet),
          title: Text(pinnedMessages.first['message']['content']?.toString() ?? 'Закреплённое сообщение',
            maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('Закреплено сообщений: ${pinnedMessages.length}'),
          trailing: IconButton(icon: const Icon(Icons.keyboard_arrow_down),
            onPressed: _showPinnedMessages),
        )),
      Expanded(child: Stack(children: [
        if (chatWallpaper != null)
          Positioned.fill(child: Image.asset(chatWallpaper!, fit: BoxFit.cover)),
        ListView.builder(controller: scroll, padding: const EdgeInsets.all(14), itemCount: messages.length,
        itemBuilder: (context, index) {
          final item = messages[index];
          final mine = item['sender_username'] == (signedInUsername ?? '');
          final type = item['type']?.toString() ?? 'text';
          final payload = item['payload'] as Map<String, dynamic>? ?? {};
          final isGift = type == 'gift';
          final reactionValues = (item['reactions'] as Map<String, dynamic>? ?? {}).values.toSet().toList();
          return Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
            child: GestureDetector(onLongPress: () => _showMessageActions(item), child: Container(
              margin: const EdgeInsets.symmetric(vertical: 4), padding: const EdgeInsets.all(11),
              constraints: const BoxConstraints(maxWidth: 300),
              decoration: BoxDecoration(color: mine ? const Color(0xFF55418F) : _onlinePanel, borderRadius: BorderRadius.circular(16)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (!mine) Text(item['sender_username']?.toString() ?? '', style: const TextStyle(color: _onlineViolet, fontSize: 10)),
                if (isGift) Text('${payload['emoji'] ?? '🎁'} ${payload['name'] ?? 'Подарок'}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                if ((payload['forwarded_from'] as Map<String, dynamic>?) != null)
                  Text('Переслано от ${(payload['forwarded_from'] as Map<String, dynamic>)['display_name']}',
                    style: const TextStyle(color: _onlineViolet, fontSize: 10, fontWeight: FontWeight.w700)),
                if ((payload['reply_to_id'] as int?) != null) Text('↪ Ответ на сообщение #${payload['reply_to_id']}', style: const TextStyle(color: _onlineMuted, fontSize: 10)),
                if (type == 'sticker' && payload['sticker_item_id'] is String)
                  Padding(padding: const EdgeInsets.symmetric(vertical: 4),
                    child: PlyrgramRemoteSticker(
                      itemId: payload['sticker_item_id'].toString(),
                      contentType: payload['sticker_content_type']?.toString() ?? 'image/webp',
                      size: 132,
                    ))
                else if ((type == 'sticker' || type == 'emoji') && payload['asset_path'] is String)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: type == 'sticker'
                      ? TweenAnimationBuilder<double>(
                          tween: Tween(begin: .72, end: 1),
                          duration: const Duration(milliseconds: 260),
                          curve: Curves.easeOutBack,
                          builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
                          child: Image.asset(payload['asset_path'].toString(), width: 132, height: 132, fit: BoxFit.contain),
                        )
                      : Image.asset(payload['asset_path'].toString(), width: 132, height: 132, fit: BoxFit.contain),
                  )
                else if (type == 'attachment' &&
                    const ['image/png', 'image/jpeg', 'image/webp'].contains(payload['content_type']))
                  _ChatImageAttachment(
                    attachmentId: payload['attachment_id']?.toString() ?? '',
                    fileName: payload['file_name']?.toString() ?? 'Изображение',
                  )
                else if (type == 'attachment' && payload['content_type'] == 'video/mp4')
                  _ChatVideoAttachment(
                    attachmentId: payload['attachment_id']?.toString() ?? '',
                    fileName: payload['file_name']?.toString() ?? 'Видео.mp4',
                  )
                else if (type == 'attachment' && payload['content_type'] == 'audio/wav')
                  InkWell(
                    onTap: () => _playVoiceMessage(payload),
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 3),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(_playingVoiceId == payload['attachment_id'] ? Icons.pause_circle_filled : Icons.play_circle_fill,
                          color: _onlineViolet, size: 34),
                        const SizedBox(width: 9),
                        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Text('Голосовое сообщение', style: TextStyle(fontWeight: FontWeight.w700)),
                          Text(_formatAttachmentSize(payload['size_bytes']), style: const TextStyle(color: _onlineMuted, fontSize: 10)),
                        ]),
                      ]),
                    ),
                  )
                else if (type == 'attachment')
                  InkWell(
                    onTap: () => _downloadAttachment(payload),
                    borderRadius: BorderRadius.circular(10),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.insert_drive_file_outlined, color: _onlineViolet, size: 28),
                        const SizedBox(width: 8),
                        Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(payload['file_name']?.toString() ?? 'Файл', maxLines: 2, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text('${_formatAttachmentSize(payload['size_bytes'])} · Нажми, чтобы скачать',
                            style: const TextStyle(color: _onlineMuted, fontSize: 10)),
                        ])),
                        const SizedBox(width: 5),
                        const Icon(Icons.download_rounded, color: _onlineViolet, size: 20),
                      ]),
                    ),
                  )
                else if (!isGift) _buildMessageText(item['content']?.toString() ?? ''),
                if (isGift) Text('Коллекционный предмет #${payload['serial_number']} · получатель @${payload['receiver']}', style: const TextStyle(color: _onlineMuted, fontSize: 10)),
                if (mine) Align(alignment: Alignment.centerRight, child: Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (item['edited'] == true) const Text('изменено  ', style: TextStyle(color: _onlineMuted, fontSize: 9)),
                    Icon((item['read_by'] as List? ?? []).isNotEmpty ? Icons.done_all_rounded : Icons.done_rounded,
                      size: 14, color: (item['read_by'] as List? ?? []).isNotEmpty ? const Color(0xFF75D6FF) : _onlineMuted),
                  ]),
                )),
                if (reactionValues.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 5), child: Text(reactionValues.join(' '), style: const TextStyle(fontSize: 13))),
                if (widget.isChannel && type == 'text' && item['deleted'] != true)
                  Align(alignment: Alignment.centerRight, child: TextButton.icon(
                    onPressed: () => _showChannelComments(item),
                    icon: const Icon(Icons.mode_comment_outlined, size: 15),
                    label: const Text('Комментарии', style: TextStyle(fontSize: 11)),
                  )),
              ]))));
        }),
      ])),
      if (error != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text(error!, style: const TextStyle(color: Colors.orangeAccent, fontSize: 11))),
      if (_mentionSuggestions.isNotEmpty)
        Container(
          constraints: const BoxConstraints(maxHeight: 220),
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 6),
          decoration: BoxDecoration(color: _onlinePanel, borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _onlineViolet.withValues(alpha: .25))),
          child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: _mentionSuggestions.map((member) =>
            ListTile(dense: true, leading: ProfileAvatar(
              username: member['username']?.toString() ?? '',
              avatarUrl: member['avatar_url']?.toString(),
              avatarId: member['avatar_id']?.toString(),
              fallbackText: member['display_name']?.toString() ?? member['username']?.toString() ?? '?',
              radius: 16,
            ),
              title: Text(member['display_name']?.toString() ?? member['username']?.toString() ?? 'Пользователь'),
              subtitle: Text('@${member['username'] ?? ''}'),
              onTap: () => _insertMention(member),
            )).toList()),
        ),
      if (replyToId != null) Material(color: _onlineViolet.withValues(alpha: .13), child: ListTile(
        dense: true, title: const Text('Ответ на сообщение', style: TextStyle(fontSize: 11, color: _onlineViolet)),
        subtitle: Text(replyPreview ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: IconButton(onPressed: () { setState(() { replyToId = null; replyPreview = null; }); _scheduleDraftSave(); }, icon: const Icon(Icons.close, size: 18)),
      )),
      SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(8, 5, 8, 8), child: Row(children: [
        IconButton(tooltip: _recordingVoice ? 'Остановить и отправить запись' : 'Записать голосовое сообщение',
          onPressed: busy ? null : _toggleVoiceRecording,
          icon: Icon(_recordingVoice ? Icons.stop_circle_rounded : Icons.mic_none_rounded,
            color: _recordingVoice ? Colors.red : _onlineViolet)),
        IconButton(tooltip: 'Прикрепить файл', onPressed: busy ? null : _sendAttachment,
          icon: const Icon(Icons.attach_file_rounded, color: _onlineViolet)),
        IconButton(tooltip: 'Эмодзи', onPressed: _sendEmoji, icon: const Icon(Icons.emoji_emotions_outlined, color: _onlineViolet)),
        IconButton(tooltip: 'Стикеры', onPressed: _sendSticker, icon: const Icon(Icons.sticky_note_2_outlined, color: _onlineViolet)),
        IconButton(onPressed: _sendGift, icon: const Icon(Icons.card_giftcard_rounded, color: Color(0xFFFFD166))),
        Expanded(child: TextField(controller: input, minLines: 1, maxLines: 4, decoration: const InputDecoration(hintText: 'Сообщение', filled: true, fillColor: _onlinePanel, border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(22)), borderSide: BorderSide.none)))),
        IconButton(tooltip: 'Запланировать сообщение', onPressed: busy ? null : _scheduleCurrentMessage, icon: const Icon(Icons.schedule_send_rounded, color: _onlineViolet)),
        PopupMenuButton<String>(tooltip: 'Дополнительно', onSelected: (value) { if (value == 'scheduled') _showScheduledMessages(); }, itemBuilder: (_) => const [PopupMenuItem(value: 'scheduled', child: Text('Запланированные сообщения'))], icon: const Icon(Icons.more_vert_rounded)),
        const SizedBox(width: 2), IconButton.filled(onPressed: busy ? null : _send, style: IconButton.styleFrom(backgroundColor: _onlineViolet), icon: const Icon(Icons.send_rounded)),
      ]))),
    ]),
  );
}


class PlyrgramStickerPreview extends StatelessWidget {
  final Map<String, dynamic> item;
  const PlyrgramStickerPreview({super.key, required this.item});
  @override
  Widget build(BuildContext context) {
    final type = item['content_type']?.toString() ?? '';
    if (type == 'video/webm') return const Center(child: Icon(Icons.play_circle_outline_rounded, size: 34, color: Colors.white70));
    if (type == 'application/x-tgsticker') return const Center(child: Icon(Icons.animation_rounded, size: 34, color: Colors.white70));
    return PlyrgramRemoteSticker(itemId: item['id'].toString(), contentType: type, size: 60, preview: true);
  }
}

class PlyrgramRemoteSticker extends StatefulWidget {
  final String itemId;
  final String contentType;
  final double size;
  final bool preview;
  const PlyrgramRemoteSticker({super.key, required this.itemId, required this.contentType, this.size = 132, this.preview = false});
  @override
  State<PlyrgramRemoteSticker> createState() => _PlyrgramRemoteStickerState();
}

class _PlyrgramRemoteStickerState extends State<PlyrgramRemoteSticker> {
  Uint8List? _bytes;
  VideoPlayerController? _video;
  bool _failed = false;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      if (widget.preview && widget.contentType == 'video/webm') return;
      final bytes = await PlyrgramApi.downloadStickerItem(widget.itemId);
      if (!mounted) return;
      if (widget.contentType == 'video/webm') {
        final directory = await getTemporaryDirectory();
        final file = File('${directory.path}/plyrgram_sticker_${widget.itemId}.webm');
        if (!await file.exists() || await file.length() != bytes.length) {
          await file.writeAsBytes(bytes, flush: true);
        }
        final controller = VideoPlayerController.file(file);
        await controller.initialize();
        await controller.setLooping(true);
        await controller.setVolume(0);
        await controller.play();
        if (!mounted) { await controller.dispose(); return; }
        setState(() { _bytes = bytes; _video = controller; });
      } else {
        setState(() => _bytes = bytes);
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() { _video?.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    if (widget.preview && widget.contentType == 'video/webm') return SizedBox(width: widget.size, height: widget.size,
      child: const Center(child: Icon(Icons.play_circle_outline_rounded, size: 30, color: Colors.white70)));
    if (_failed) return SizedBox(width: widget.size, height: widget.size,
      child: const Center(child: Icon(Icons.broken_image_outlined, color: _onlineMuted)));
    if (_bytes == null) return SizedBox(width: widget.size, height: widget.size,
      child: const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))));
    if (widget.contentType == 'application/x-tgsticker') {
      return SizedBox(width: widget.size, height: widget.size,
        child: Lottie.memory(_bytes!, decoder: LottieComposition.decodeGZip,
          animate: !widget.preview, repeat: !widget.preview, fit: BoxFit.contain));
    }
    if (widget.contentType == 'video/webm' && _video != null) {
      return SizedBox(width: widget.size, height: widget.size,
        child: FittedBox(fit: BoxFit.contain, child: SizedBox(
          width: _video!.value.size.width, height: _video!.value.size.height,
          child: VideoPlayer(_video!),
        )));
    }
    return Image.memory(_bytes!, width: widget.size, height: widget.size, fit: BoxFit.contain);
  }
}
