part of '../online_hub_page.dart';

class _OnlineDashboard extends StatefulWidget {
  final String username;
  final Map<String, dynamic> profile;
  const _OnlineDashboard({required this.username, required this.profile});

  @override
  State<_OnlineDashboard> createState() => _OnlineDashboardState();
}

class _OnlineDashboardState extends State<_OnlineDashboard> with WidgetsBindingObserver {
  List<dynamic> chats = [];
  List<dynamic> collectibles = [];
  List<dynamic> stories = [];
  Map<String, dynamic>? featuredGift;
  int stars = 0;
  bool loading = true;
  String? error;
  String selectedChatFolder = 'Все';
  String? avatarId;
  Uint8List? uploadedAvatarBytes;
  late String displayName;
  late String bio;
  Timer? _chatRefreshTimer;
  bool _refreshInProgress = false;
  bool _hasLoadedChats = false;
  final Map<int, int> _previousUnread = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _chatRefreshTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _refresh();
      }
    });
    avatarId = widget.profile['avatar_id']?.toString();
    displayName = widget.profile['display_name']?.toString() ?? widget.username;
    bio = widget.profile['bio']?.toString() ?? '';
    _syncLocalAvatar();
    if (widget.profile['avatar_url'] != null) _loadUploadedAvatar();
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _chatRefreshTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _loadUploadedAvatar() async {
    try {
      final bytes = await PlyrgramApi.downloadProfileAvatar(widget.username);
      if (mounted) setState(() => uploadedAvatarBytes = bytes);
    } catch (_) {
      // A missing or private avatar falls back to the selected built-in avatar.
    }
  }

  Future<void> _uploadProfileAvatar() async {
    final files = await FilePicker.pickFiles(
      type: FileType.image, allowMultiple: false, withData: true,
    );
    if (files.isEmpty) return;
    final file = files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) { _snack('Не удалось прочитать изображение'); return; }
    if (bytes.length > 5 * 1024 * 1024) { _snack('Максимальный размер аватара — 5 МБ'); return; }
    try {
      await PlyrgramApi.uploadProfileAvatar(bytes, file.name);
      if (mounted) setState(() {
        uploadedAvatarBytes = bytes;
        avatarId = null;
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('plyrgram_profile_avatar');
      if (mounted) _snack('Фотография профиля загружена');
    } catch (e) { _snack(e.toString()); }
  }

  Future<void> _syncLocalAvatar() async {
    final id = avatarId;
    if (id == null || !RegExp(r'^avatar_(?:0[1-9]|1[0-9]|20)$').hasMatch(id)) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('plyrgram_profile_avatar', 'assets/plyrgram/avatars/$id.png');
  }

  Future<void> _refresh() async {
    if (_refreshInProgress) return;
    _refreshInProgress = true;
    try {
      final results = await Future.wait([
        PlyrgramApi.request('/chats?folder=${Uri.encodeQueryComponent(selectedChatFolder)}'),
        PlyrgramApi.request('/wallet'), PlyrgramApi.request('/me/collection'),
        PlyrgramApi.request('/stories'), PlyrgramApi.request('/me/featured-gift'),
      ]);
      if (!mounted) return;
      final freshChats = (results[0]['chats'] as List<dynamic>);
      final prefs = await SharedPreferences.getInstance();
      final personalEnabled = prefs.getBool('plyrgram_notify_personal') ?? true;
      final groupsEnabled = prefs.getBool('plyrgram_notify_groups') ?? true;
      final previewsEnabled = prefs.getBool('plyrgram_notify_previews') ?? true;
      final soundEnabled = prefs.getBool('plyrgram_notify_sound') ?? true;
      String? incomingTitle;
      for (final raw in freshChats) {
        if (raw is! Map) continue;
        final item = raw.cast<String, dynamic>();
        final id = item['id'];
        if (id is! int) continue;
        final unread = (item['unread_count'] as num?)?.toInt() ?? 0;
        final previous = _previousUnread[id];
        if (_hasLoadedChats && previous != null && unread > previous && incomingTitle == null) {
          final isGroupOrChannel = item['is_group'] == true || item['is_channel'] == true;
          if ((isGroupOrChannel && groupsEnabled) || (!isGroupOrChannel && personalEnabled)) {
            incomingTitle = item['title']?.toString() ?? 'Новый чат';
          }
        }
        _previousUnread[id] = unread;
      }
      _hasLoadedChats = true;
      setState(() {
        chats = freshChats;
        stars = results[1]['test_stars'] as int;
        collectibles = results[2]['collectibles'] as List<dynamic>;
        stories = results[3]['stories'] as List<dynamic>;
        featuredGift = results[4]['featured'] is Map
            ? Map<String, dynamic>.from(results[4]['featured'] as Map)
            : null;
        error = null;
      });
      if (incomingTitle != null && mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(previewsEnabled ? 'Новое сообщение: $incomingTitle' : 'Новое сообщение'),
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
        ));
        if (soundEnabled) SystemSound.play(SystemSoundType.alert);
      }
    } catch (e) { if (mounted) setState(() => error = e.toString()); }
    finally {
      _refreshInProgress = false;
      if (mounted) setState(() => loading = false);
    }
  }




  Color _collectibleColor(String? rarity) => switch (rarity) {
    'rare' => const Color(0xFF45A9E8),
    'epic' => const Color(0xFFB36BFF),
    'legendary' => const Color(0xFFFFB84D),
    _ => const Color(0xFF8C96A8),
  };

  Widget _featuredGiftCard() {
    final gift = featuredGift!;
    final rarityColor = _collectibleColor(gift['rarity']?.toString());
    return Card(
      color: _onlinePanel,
      clipBehavior: Clip.antiAlias,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [const Color(0xFF1E514D), rarityColor.withValues(alpha: .22)],
            begin: Alignment.topLeft, end: Alignment.bottomRight),
        ),
        child: Row(children: [
          Container(
            width: 82, height: 82,
            decoration: BoxDecoration(
              color: rarityColor.withValues(alpha: .2), borderRadius: BorderRadius.circular(20),
              border: Border.all(color: rarityColor.withValues(alpha: .75)),
            ),
            alignment: Alignment.center,
            child: PlyrGiftArt(
              emoji: (gift['emoji'] ?? '🎁').toString(),
              assetPath: giftArtworkAssets[gift['gift_id']?.toString()],
              size: 68,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('ПОДАРОК В ПРОФИЛЕ', style: TextStyle(color: Colors.white70, fontSize: 10, letterSpacing: 1.1, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text((gift['name'] ?? 'Коллекционный подарок').toString(),
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
            Text('${gift['rarity'] ?? 'common'} · #${gift['serial_number'] ?? '—'}',
              style: TextStyle(color: rarityColor, fontWeight: FontWeight.w700, fontSize: 12)),
          ])),
        ]),
      ),
    );
  }

  Widget _giftCollectionPreview(BuildContext context) {
    final width = (MediaQuery.of(context).size.width - 58) / 3;
    return Card(
      color: _onlinePanel,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(child: Text('Подарки', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            Text('${collectibles.length}', style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 7, runSpacing: 7, children: [
            for (final raw in collectibles.take(9))
              Builder(builder: (context) {
                final item = Map<String, dynamic>.from(raw as Map);
                final color = _collectibleColor(item['rarity']?.toString());
                return InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () async {
                    await Navigator.push(context, MaterialPageRoute(
                      builder: (_) => _CollectibleDetailPage(
                        item: item,
                        isFeatured: featuredGift?['id']?.toString() == item['id']?.toString(),
                      ),
                    ));
                    if (mounted) _refresh();
                  },
                  child: Container(
                    width: width, height: width,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      gradient: LinearGradient(colors: [color.withValues(alpha: .85), const Color(0xFF20232D)],
                        begin: Alignment.topLeft, end: Alignment.bottomRight),
                      border: Border.all(color: color.withValues(alpha: .7)),
                    ),
                    child: Stack(children: [
                      Center(child: PlyrGiftArt(
                        emoji: (item['emoji'] ?? '🎁').toString(),
                        assetPath: giftArtworkAssets[item['gift_id']?.toString()],
                        size: 58,
                      )),
                      Positioned(right: 5, top: 5, child: Text('#${item['serial_number'] ?? ''}',
                        style: const TextStyle(fontSize: 9, color: Colors.white, fontWeight: FontWeight.w800))),
                      Positioned(left: 5, right: 5, bottom: 5, child: Text((item['name'] ?? '').toString(),
                        maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 9, color: Colors.white, fontWeight: FontWeight.w700))),
                    ]),
                  ),
                );
              }),
          ]),
        ]),
      ),
    );
  }

  Future<void> _createOnlineStory() async {
    final mode = await showModalBottomSheet<String>(context: context,
      backgroundColor: _onlinePanel,
      builder: (c) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.text_fields, color: _onlineViolet),
          title: const Text('Текстовая история'), onTap: () => Navigator.pop(c, 'text')),
        ListTile(leading: const Icon(Icons.photo_library_outlined, color: _onlineViolet),
          title: const Text('Фото или видео'), onTap: () => Navigator.pop(c, 'media')),
      ])),
    );
    if (mode == null) return;

    final controller = TextEditingController();
    final caption = await showDialog<String>(context: context, builder: (c) => AlertDialog(
      title: Text(mode == 'media' ? 'Подпись к истории' : 'Новая история'),
      content: TextField(controller: controller, autofocus: true, maxLength: 500, maxLines: 3,
        decoration: const InputDecoration(hintText: 'Что нового?')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, controller.text.trim()),
          child: Text(mode == 'media' ? 'Продолжить' : 'Опубликовать')),
      ],
    ));
    controller.dispose();
    if (caption == null) return;
    final visibility = await showModalBottomSheet<String>(context: context,
      backgroundColor: _onlinePanel,
      builder: (c) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const ListTile(title: Text('Кто увидит историю?', style: TextStyle(fontWeight: FontWeight.w800))),
        ListTile(leading: const Icon(Icons.public, color: _onlineViolet),
          title: const Text('Все пользователи'),
          onTap: () => Navigator.pop(c, 'everyone')),
        ListTile(leading: const Icon(Icons.lock_outline, color: _onlineViolet),
          title: const Text('Только я'),
          onTap: () => Navigator.pop(c, 'only_me')),
      ])),
    );
    if (visibility == null) return;

    try {
      if (mode == 'text') {
        if (caption.isEmpty) { _snack('Добавь текст истории'); return; }
        await PlyrgramApi.request('/stories', method: 'POST', body: {
          'caption': caption, 'background_index': DateTime.now().second % 8,
          'visibility': visibility,
        });
      } else {
        final file = await FilePicker.pickFile(type: FileType.custom,
          allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp', 'mp4']);
        if (file == null) return;
        final size = await file.length();
        if (size == null || size == 0) { _snack('Не удалось прочитать файл'); return; }
        final isVideo = file.name.toLowerCase().endsWith('.mp4');
        final limit = isVideo ? 50 * 1024 * 1024 : 15 * 1024 * 1024;
        if (size > limit) { _snack(isVideo ? 'Видео должно быть не больше 50 МБ' : 'Фото должно быть не больше 15 МБ'); return; }
        final bytes = await file.readAsBytes();
        await PlyrgramApi.uploadStoryMedia(bytes, file.name, caption: caption,
          backgroundIndex: DateTime.now().second % 8, visibility: visibility);
      }
      await _refresh();
      _snack('История опубликована на 24 часа');
    } catch (e) { _snack(e.toString()); }
  }


  // ignore: unused_element
  Future<void> _showStoryViewers(String storyId) async {
    try {
      final data = await PlyrgramApi.request('/stories/$storyId/views');
      if (!mounted) return;
      final viewers = (data['views'] as List).cast<Map<String, dynamic>>();
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: _onlinePanel,
        builder: (c) => SafeArea(child: SizedBox(
          height: MediaQuery.of(context).size.height * .55,
          child: Column(children: [
            Padding(padding: const EdgeInsets.all(16), child: Text(
              'Просмотры · ${data['count'] ?? viewers.length}',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18))),
            Expanded(child: viewers.isEmpty
              ? const Center(child: Text('Пока никто не посмотрел'))
              : ListView(children: viewers.map((viewer) => ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                  title: Text(viewer['display_name']?.toString() ?? viewer['username'].toString()),
                  subtitle: Text('@${viewer['username']}'),
                )).toList())),
          ]),
        )),
      );
    } catch (e) { _snack(e.toString()); }
  }

  Future<void> _openOnlineStory(Map<String, dynamic> story) async {
    final id = story['id']?.toString() ?? '';
    if (id.isEmpty) return;
    try {
      if (story['is_mine'] != true) {
        await PlyrgramApi.request('/stories/$id/view', method: 'POST');
      }
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => OnlineStoryViewerPage(story: story)));
      await _refresh();
    } catch (e) { _snack(e.toString()); }
  }

  Future<void> _showStoryArchive() async {
    try {
      final result = await PlyrgramApi.request('/stories/archive');
      final archived = (result['stories'] as List).cast<Map<String, dynamic>>();
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context, isScrollControlled: true, backgroundColor: _onlinePanel,
        builder: (sheetContext) => SafeArea(child: SizedBox(
          height: MediaQuery.of(context).size.height * .68,
          child: Column(children: [
            const Padding(padding: EdgeInsets.all(16), child: Text('Архив историй',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18))),
            Expanded(child: archived.isEmpty
              ? const Center(child: Text('Архив пока пуст'))
              : ListView.builder(itemCount: archived.length, itemBuilder: (_, index) {
                  final story = archived[index];
                  final created = DateTime.tryParse(story['created_at']?.toString() ?? '')?.toLocal();
                  final date = created == null ? '' : '${created.day.toString().padLeft(2, '0')}.${created.month.toString().padLeft(2, '0')}.${created.year}';
                  return ListTile(
                    leading: CircleAvatar(backgroundColor: _onlineViolet.withValues(alpha: .14),
                      child: Icon(story['has_media'] == true ? Icons.photo_outlined : Icons.history,
                        color: _onlineViolet)),
                    title: Text(story['caption']?.toString().isNotEmpty == true
                      ? story['caption'].toString() : 'История без подписи', maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('$date · Просмотров: ${story['views_count'] ?? 0}'),
                    trailing: story['has_media'] == true ? const Icon(Icons.attachment) : null,
                    onTap: () => Navigator.push(sheetContext, MaterialPageRoute(
                      builder: (_) => OnlineStoryViewerPage(story: {
                        ...story,
                        'is_mine': true,
                        'username': widget.username,
                        'display_name': displayName,
                        'reaction_counts': <String, int>{},
                        'my_reaction': null,
                      }),
                    )),
                  );
                })),
          ]),
        )),
      );
    } catch (e) { _snack(e.toString()); }
  }

  Widget _onlineStoriesStrip() => SizedBox(
    height: 100,
    child: ListView(
      scrollDirection: Axis.horizontal,
      children: [
        SizedBox(width: 72, child: InkWell(onTap: _createOnlineStory, child: Column(children: [
          Container(width: 54, height: 54, decoration: BoxDecoration(
            shape: BoxShape.circle, border: Border.all(color: _onlineViolet, width: 2),
          ), child: const Icon(Icons.add_rounded, color: _onlineViolet, size: 30)),
          const SizedBox(height: 4), const Text('Моя история', maxLines: 1,
            overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10)),
        ]))),
        ...stories.whereType<Map>().map((raw) {
          final story = Map<String, dynamic>.from(raw);
          final name = story['display_name']?.toString() ?? 'Пользователь';
          final viewed = story['is_viewed'] == true;
          return SizedBox(width: 70, child: InkWell(
            onTap: () => _openOnlineStory(story),
            child: Column(children: [
              Container(padding: const EdgeInsets.all(3), decoration: BoxDecoration(
                shape: BoxShape.circle, border: Border.all(
                  color: viewed ? _onlineMuted : _onlineViolet, width: 2)),
                child: CircleAvatar(radius: 23, backgroundColor: _onlineViolet.withValues(alpha: .18),
                  child: Text(name.isEmpty ? '?' : name[0].toUpperCase()))),
              const SizedBox(height: 4), Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10)),
            ]),
          ));
        }),
      ],
    ),
  );

  Future<void> _setChatPreference(
    Map<String, dynamic> item, {
    bool? pinned,
    bool? muted,
    bool? archived,
    String? folderName,
  }) async {
    final body = <String, dynamic>{};
    if (pinned != null) body['is_pinned'] = pinned;
    if (muted != null) body['is_muted'] = muted;
    if (archived != null) body['is_archived'] = archived;
    if (folderName != null) body['folder_name'] = folderName;
    try {
      await PlyrgramApi.request('/chats/${item['id']}/settings', method: 'PATCH', body: body);
      await _refresh();
    } catch (e) { _snack(e.toString()); }
  }

  Future<void> _putChatInFolder(Map<String, dynamic> item) async {
    final controller = TextEditingController(text: item['folder_name']?.toString() ?? '');
    final folder = await showDialog<String>(context: context, builder: (c) => AlertDialog(
      title: const Text('Папка чата'),
      content: TextField(controller: controller, autofocus: true, maxLength: 32,
        decoration: const InputDecoration(hintText: 'Например: Работа, Друзья')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, controller.text.trim()),
          child: const Text('Сохранить')),
      ],
    ));
    controller.dispose();
    if (folder == null) return;
    await _setChatPreference(item, folderName: folder);
  }

  Widget _chatFolderFilters() {
    const folders = ['Все', 'Личные', 'Группы', 'Каналы', 'Закреплённые', 'Архив'];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: folders.map((folder) => Padding(
        padding: const EdgeInsets.only(right: 7),
        child: ChoiceChip(
          label: Text(folder),
          selected: selectedChatFolder == folder,
          onSelected: (_) async {
            setState(() { selectedChatFolder = folder; loading = true; });
            await _refresh();
          },
        ),
      )).toList()),
    );
  }


  Future<void> _manageSessions() async {
    try {
      final result = await PlyrgramApi.request('/me/sessions');
      final sessions = (result['sessions'] as List).cast<Map<String, dynamic>>();
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: _onlinePanel,
        builder: (sheetContext) => StatefulBuilder(
          builder: (sheetContext, refreshSheet) => SafeArea(
            child: SizedBox(
              height: MediaQuery.of(context).size.height * .62,
              child: Column(children: [
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Устройства и сеансы', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: Text('Здесь показаны устройства, где выполнен вход в твой аккаунт.',
                    style: TextStyle(color: _onlineMuted, fontSize: 12)),
                ),
                Expanded(child: sessions.isEmpty
                  ? const Center(child: Text('Активных сеансов нет'))
                  : ListView.builder(
                      itemCount: sessions.length,
                      itemBuilder: (_, index) {
                        final session = sessions[index];
                        final current = session['is_current'] == true;
                        final created = DateTime.tryParse(session['created_at']?.toString() ?? '')?.toLocal();
                        final createdLabel = created == null
                          ? 'Дата неизвестна'
                          : '${created.day.toString().padLeft(2, '0')}.${created.month.toString().padLeft(2, '0')}.${created.year} ${created.hour.toString().padLeft(2, '0')}:${created.minute.toString().padLeft(2, '0')}';
                        return ListTile(
                          leading: Icon(current ? Icons.phone_iphone : Icons.devices_other,
                            color: current ? _onlineViolet : _onlineMuted),
                          title: Text(session['device_name']?.toString() ?? 'Устройство'),
                          subtitle: Text(current ? 'Это устройство · $createdLabel' : createdLabel),
                          trailing: current ? const Chip(label: Text('Текущий')) : IconButton(
                            tooltip: 'Завершить сеанс',
                            icon: const Icon(Icons.logout_rounded, color: Colors.redAccent),
                            onPressed: () async {
                              try {
                                await PlyrgramApi.request('/me/sessions/${session['id']}', method: 'DELETE');
                                refreshSheet(() => sessions.removeAt(index));
                                if (mounted) _snack('Сеанс завершён');
                              } catch (e) {
                                if (mounted) _snack(e.toString());
                              }
                            },
                          ),
                        );
                      },
                    )),
              ]),
            ),
          ),
        ),
      );
    } catch (e) { _snack(e.toString()); }
  }

  Future<void> _editOnlineProfile() async {
    final name = TextEditingController(text: displayName);
    final bioController = TextEditingController(text: bio);
    final data = await showDialog<Map<String, String>>(context: context, builder: (c) => AlertDialog(
      title: const Text('Профиль PlyrGram'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: name, maxLength: 64,
          decoration: const InputDecoration(labelText: 'Имя')),
        TextField(controller: bioController, maxLength: 160, maxLines: 3,
          decoration: const InputDecoration(labelText: 'О себе')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
        TextButton(onPressed: () => Navigator.pop(c, {'__upload_avatar': '1'}),
          child: const Text('Загрузить фото')),
        FilledButton(onPressed: () => Navigator.pop(c, {
          'display_name': name.text.trim(), 'bio': bioController.text.trim(),
        }), child: const Text('Сохранить')),
      ],
    ));
    name.dispose(); bioController.dispose();
    if (data == null) return;
    if (data['__upload_avatar'] == '1') { await _uploadProfileAvatar(); return; }
    if (data['display_name']!.isEmpty) { _snack('Имя не может быть пустым'); return; }
    try {
      final saved = await PlyrgramApi.request('/me', method: 'PATCH', body: {
        ...data, 'avatar_id': avatarId,
      });
      if (mounted) setState(() {
        displayName = saved['display_name']?.toString() ?? data['display_name']!;
        bio = saved['bio']?.toString() ?? data['bio']!;
        error = null;
      });
      await _syncLocalAvatar();
      if (mounted) _snack('Профиль сохранён на сервере');
    } catch (e) { _snack(e.toString()); }
  }

  Future<void> _chooseProfileAvatar() async {
    final avatars = List.generate(20, (index) =>
      'avatar_${(index + 1).toString().padLeft(2, '0')}');
    final selected = await showModalBottomSheet<String>(
      context: context, backgroundColor: _onlinePanel, isScrollControlled: true,
      builder: (sheetContext) => SafeArea(child: SizedBox(
        height: MediaQuery.of(context).size.height * .58,
        child: GridView.builder(
          padding: const EdgeInsets.all(14),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 4, crossAxisSpacing: 10, mainAxisSpacing: 10,
          ),
          itemCount: avatars.length,
          itemBuilder: (_, index) => InkWell(
            borderRadius: BorderRadius.circular(40),
            onTap: () => Navigator.pop(sheetContext, avatars[index]),
            child: CircleAvatar(
              backgroundImage: AssetImage('assets/plyrgram/avatars/${avatars[index]}.png'),
            ),
          ),
        ),
      )),
    );
    if (selected == null) return;
    try {
      final saved = await PlyrgramApi.request('/me', method: 'PATCH', body: {
        'display_name': displayName, 'bio': bio, 'avatar_id': selected,
      });
      if (mounted) setState(() {
        avatarId = saved['avatar_id']?.toString();
        uploadedAvatarBytes = null;
        error = null;
      });
      await _syncLocalAvatar();
    } catch (e) { _snack(e.toString()); }
  }


  Future<void> _searchMessages() async {
    final controller = TextEditingController();
    final query = await showDialog<String>(context: context, builder: (c) => AlertDialog(
      title: const Text('Поиск по сообщениям'),
      content: TextField(controller: controller, autofocus: true, minLines: 1, maxLines: 3,
        decoration: const InputDecoration(hintText: 'Введи слово или фразу')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, controller.text.trim()),
          child: const Text('Найти')),
      ],
    ));
    controller.dispose();
    if (query == null || query.length < 2) return;
    try {
      final data = await PlyrgramApi.request('/search/messages?q=${Uri.encodeQueryComponent(query)}');
      final results = (data['messages'] as List).cast<Map<String, dynamic>>();
      if (!mounted) return;
      if (results.isEmpty) { _snack('Сообщения не найдены'); return; }
      await showModalBottomSheet<void>(
        context: context, isScrollControlled: true, backgroundColor: _onlinePanel,
        builder: (sheetContext) => SafeArea(child: SizedBox(
          height: MediaQuery.of(context).size.height * .68,
          child: Column(children: [
            Padding(padding: const EdgeInsets.all(16), child: Text('Результаты · ${results.length}',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18))),
            Expanded(child: ListView.builder(
              itemCount: results.length,
              itemBuilder: (_, index) {
                final row = results[index];
                final message = row['message'] as Map<String, dynamic>;
                return ListTile(
                  leading: CircleAvatar(child: Icon(row['is_channel'] == true ? Icons.campaign_outlined
                    : row['is_group'] == true ? Icons.groups_outlined : Icons.person_outline)),
                  title: Text(row['chat_title']?.toString() ?? 'Чат', maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(message['content']?.toString() ?? '', maxLines: 2, overflow: TextOverflow.ellipsis),
                  onTap: () async {
                    Navigator.pop(sheetContext);
                    await _openChatItem({
                      'id': row['chat_id'], 'title': row['chat_title'],
                      'peer_username': row['peer_username'],
                      'is_group': row['is_group'], 'is_channel': row['is_channel'],
                    });
                  },
                );
              },
            )),
          ]),
        )),
      );
    } catch (e) { _snack(e.toString()); }
  }

  Future<void> _findUser() async {
    final controller = TextEditingController();
    await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('Найти пользователя'),
      content: TextField(controller: controller, autofocus: true, decoration: const InputDecoration(hintText: 'Имя пользователя')),
      actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Отмена')),
        FilledButton(onPressed: () async {
          try {
            final result = await PlyrgramApi.request('/users/search?q=${Uri.encodeQueryComponent(controller.text.trim())}');
            if (!mounted) return;
            Navigator.pop(dialogContext);
            final users = (result['users'] as List).cast<Map<String, dynamic>>();
            if (users.isEmpty) { _snack('Пользователь не найден'); return; }
            if (users.length == 1) { await _openUser(users.first); return; }
            if (!mounted) return;
            await showModalBottomSheet<void>(context: context, builder: (_) => ListView(
              shrinkWrap: true, children: users.map((u) => ListTile(
                leading: const CircleAvatar(child: Icon(Icons.person)),
                title: Text(u['display_name'].toString()), subtitle: Text('@${u['username']}'),
                onTap: () { Navigator.pop(context); _openUser(u); },
              )).toList()));
          } catch (e) { if (mounted) _snack(e.toString()); }
        }, child: const Text('Поиск'))],
    ));
    controller.dispose();
  }

  Future<void> _createGroup() async {
    final title = TextEditingController();
    final members = TextEditingController();
    final data = await showDialog<Map<String, String>>(context: context, builder: (c) => AlertDialog(
      title: const Text('Новая группа'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: title, decoration: const InputDecoration(labelText: 'Название группы')),
        TextField(controller: members, decoration: const InputDecoration(labelText: 'Участники через запятую', hintText: 'alex, mia')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, {'title': title.text.trim(), 'members': members.text.trim()}), child: const Text('Создать'))],
    ));
    title.dispose(); members.dispose();
    if (data == null) return;
    try {
      final names = data['members']!.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      final result = await PlyrgramApi.request('/chats/group', method: 'POST', body: {'title': data['title'], 'usernames': names});
      await _refresh();
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => OnlineChatPage(
        chatId: result['id'] as int, title: result['title'].toString(), peerUsername: null,
        isGroup: true, onWalletChanged: _refresh)));
      _refresh();
    } catch (e) { if (mounted) _snack(e.toString()); }
  }




  // ignore: unused_element
  Future<void> _openMarketplace() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const MarketplacePage()));
    _refresh();
  }

  // ignore: unused_element
  Future<void> _openSavedMessages() async {
    try {
      final result = await PlyrgramApi.request('/chats/saved', method: 'POST');
      await _refresh();
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => OnlineChatPage(
        chatId: result['id'] as int,
        title: 'Избранное',
        peerUsername: null,
        onWalletChanged: _refresh,
      )));
      _refresh();
    } catch (e) { _snack(e.toString()); }
  }

  Future<void> _createChannel() async {
    final title = TextEditingController();
    final username = TextEditingController();
    final description = TextEditingController();
    final data = await showDialog<Map<String, String>>(context: context, builder: (c) => AlertDialog(
      title: const Text('Создать канал'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: title, decoration: const InputDecoration(labelText: 'Название')),
        TextField(controller: username, autocorrect: false, decoration: const InputDecoration(labelText: 'Адрес канала', prefixText: '@')),
        TextField(controller: description, maxLength: 240, maxLines: 3, decoration: const InputDecoration(labelText: 'Описание')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, {
          'title': title.text.trim(), 'username': username.text.trim(),
          'description': description.text.trim(),
        }), child: const Text('Создать')),
      ],
    ));
    title.dispose(); username.dispose(); description.dispose();
    if (data == null) return;
    try {
      final result = await PlyrgramApi.request('/channels', method: 'POST', body: {
        ...data, 'is_public': true,
      });
      await _refresh();
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => OnlineChatPage(
        chatId: result['id'] as int, title: result['title'].toString(), peerUsername: null,
        isGroup: true, isChannel: true, onWalletChanged: _refresh)));
      _refresh();
    } catch (e) { _snack(e.toString()); }
  }

  Future<void> _searchChannels() async {
    final query = TextEditingController();
    await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('Найти канал'),
      content: TextField(controller: query, autofocus: true, decoration: const InputDecoration(hintText: 'Название или @адрес')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Отмена')),
        FilledButton(onPressed: () async {
          final q = query.text.trim().replaceFirst(RegExp(r'^@'), '');
          if (q.length < 2) { _snack('Введи минимум 2 символа'); return; }
          try {
            final result = await PlyrgramApi.request('/channels/search?q=${Uri.encodeQueryComponent(q)}');
            if (!mounted) return;
            Navigator.pop(dialogContext);
            final channels = (result['channels'] as List).cast<Map<String, dynamic>>();
            if (channels.isEmpty) { _snack('Каналы не найдены'); return; }
            await showModalBottomSheet<void>(context: context, isScrollControlled: true,
              backgroundColor: _onlinePanel, builder: (sheetContext) => SafeArea(
                child: ListView(shrinkWrap: true, children: [
                  const ListTile(title: Text('Результаты поиска')),
                  ...channels.map((channel) => ListTile(
                    leading: const CircleAvatar(child: Icon(Icons.campaign_outlined)),
                    title: Text(channel['title'].toString()),
                    subtitle: Text('@${channel['username']} · подписчиков: ${channel['subscribers']}'),
                    trailing: Icon(channel['joined'] == true ? Icons.check_circle : Icons.add_circle_outline,
                      color: _onlineViolet),
                    onTap: () async {
                      Navigator.pop(sheetContext);
                      try {
                        if (channel['joined'] != true) {
                          await PlyrgramApi.request('/channels/${channel['id']}/subscribe', method: 'POST');
                        }
                        await _refresh();
                        if (!mounted) return;
                        await Navigator.push(context, MaterialPageRoute(builder: (_) => OnlineChatPage(
                          chatId: channel['id'] as int, title: channel['title'].toString(),
                          peerUsername: null, isGroup: true, isChannel: true,
                          onWalletChanged: _refresh)));
                        _refresh();
                      } catch (e) { _snack(e.toString()); }
                    },
                  )),
                ]),
              ));
          } catch (e) { _snack(e.toString()); }
        }, child: const Text('Найти')),
      ],
    ));
    query.dispose();
  }

  Future<void> _openChatItem(Map<String, dynamic> item) async {
    if (item['is_saved'] == true) {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => OnlineChatPage(
        chatId: item['id'] as int, title: 'Избранное', peerUsername: null,
        onWalletChanged: _refresh)));
      _refresh();
      return;
    }
    if (item['is_group'] == true) {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => OnlineChatPage(
        chatId: item['id'] as int, title: item['title'].toString(), peerUsername: null,
        isGroup: true, isChannel: item['is_channel'] == true, onWalletChanged: _refresh)));
      _refresh();
      return;
    }
    await _openUser({'username': item['peer_username'], 'display_name': item['title']});
  }

  Future<void> _openUser(Map<String, dynamic> user) async {
    try {
      final chat = await PlyrgramApi.request('/chats/direct', method: 'POST', body: {'username': user['username']});
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => OnlineChatPage(
        chatId: chat['id'] as int, title: user['display_name'].toString(), peerUsername: user['username'].toString(),
        onWalletChanged: _refresh)));
      _refresh();
    } catch (e) { _snack(e.toString()); }
  }

  void _snack(String value) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _refresh,
    color: _onlineViolet,
    child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 28), children: [
      Card(color: _onlinePanel, child: ListTile(
        leading: CircleAvatar(
          backgroundColor: _onlineViolet,
          backgroundImage: uploadedAvatarBytes != null
              ? MemoryImage(uploadedAvatarBytes!)
              : (avatarId == null ? null : AssetImage('assets/plyrgram/avatars/$avatarId.png')),
          child: uploadedAvatarBytes == null && avatarId == null
              ? const Icon(Icons.person, color: Colors.white) : null,
        ),
        title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text('@${widget.username} · онлайн-аккаунт'),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(tooltip: 'Выбрать аватар', onPressed: _chooseProfileAvatar,
            icon: const Icon(Icons.face_retouching_natural, color: _onlineViolet)),
          IconButton(tooltip: 'Устройства и сеансы', onPressed: _manageSessions,
            icon: const Icon(Icons.devices_outlined, color: _onlineViolet)),
          IconButton(tooltip: 'Изменить профиль', onPressed: _editOnlineProfile,
            icon: const Icon(Icons.edit_outlined, color: _onlineViolet)),
          IconButton(tooltip: 'Найти пользователя', onPressed: _findUser,
            icon: const Icon(Icons.person_add_alt_1, color: _onlineViolet)),
        ]),
        onTap: _editOnlineProfile,
      )),
      if (widget.profile['is_creator'] == true)
        Card(color: _onlinePanel, child: ListTile(
          leading: const Icon(Icons.admin_panel_settings_outlined, color: _onlineViolet),
          title: const Text('Панель создателя', style: TextStyle(fontWeight: FontWeight.w800)),
          subtitle: const Text('Жалобы, блокировки и проверенные профили'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const CreatorPanelPage()));
            _refresh();
          },
        )),
      Row(children: [
        Expanded(child: _statCard('Тестовый баланс', '$stars ⭐')),
        const SizedBox(width: 10), Expanded(child: _statCard('Коллекция', '${collectibles.length} 🎁')),
      ]),
      if (featuredGift != null) ...[
        const SizedBox(height: 10),
        _featuredGiftCard(),
      ],
      if (collectibles.isNotEmpty) ...[
        const SizedBox(height: 10),
        _giftCollectionPreview(context),
      ],
      const SizedBox(height: 14),
      _onlineStoriesStrip(),
      Align(alignment: Alignment.centerRight, child: TextButton.icon(
        onPressed: _showStoryArchive,
        icon: const Icon(Icons.archive_outlined, size: 18),
        label: const Text('Архив историй'),
      )),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        const Text('Мои чаты', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 19)),
        IconButton(tooltip: 'Поиск по сообщениям', onPressed: _searchMessages,
          icon: const Icon(Icons.search_rounded, color: _onlineViolet)),
        IconButton(tooltip: 'Новый чат', onPressed: _findUser,
          icon: const Icon(Icons.add_comment_outlined, color: _onlineViolet)),
        IconButton(tooltip: 'Найти канал', onPressed: _searchChannels,
          icon: const Icon(Icons.travel_explore_outlined, color: _onlineViolet)),
        IconButton(tooltip: 'Создать канал', onPressed: _createChannel,
          icon: const Icon(Icons.campaign_outlined, color: _onlineViolet)),
        IconButton(tooltip: 'Создать группу', onPressed: _createGroup,
          icon: const Icon(Icons.group_add_outlined, color: _onlineViolet)),
      ]),
      const SizedBox(height: 7),
      _chatFolderFilters(),
      if (loading) const Center(child: Padding(padding: EdgeInsets.all(18), child: CircularProgressIndicator(color: _onlineViolet)))
      else if (chats.isEmpty) Padding(padding: const EdgeInsets.all(18), child: Text(
        selectedChatFolder == 'Все'
          ? 'Чатов пока нет. Нажми + и найди пользователя по имени.'
          : 'В этой папке пока нет чатов.',
        textAlign: TextAlign.center, style: const TextStyle(color: _onlineMuted)))
      else for (final item in chats)
        Card(color: _onlinePanel, child: ListTile(
          title: Row(children: [
            Expanded(child: Text(item['title'].toString(), maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (item['is_pinned'] == true) const Padding(padding: EdgeInsets.only(left: 5), child: Icon(Icons.push_pin, size: 14, color: _onlineViolet)),
            if (item['is_muted'] == true) const Padding(padding: EdgeInsets.only(left: 5), child: Icon(Icons.notifications_off_outlined, size: 14, color: _onlineMuted)),
            if (item['unread_count'] is num && (item['unread_count'] as num) > 0)
              Padding(padding: const EdgeInsets.only(left: 6), child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(color: _onlineViolet, borderRadius: BorderRadius.circular(20)),
                child: Text((item['unread_count'] as num) > 99 ? '99+' : '${(item['unread_count'] as num).toInt()}',
                  style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
              )),
          ]),
          subtitle: Text(item['last_message'].toString().isEmpty ? 'Начните переписку' : item['last_message'].toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
          leading: CircleAvatar(
            backgroundColor: _onlineViolet.withValues(alpha: .18),
            child: Icon(item['is_channel'] == true ? Icons.campaign_outlined
              : item['is_group'] == true ? Icons.groups_outlined : Icons.person,
              color: _onlineViolet),
          ),
          trailing: PopupMenuButton<String>(
            onSelected: (action) {
              final chat = (item as Map).cast<String, dynamic>();
              if (action == 'pin') _setChatPreference(chat, pinned: !(chat['is_pinned'] == true));
              if (action == 'mute') _setChatPreference(chat, muted: !(chat['is_muted'] == true));
              if (action == 'archive') _setChatPreference(chat, archived: !(chat['is_archived'] == true));
              if (action == 'folder') _putChatInFolder(chat);
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'pin', child: Text(item['is_pinned'] == true ? 'Открепить чат' : 'Закрепить чат')),
              PopupMenuItem(value: 'mute', child: Text(item['is_muted'] == true ? 'Включить уведомления' : 'Отключить уведомления')),
              PopupMenuItem(value: 'folder', child: const Text('Переместить в папку')),
              PopupMenuItem(value: 'archive', child: Text(item['is_archived'] == true ? 'Вернуть из архива' : 'В архив')),
            ],
          ),
          onTap: () => _openChatItem((item as Map).cast<String, dynamic>()),
        )),
      const SizedBox(height: 18),
      const Text('Моя коллекция', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 19)),
      if (collectibles.isEmpty) const Padding(padding: EdgeInsets.all(14), child: Text('Подарки, полученные в онлайн-чатах, появятся здесь.', style: TextStyle(color: _onlineMuted)))
      else ...collectibles.map((item) => Card(color: _onlinePanel, child: ListTile(
        leading: Text(item['emoji'].toString(), style: const TextStyle(fontSize: 28)),
        title: Text(item['name'].toString()),
        subtitle: Text('#${item['serial_number']} · ${item['rarity']} · серверный коллекционный предмет'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => _CollectibleDetailPage(item: item as Map<String, dynamic>)));
          _refresh();
        },
      ))),
      if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, style: const TextStyle(color: Colors.orangeAccent))),
    ]),
  );

  Widget _statCard(String title, String value) => Card(color: _onlinePanel, child: Padding(
    padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(color: _onlineMuted, fontSize: 11)),
      const SizedBox(height: 5), Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
    ])));
}
