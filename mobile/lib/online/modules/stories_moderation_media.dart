part of '../online_hub_page.dart';

class OnlineStoryViewerPage extends StatefulWidget {
  final Map<String, dynamic> story;
  const OnlineStoryViewerPage({super.key, required this.story});

  @override
  State<OnlineStoryViewerPage> createState() => _OnlineStoryViewerPageState();
}

class _OnlineStoryViewerPageState extends State<OnlineStoryViewerPage> {
  Uint8List? imageBytes;
  VideoPlayerController? videoController;
  bool loading = true;
  String? error;
  bool deleting = false;
  bool sendingReply = false;
  final TextEditingController replyController = TextEditingController();
  Map<String, int> reactionCounts = {};
  String? myReaction;

  bool get isVideo => widget.story['media_content_type'] == 'video/mp4';
  bool get hasMedia => widget.story['has_media'] == true;
  bool get isMine => widget.story['is_mine'] == true;

  @override
  void initState() {
    super.initState();
    final rawCounts = widget.story['reaction_counts'];
    if (rawCounts is Map) {
      reactionCounts = rawCounts.map((key, value) => MapEntry(key.toString(), (value as num).toInt()));
    }
    myReaction = widget.story['my_reaction']?.toString();
    if (myReaction == 'null') myReaction = null;
    _loadMedia();
  }

  Future<void> _loadMedia() async {
    if (!hasMedia) {
      if (mounted) setState(() => loading = false);
      return;
    }
    try {
      final id = widget.story['id'].toString();
      if (isVideo) {
        final url = await PlyrgramApi.storyMediaUrl(id);
        final token = await PlyrgramApi.token;
        if (token == null) throw Exception('Сессия истекла. Войди снова.');
        final controller = VideoPlayerController.networkUrl(
          Uri.parse(url), httpHeaders: {'Authorization': 'Bearer $token'},
        );
        videoController = controller;
        await controller.initialize();
        if (!mounted) return;
        setState(() => loading = false);
        await controller.play();
      } else {
        final bytes = await PlyrgramApi.downloadStoryMedia(id);
        if (!mounted) return;
        setState(() { imageBytes = bytes; loading = false; });
      }
    } catch (e) {
      if (mounted) setState(() { error = e.toString(); loading = false; });
    }
  }


  Future<void> _react(String emoji) async {
    try {
      final data = await PlyrgramApi.request(
        '/stories/${widget.story['id']}/reaction', method: 'POST',
        body: {'emoji': emoji},
      );
      if (!mounted) return;
      final rawCounts = data['reaction_counts'] as Map? ?? {};
      setState(() {
        reactionCounts = rawCounts.map((key, value) =>
          MapEntry(key.toString(), (value as num).toInt()));
        myReaction = data['my_reaction']?.toString();
        if (myReaction == 'null') myReaction = null;
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _sendReply() async {
    final text = replyController.text.trim();
    if (text.isEmpty || sendingReply) return;
    setState(() => sendingReply = true);
    try {
      final result = await PlyrgramApi.request(
        '/stories/${widget.story['id']}/reply', method: 'POST',
        body: {'content': text},
      );
      if (!mounted) return;
      final chatId = result['conversation_id'] as int;
      replyController.clear();
      await Navigator.push(context, MaterialPageRoute(builder: (_) => OnlineChatPage(
        chatId: chatId,
        title: widget.story['display_name']?.toString() ?? 'Пользователь',
        peerUsername: widget.story['username']?.toString(),
        onWalletChanged: () {},
      )));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось отправить ответ: $e')));
    } finally {
      if (mounted) setState(() => sendingReply = false);
    }
  }

  Future<void> _showViewers() async {
    try {
      final data = await PlyrgramApi.request('/stories/${widget.story['id']}/views');
      if (!mounted) return;
      final viewers = (data['views'] as List).cast<Map<String, dynamic>>();
      await showModalBottomSheet<void>(context: context, backgroundColor: _onlinePanel,
        builder: (c) => SafeArea(child: SizedBox(height: MediaQuery.of(context).size.height * .55,
          child: Column(children: [
            Padding(padding: const EdgeInsets.all(16), child: Text('Просмотры · ${data['count'] ?? viewers.length}',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18))),
            Expanded(child: viewers.isEmpty ? const Center(child: Text('Пока никто не посмотрел'))
              : ListView(children: viewers.map((viewer) => ListTile(
                leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                title: Text(viewer['display_name']?.toString() ?? viewer['username'].toString()),
                subtitle: Text('@${viewer['username']}'),
              )).toList())),
          ]),
        )),
      );
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
  }

  Future<void> _deleteStory() async {
    if (deleting) return;
    setState(() => deleting = true);
    try {
      await PlyrgramApi.request('/stories/${widget.story['id']}', method: 'DELETE');
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() { deleting = false; error = e.toString(); });
    }
  }

  @override
  void dispose() {
    videoController?.dispose();
    replyController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const storyBackgrounds = <Color>[
      Color(0xFF57408F), Color(0xFF236A76), Color(0xFF9A4D78),
      Color(0xFF9A653A), Color(0xFF3B638E), Color(0xFF426F58),
      Color(0xFF735A9D), Color(0xFF7C4F4F),
    ];
    final backgroundIndex = (widget.story['background_index'] as num?)?.toInt() ?? 0;
    final safeBackgroundIndex = backgroundIndex.clamp(0, storyBackgrounds.length - 1).toInt();
    final textBackground = storyBackgrounds[safeBackgroundIndex];
    final sortedReactions = reactionCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.story['display_name']?.toString() ?? 'История', style: const TextStyle(fontSize: 16)),
          Text('@${widget.story['username'] ?? ''}', style: const TextStyle(fontSize: 11, color: Colors.white70)),
        ]),
        actions: [
          if (isMine)
            IconButton(tooltip: 'Кто посмотрел', onPressed: _showViewers,
              icon: const Icon(Icons.visibility_outlined)),
          if (isMine)
            IconButton(onPressed: deleting ? null : _deleteStory,
              icon: deleting ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.delete_outline)),
        ],
      ),
      body: SafeArea(child: Stack(children: [
        Positioned.fill(child: Center(child: loading
          ? const CircularProgressIndicator(color: Colors.white)
          : error != null
            ? Padding(padding: const EdgeInsets.all(24), child: Text(error!, style: const TextStyle(color: Colors.white), textAlign: TextAlign.center))
            : !hasMedia
              ? Container(
                  width: double.infinity, height: double.infinity,
                  padding: const EdgeInsets.fromLTRB(28, 48, 28, 180),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft, end: Alignment.bottomRight,
                      colors: [textBackground, Color.lerp(textBackground, Colors.black, .55)!],
                    ),
                  ),
                  child: Center(child: Text(
                    widget.story['caption']?.toString() ?? '',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.w800),
                  )),
                )
              : isVideo && videoController != null && videoController!.value.isInitialized
                ? AspectRatio(aspectRatio: videoController!.value.aspectRatio,
                    child: VideoPlayer(videoController!))
                : imageBytes != null
                  ? InteractiveViewer(child: Image.memory(imageBytes!, fit: BoxFit.contain))
                  : const Text('Медиа не найдено', style: TextStyle(color: Colors.white)),
        )),
        if (isVideo && videoController != null && videoController!.value.isInitialized)
          Positioned.fill(child: Center(child: ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: videoController!,
            builder: (context, value, child) => IconButton(
              iconSize: 64,
              color: Colors.white.withValues(alpha: .85),
              onPressed: () => value.isPlaying ? videoController!.pause() : videoController!.play(),
              icon: Icon(value.isPlaying ? Icons.pause_circle_filled : Icons.play_circle_fill),
            ),
          ))),
        if (isVideo && videoController != null && videoController!.value.isInitialized)
          Positioned(left: 14, right: 14, bottom: isMine ? 28 : 158,
            child: VideoProgressIndicator(videoController!, allowScrubbing: true,
              colors: const VideoProgressColors(playedColor: _onlineViolet, bufferedColor: Colors.white38, backgroundColor: Colors.white24))),
        if (hasMedia && (widget.story['caption']?.toString() ?? '').isNotEmpty)
          Positioned(left: 16, right: 16, bottom: isMine ? 18 : 164,
            child: Container(padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: .52), borderRadius: BorderRadius.circular(14)),
              child: Text(widget.story['caption'].toString(),
                style: const TextStyle(color: Colors.white, fontSize: 16), textAlign: TextAlign.center))),
        if (!isMine && !loading && error == null)
          Positioned(left: 12, right: 12, bottom: 10,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (sortedReactions.isNotEmpty)
                Align(alignment: Alignment.centerLeft, child: Container(
                  margin: const EdgeInsets.only(bottom: 7),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: .45), borderRadius: BorderRadius.circular(18)),
                  child: Wrap(spacing: 10, children: sortedReactions.take(5).map((entry) => Text(
                    '${entry.key} ${entry.value}', style: const TextStyle(color: Colors.white, fontSize: 13),
                  )).toList()),
                )),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                for (final emoji in const ['❤️', '🔥', '👍', '😂', '👏', '✨', '🎉', '🥰'])
                  InkWell(
                    borderRadius: BorderRadius.circular(22),
                    onTap: () => _react(emoji),
                    child: Container(
                      width: 37, height: 37, alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: myReaction == emoji ? _onlineViolet.withValues(alpha: .8) : Colors.black.withValues(alpha: .48),
                        shape: BoxShape.circle,
                        border: Border.all(color: myReaction == emoji ? Colors.white70 : Colors.white24),
                      ),
                      child: Text(emoji, style: const TextStyle(fontSize: 18)),
                    ),
                  ),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextField(
                  controller: replyController,
                  minLines: 1, maxLines: 3,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'Ответить на историю…',
                    hintStyle: const TextStyle(color: Colors.white70),
                    filled: true, fillColor: Colors.black.withValues(alpha: .55),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                  ),
                )),
                const SizedBox(width: 8),
                IconButton.filled(
                  style: IconButton.styleFrom(backgroundColor: _onlineViolet, foregroundColor: Colors.white),
                  onPressed: sendingReply ? null : _sendReply,
                  icon: sendingReply
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.send_rounded),
                ),
              ]),
            ]),
          ),
      ])),
    );
  }

}


class BlockedUsersPage extends StatefulWidget {
  const BlockedUsersPage({super.key});

  @override
  State<BlockedUsersPage> createState() => _BlockedUsersPageState();
}

class _BlockedUsersPageState extends State<BlockedUsersPage> {
  List<Map<String, dynamic>> blocked = [];
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await PlyrgramApi.request('/me/blocked');
      if (!mounted) return;
      setState(() {
        blocked = (data['blocked_users'] as List).cast<Map<String, dynamic>>();
        error = null;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() { error = e.toString(); loading = false; });
    }
  }

  Future<void> _add() async {
    final controller = TextEditingController();
    final username = await showDialog<String>(context: context, builder: (c) => AlertDialog(
      title: const Text('Заблокировать пользователя'),
      content: TextField(controller: controller, autofocus: true, autocorrect: false,
        decoration: const InputDecoration(labelText: 'Имя пользователя', prefixText: '@')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, controller.text.trim().replaceFirst(RegExp(r'^@'), '')),
          child: const Text('Заблокировать')),
      ],
    ));
    controller.dispose();
    if (username == null || username.isEmpty) return;
    try {
      await PlyrgramApi.request('/me/blocked', method: 'POST', body: {'username': username});
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _unblock(Map<String, dynamic> item) async {
    final username = item['username'].toString();
    try {
      await PlyrgramApi.request('/me/blocked/${Uri.encodeComponent(username)}', method: 'DELETE');
      if (mounted) setState(() => blocked.removeWhere((entry) => entry['username'] == username));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Заблокированные пользователи'), actions: [
      IconButton(tooltip: 'Добавить', onPressed: _add, icon: const Icon(Icons.person_add_alt_1)),
      IconButton(tooltip: 'Обновить', onPressed: _load, icon: const Icon(Icons.refresh)),
    ]),
    body: loading
      ? const Center(child: CircularProgressIndicator())
      : error != null
        ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(error!, textAlign: TextAlign.center)))
        : blocked.isEmpty
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(
              mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.shield_outlined, size: 48, color: _onlineViolet),
                const SizedBox(height: 12),
                const Text('Заблокированных пользователей нет'),
                const SizedBox(height: 12),
                FilledButton.icon(onPressed: _add, icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('Добавить в чёрный список')),
              ],
            )))
          : ListView.builder(
              itemCount: blocked.length,
              itemBuilder: (_, index) {
                final item = blocked[index];
                return ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.block_outlined)),
                  title: Text(item['display_name']?.toString() ?? item['username'].toString()),
                  subtitle: Text('@${item['username']}'),
                  trailing: TextButton(onPressed: () => _unblock(item), child: const Text('Разблокировать')),
                );
              },
            ),
  );
}


class _ChatVideoAttachment extends StatefulWidget {
  const _ChatVideoAttachment({required this.attachmentId, required this.fileName});
  final String attachmentId;
  final String fileName;

  @override
  State<_ChatVideoAttachment> createState() => _ChatVideoAttachmentState();
}

class _ChatVideoAttachmentState extends State<_ChatVideoAttachment> {
  VideoPlayerController? _controller;
  bool _loading = true;
  String? _error;
  String? _localPath;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _ChatVideoAttachment oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attachmentId != widget.attachmentId) {
      _disposePlayer();
      _load();
    }
  }

  Future<void> _disposePlayer() async {
    final old = _controller;
    _controller = null;
    await old?.dispose();
    final path = _localPath;
    _localPath = null;
    if (path != null) {
      try { await File(path).delete(); } catch (_) {}
    }
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final bytes = await PlyrgramApi.downloadAttachment(widget.attachmentId);
      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/plyrgram_video_${widget.attachmentId}.mp4');
      await file.writeAsBytes(bytes, flush: true);
      final controller = VideoPlayerController.file(file);
      await controller.initialize();
      await controller.setLooping(false);
      if (!mounted) {
        await controller.dispose();
        await file.delete();
        return;
      }
      setState(() {
        _localPath = file.path;
        _controller = controller;
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = e.toString(); });
    }
  }

  @override
  void dispose() {
    final controller = _controller;
    _controller = null;
    controller?.dispose();
    final path = _localPath;
    if (path != null) { unawaited(File(path).delete().catchError((_) => File(path))); }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SizedBox(width: 240, height: 150,
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
    }
    if (_error != null || _controller == null) {
      return TextButton.icon(
        onPressed: _load,
        icon: const Icon(Icons.refresh),
        label: const Text('Не удалось загрузить видео · Повторить'),
      );
    }
    final controller = _controller!;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 260, maxHeight: 230),
        child: AspectRatio(
          aspectRatio: controller.value.aspectRatio > 0 ? controller.value.aspectRatio : 16 / 9,
          child: Stack(fit: StackFit.expand, children: [
            VideoPlayer(controller),
            Material(color: Colors.black26, child: InkWell(
              onTap: () => setState(() {
                controller.value.isPlaying ? controller.pause() : controller.play();
              }),
              child: Center(child: ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: controller,
                builder: (_, value, __) => Icon(
                  value.isPlaying ? Icons.pause_circle_filled : Icons.play_circle_fill,
                  color: Colors.white, size: 48,
                ),
              )),
            )),
            Positioned(left: 8, right: 8, bottom: 5,
              child: VideoProgressIndicator(controller, allowScrubbing: true,
                colors: const VideoProgressColors(playedColor: _onlineViolet,
                  bufferedColor: Colors.white54, backgroundColor: Colors.white24))),
          ]),
        ),
      ),
    );
  }
}

class _ChatImageAttachment extends StatefulWidget {
  const _ChatImageAttachment({required this.attachmentId, required this.fileName});
  final String attachmentId;
  final String fileName;

  @override
  State<_ChatImageAttachment> createState() => _ChatImageAttachmentState();
}

class _ChatImageAttachmentState extends State<_ChatImageAttachment> {
  late Future<Uint8List> _imageFuture;

  @override
  void initState() {
    super.initState();
    _imageFuture = PlyrgramApi.downloadAttachment(widget.attachmentId);
  }

  @override
  void didUpdateWidget(covariant _ChatImageAttachment oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attachmentId != widget.attachmentId) {
      _imageFuture = PlyrgramApi.downloadAttachment(widget.attachmentId);
    }
  }

  void _open(Uint8List bytes) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white,
        title: Text(widget.fileName, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: Center(child: InteractiveViewer(
        minScale: .5, maxScale: 5,
        child: Image.memory(bytes, fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.white, size: 56)),
      )),
    )));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _imageFuture,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const SizedBox(width: 220, height: 150,
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
      }
      if (snapshot.hasError || !snapshot.hasData) {
        return TextButton.icon(
          onPressed: () => setState(() => _imageFuture = PlyrgramApi.downloadAttachment(widget.attachmentId)),
          icon: const Icon(Icons.refresh), label: const Text('Не удалось загрузить фото · Повторить'));
      }
      final bytes = snapshot.data!;
      return GestureDetector(
        onTap: () => _open(bytes),
        child: ClipRRect(borderRadius: BorderRadius.circular(10),
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260, maxHeight: 240),
            child: Image.memory(bytes, fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox(width: 220, height: 100,
                child: Center(child: Icon(Icons.broken_image_outlined))),
            ),
          ),
        ),
      );
    },
  );
}
