part of '../main.dart';

class StoriesStrip extends StatefulWidget {
  const StoriesStrip({super.key});

  @override
  State<StoriesStrip> createState() => _StoriesStripState();
}

class _StoriesStripState extends State<StoriesStrip> {
  late Future<List<Map<String, dynamic>>> _stories;

  @override
  void initState() {
    super.initState();
    _stories = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final data = await PlyrgramApi.request('/stories');
    return (data['stories'] as List? ?? [])
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  Future<void> _refresh() async {
    setState(() => _stories = _load());
    await _stories;
  }

  Future<void> _createStory() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.text_fields), title: const Text('Текстовая история'),
            onTap: () => Navigator.pop(sheetContext, 'text')),
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Фото или видео'),
            onTap: () => Navigator.pop(sheetContext, 'media')),
        ]),
      ),
    );
    if (!mounted || action == null) return;

    final visibility = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Кто увидит историю?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, 'only_me'), child: const Text('Только я')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, 'everyone'), child: const Text('Все')),
        ],
      ),
    );
    if (!mounted || visibility == null) return;

    if (action == 'text') {
      final controller = TextEditingController();
      final caption = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Новая история'),
          content: TextField(controller: controller, maxLength: 500, maxLines: 3,
            decoration: const InputDecoration(hintText: 'Что нового?', border: OutlineInputBorder())),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Отмена')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
              child: const Text('Опубликовать')),
          ],
        ),
      );
      controller.dispose();
      if (caption == null || caption.isEmpty) return;
      try {
        await PlyrgramApi.request('/stories', method: 'POST', body: {
          'caption': caption,
          'background_index': DateTime.now().second % 8,
          'visibility': visibility,
        });
        await _refresh();
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('История опубликована на 24 часа')));
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не удалось опубликовать: $error')));
      }
      return;
    }

    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['png', 'jpg', 'jpeg', 'webp', 'mp4'],
        withData: true,
        allowMultiple: false,
      );
      if (picked == null || picked.files.isEmpty) return;
      final file = picked.files.single;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) throw Exception('Не удалось прочитать выбранный файл');
      final isVideo = file.extension?.toLowerCase() == 'mp4';
      final maxBytes = isVideo ? 50 * 1024 * 1024 : 15 * 1024 * 1024;
      if (bytes.length > maxBytes) {
        throw Exception(isVideo ? 'Видео должно быть не больше 50 МБ' : 'Фото должно быть не больше 15 МБ');
      }
      await PlyrgramApi.uploadStoryMedia(bytes, file.name,
        caption: '', backgroundIndex: DateTime.now().second % 8, visibility: visibility);
      await _refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Медиаистория опубликована на 24 часа')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось загрузить историю: $error')));
    }
  }

  Future<void> _openStory(Map<String, dynamic> story) async {
    final id = story['id']?.toString() ?? '';
    if (id.isEmpty) return;
    try {
      if (story['is_mine'] != true) {
        await PlyrgramApi.request('/stories/$id/view', method: 'POST');
      }
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => StoryViewerPage(story: story),
        fullscreenDialog: true,
      ));
      if (mounted) await _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не удалось открыть историю: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 104,
      child: FutureBuilder<List<Map<String, dynamic>>>(
        future: _stories,
        builder: (context, snapshot) {
          final stories = snapshot.data ?? const <Map<String, dynamic>>[];
          return ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            children: [
              SizedBox(
                width: 70,
                child: InkWell(
                  onTap: _createStory,
                  child: Column(
                    children: [
                      Container(
                        width: 54,
                        height: 54,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: violet, width: 2),
                          color: panel,
                        ),
                        child: const Icon(Icons.add_rounded, color: violet, size: 30),
                      ),
                      const SizedBox(height: 4),
                      const Text('Моя история', maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11)),
                    ],
                  ),
                ),
              ),
              if (snapshot.hasError)
                const Padding(
                  padding: EdgeInsets.only(top: 15),
                  child: Text('Истории пока недоступны',
                      style: TextStyle(color: muted, fontSize: 12)),
                ),
              ...stories.map((story) {
                final viewed = story['is_viewed'] == true;
                final name = story['display_name']?.toString() ?? 'Пользователь';
                return SizedBox(
                  width: 68,
                  child: InkWell(
                    onTap: () => _openStory(story),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: viewed ? muted : violet,
                              width: 2,
                            ),
                          ),
                          child: CircleAvatar(
                            radius: 23,
                            backgroundColor: violet.withValues(alpha: .18),
                            child: Text(
                              name.isNotEmpty ? name[0].toUpperCase() : '?',
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11)),
                      ],
                    ),
                  ),
                );
              }),
            ],
          );
        },
      ),
    );
  }
}


class StoryViewerPage extends StatefulWidget {
  final Map<String, dynamic> story;
  const StoryViewerPage({super.key, required this.story});

  @override
  State<StoryViewerPage> createState() => _StoryViewerPageState();
}

class _StoryViewerPageState extends State<StoryViewerPage> {
  static const _backgrounds = <List<Color>>[
    [Color(0xFF4931A8), Color(0xFF17132E)],
    [Color(0xFFB64E78), Color(0xFF381C4F)],
    [Color(0xFF167D91), Color(0xFF172E53)],
    [Color(0xFFB56A32), Color(0xFF4D2638)],
    [Color(0xFF357A61), Color(0xFF183D46)],
    [Color(0xFF5966B5), Color(0xFF28264C)],
    [Color(0xFF9A4F9B), Color(0xFF39254F)],
    [Color(0xFF4F647B), Color(0xFF1E293B)],
  ];
  static const _reactions = ['❤️', '🔥', '👍', '😂', '👏', '✨', '🎉', '🥰'];
  Uint8List? _mediaBytes;
  VideoPlayerController? _video;
  bool _loading = false;
  bool _sending = false;
  String? _error;
  String? _myReaction;
  Map<String, dynamic> _counts = {};
  final _replyController = TextEditingController();

  String get _id => widget.story['id'].toString();
  bool get _isMine => widget.story['is_mine'] == true;
  String get _mediaType => widget.story['media_content_type']?.toString() ?? '';

  @override
  void initState() {
    super.initState();
    _myReaction = widget.story['my_reaction']?.toString();
    final raw = widget.story['reaction_counts'];
    if (raw is Map) _counts = Map<String, dynamic>.from(raw);
    if (widget.story['has_media'] == true) _loadMedia();
  }

  Future<void> _loadMedia() async {
    setState(() { _loading = true; _error = null; });
    try {
      if (_mediaType == 'video/mp4') {
        final base = await PlyrgramApi.baseUrl;
        final token = await PlyrgramApi.token;
        if (token == null) throw Exception('Войдите в аккаунт');
        final uri = Uri.parse('$base/stories/${Uri.encodeComponent(_id)}/media');
        final controller = VideoPlayerController.networkUrl(
          uri,
          httpHeaders: {'Authorization': 'Bearer $token'},
        );
        await controller.initialize();
        await controller.setLooping(true);
        if (!mounted) { await controller.dispose(); return; }
        setState(() => _video = controller);
        await controller.play();
      } else {
        final bytes = await PlyrgramApi.downloadStoryMedia(_id);
        if (mounted) setState(() => _mediaBytes = bytes);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _react(String emoji) async {
    if (_isMine) return;
    try {
      final result = await PlyrgramApi.request(
        '/stories/${Uri.encodeComponent(_id)}/reaction',
        method: 'POST', body: {'emoji': emoji},
      );
      if (!mounted) return;
      setState(() {
        _myReaction = result['my_reaction']?.toString();
        _counts = Map<String, dynamic>.from(result['reaction_counts'] as Map? ?? {});
      });
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось поставить реакцию: $error')),
      );
    }
  }

  Future<void> _sendReply() async {
    final value = _replyController.text.trim();
    if (value.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await PlyrgramApi.request(
        '/stories/${Uri.encodeComponent(_id)}/reply',
        method: 'POST', body: {'content': value},
      );
      if (!mounted) return;
      _replyController.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ответ отправлен в личный чат')),
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось отправить ответ: $error')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _deleteStory() async {
    try {
      await PlyrgramApi.request('/stories/${Uri.encodeComponent(_id)}', method: 'DELETE');
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось удалить историю: $error')),
      );
    }
  }

  @override
  void dispose() {
    _replyController.dispose();
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bgIndex = (widget.story['background_index'] as num?)?.toInt() ?? 0;
    final colors = _backgrounds[bgIndex.clamp(0, _backgrounds.length - 1).toInt()];
    final caption = widget.story['caption']?.toString() ?? '';
    final author = widget.story['display_name']?.toString() ?? 'История';
    final hasMedia = widget.story['has_media'] == true;
    return Scaffold(
      backgroundColor: const Color(0xFF090811),
      body: SafeArea(
        child: Stack(children: [
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
              ),
              child: hasMedia
                  ? Center(child: _buildMedia())
                  : Center(child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 90),
                      child: Text(caption, textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w700)),
                    )),
            ),
          ),
          Positioned(top: 8, left: 12, right: 12, child: Row(children: [
            IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: Colors.white)),
            const SizedBox(width: 8),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(author, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              const Text('История · 24 часа', style: TextStyle(color: Colors.white70, fontSize: 12)),
            ])),
            if (_isMine) IconButton(onPressed: _deleteStory, icon: const Icon(Icons.delete_outline, color: Colors.white)),
          ])),
          if (hasMedia && caption.isNotEmpty)
            Positioned(left: 20, right: 20, bottom: 116,
              child: Text(caption, textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600))),
          if (!_isMine)
            Positioned(left: 10, right: 10, bottom: 10, child: Column(mainAxisSize: MainAxisSize.min, children: [
              Wrap(alignment: WrapAlignment.center, spacing: 8, children: _reactions.map((emoji) {
                final count = (_counts[emoji] as num?)?.toInt() ?? 0;
                final selected = _myReaction == emoji;
                return ActionChip(
                  onPressed: () => _react(emoji),
                  backgroundColor: selected ? Colors.white : Colors.black45,
                  side: BorderSide(color: selected ? violet : Colors.white24),
                  label: Text('$emoji${count > 0 ? ' $count' : ''}', style: TextStyle(color: selected ? violet : Colors.white)),
                );
              }).toList()),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextField(
                  controller: _replyController,
                  minLines: 1, maxLines: 3,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'Ответить на историю…', hintStyle: const TextStyle(color: Colors.white70),
                    filled: true, fillColor: Colors.black45,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                  ),
                )),
                const SizedBox(width: 8),
                IconButton.filled(onPressed: _sending ? null : _sendReply,
                  icon: _sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send_rounded)),
              ]),
            ])),
        ]),
      ),
    );
  }

  Widget _buildMedia() {
    if (_loading) return const CircularProgressIndicator(color: Colors.white);
    if (_error != null) return Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: const TextStyle(color: Colors.white), textAlign: TextAlign.center));
    if (_mediaType == 'video/mp4') {
      final controller = _video;
      if (controller == null || !controller.value.isInitialized) return const SizedBox.shrink();
      return GestureDetector(
        onTap: () => controller.value.isPlaying ? controller.pause() : controller.play(),
        child: AspectRatio(aspectRatio: controller.value.aspectRatio, child: VideoPlayer(controller)),
      );
    }
    if (_mediaBytes != null) return InteractiveViewer(
      minScale: 1, maxScale: 4,
      child: Image.memory(_mediaBytes!, fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const Text('Не удалось показать изображение', style: TextStyle(color: Colors.white))),
    );
    return const SizedBox.shrink();
  }
}
