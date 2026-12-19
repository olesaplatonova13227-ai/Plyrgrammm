part of '../online_hub_page.dart';

/// Shared authenticated avatar renderer used by contacts, group members and profiles.
class ProfileAvatar extends StatefulWidget {
  final String username;
  final String? avatarUrl;
  final String? avatarId;
  final String fallbackText;
  final double radius;
  final Color? backgroundColor;
  const ProfileAvatar({super.key, required this.username, this.avatarUrl,
    this.avatarId, this.fallbackText = '?', this.radius = 24, this.backgroundColor});

  @override
  State<ProfileAvatar> createState() => _ProfileAvatarState();
}

class _ProfileAvatarState extends State<ProfileAvatar> {
  Future<Uint8List?>? _avatarFuture;
  static final Map<String, Uint8List> _memoryCache = <String, Uint8List>{};

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didUpdateWidget(covariant ProfileAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.username != widget.username || oldWidget.avatarUrl != widget.avatarUrl) {
      _prepare();
    }
  }

  void _prepare() {
    final key = widget.username.toLowerCase();
    if (widget.avatarUrl == null || widget.avatarUrl!.isEmpty) {
      _avatarFuture = null;
      return;
    }
    final cached = _memoryCache[key];
    _avatarFuture = cached != null
        ? Future<Uint8List?>.value(cached)
        : _loadAvatar(key);
  }

  Future<Uint8List?> _loadAvatar(String key) async {
    try {
      final bytes = await PlyrgramApi.downloadProfileAvatar(widget.username);
      if (_memoryCache.length >= 128) _memoryCache.remove(_memoryCache.keys.first);
      _memoryCache[key] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  ImageProvider? _builtInAvatar() {
    final id = widget.avatarId;
    if (id == null || !RegExp(r'^avatar_(?:0[1-9]|1[0-9]|20)$').hasMatch(id)) return null;
    return AssetImage('assets/plyrgram/avatars/$id.png');
  }

  @override
  Widget build(BuildContext context) {
    final fallback = _builtInAvatar();
    Widget avatar(Uint8List? bytes) {
      final image = bytes != null ? MemoryImage(bytes) : fallback;
      return CircleAvatar(
        radius: widget.radius,
        backgroundColor: widget.backgroundColor ?? const Color(0xFF8B6CFF).withValues(alpha: .14),
        backgroundImage: image,
        child: image == null ? Text(
          widget.fallbackText.isEmpty ? '?' : widget.fallbackText.substring(0, 1).toUpperCase(),
          style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF7655E8)),
        ) : null,
      );
    }

    if (_avatarFuture == null) return avatar(null);
    return FutureBuilder<Uint8List?>(
      future: _avatarFuture,
      builder: (context, snapshot) => avatar(snapshot.data),
    );
  }
}
