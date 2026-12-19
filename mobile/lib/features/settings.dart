part of '../main.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final items = [
      (Icons.person_outline, 'Изменить профиль'),
      (Icons.notifications_none, 'Уведомления и звуки'),
      (Icons.lock_outline, 'Конфиденциальность'),
      (Icons.palette_outlined, 'Оформление'),
      (Icons.language, 'Язык'),
      (Icons.card_giftcard, 'Подарки и стикеры'),
      (Icons.stars_rounded, 'Plyr Stars'),
      (Icons.alarm_outlined, 'Отложенные сообщения и черновики'),
      (Icons.qr_code_2_rounded, 'QR-код и ссылка профиля'),
      (Icons.devices_other_rounded, 'Устройства и данные'),
      (Icons.help_outline, 'Помощь'),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 22),
      children: [
        const Text('Настройки',
            style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
        const SizedBox(height: 22),
        InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => _showSettingsNotice(context, 'Редактирование профиля'),
          child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: [
              FutureBuilder<Map<String, dynamic>>(
                future: PlyrgramApi.request('/me'),
                builder: (context, snapshot) {
                  final profile = snapshot.data;
                  final username = profile?['username']?.toString();
                  if (username == null) return const CircleAvatar(radius: 29, child: Icon(Icons.person_outline));
                  return ProfileAvatar(
                    username: username,
                    avatarUrl: profile?['avatar_url']?.toString(),
                    avatarId: profile?['avatar_id']?.toString(),
                    fallbackText: profile?['display_name']?.toString() ?? username,
                    radius: 29,
                  );
                },
              ),
              const SizedBox(width: 13),
              Expanded(
                child: FutureBuilder<Map<String, dynamic>>(
                  future: PlyrgramApi.request('/me'),
                  builder: (context, snapshot) {
                    final profile = snapshot.data;
                    final display = profile?['display_name']?.toString() ?? 'Мой профиль';
                    final username = profile?['username']?.toString();
                    final id = profile?['phone_id']?.toString();
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(display, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 4),
                        Text(username == null ? 'Загрузка профиля…' : '@$username · ID $id',
                          maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: muted, fontSize: 12)),
                      ],
                    );
                  },
                ),
              ),
              const Icon(Icons.qr_code_rounded, color: violet),
            ],
          ),
        )),
        const SizedBox(height: 18),
        const Text('Дополнительные возможности',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        const SizedBox(height: 9),
        _FeatureShortcut(
          icon: Icons.workspace_premium_rounded,
          title: 'PlyrGram Premium',
          subtitle: 'Оформление профиля и расширенные возможности',
          onTap: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => const FeatureHubPage(
                section: FeatureSection.premium,
              ))),
        ),
        _FeatureShortcut(
          icon: Icons.emoji_emotions_outlined,
          title: 'Стикеры и реакции',
          subtitle: 'Наборы стикеров, избранное и реакции',
          onTap: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => const FeatureHubPage(
                section: FeatureSection.stickers,
              ))),
        ),
        _FeatureShortcut(
          icon: Icons.celebration_outlined,
          title: 'Розыгрыши',
          subtitle: 'Демонстрационные розыгрыши подарков',
          onTap: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => const FeatureHubPage(
                section: FeatureSection.giveaways,
              ))),
        ),
        _FeatureShortcut(
          icon: Icons.collections_outlined,
          title: 'Библиотека оформления',
          subtitle: 'Все встроенные аватары, подарки, стикеры и фоны',
          onTap: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => const AssetLibraryPage())),
        ),
        const SizedBox(height: 18),
        for (final item in items)
          Card(
            color: panel,
            margin: const EdgeInsets.only(bottom: 7),
            child: ListTile(
              leading: Icon(item.$1, color: violet),
              title: Text(item.$2),
              trailing: const Icon(Icons.chevron_right, color: muted),
              onTap: () {
                final title = item.$2;
                if (title == 'Подарки и стикеры') {
                  Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const GiftsPage()));
                } else if (title == 'Plyr Stars') {
                  Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const FeatureHubPage(
                        section: FeatureSection.wallet,
                      )));
                } else if (title == 'Уведомления и звуки' || title == 'Оформление') {
                  _showSettingsNotice(context, title);
                } else if (title == 'Конфиденциальность') {
                  Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const PrivacyPage()));
                } else if (title == 'Изменить профиль' || title == 'Язык' ||
                    title == 'Отложенные сообщения и черновики' ||
                    title == 'QR-код и ссылка профиля' ||
                    title == 'Устройства и данные' || title == 'Помощь') {
                  _showSettingsNotice(context, title);
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('$title — раздел в разработке')),
                  );
                }
              },
            ),
          ),
        const SizedBox(height: 12),
        const Center(
          child: Text('PlyrGram · версия 1.0.0',
              style: TextStyle(color: muted, fontSize: 12)),
        ),
      ],
    );
  }
}

class AssetLibraryPage extends StatelessWidget {
  const AssetLibraryPage({super.key});

  static const Map<String, List<String>> _groups = {
    'Аватары': [
      'assets/plyrgram/avatars/avatar_01.png',
      'assets/plyrgram/avatars/avatar_02.png',
      'assets/plyrgram/avatars/avatar_03.png',
      'assets/plyrgram/avatars/avatar_04.png',
      'assets/plyrgram/avatars/avatar_05.png',
      'assets/plyrgram/avatars/avatar_06.png',
      'assets/plyrgram/avatars/avatar_07.png',
      'assets/plyrgram/avatars/avatar_08.png',
      'assets/plyrgram/avatars/avatar_09.png',
      'assets/plyrgram/avatars/avatar_10.png',
      'assets/plyrgram/avatars/avatar_11.png',
      'assets/plyrgram/avatars/avatar_12.png',
      'assets/plyrgram/avatars/avatar_13.png',
      'assets/plyrgram/avatars/avatar_14.png',
      'assets/plyrgram/avatars/avatar_15.png',
      'assets/plyrgram/avatars/avatar_16.png',
      'assets/plyrgram/avatars/avatar_17.png',
      'assets/plyrgram/avatars/avatar_18.png',
      'assets/plyrgram/avatars/avatar_19.png',
      'assets/plyrgram/avatars/avatar_20.png',
    ],
    'Подарки': [
      'assets/plyrgram/gifts/gift_01.png',
      'assets/plyrgram/gifts/gift_02.png',
      'assets/plyrgram/gifts/gift_03.png',
      'assets/plyrgram/gifts/gift_04.png',
      'assets/plyrgram/gifts/gift_05.png',
      'assets/plyrgram/gifts/gift_06.png',
      'assets/plyrgram/gifts/gift_07.png',
      'assets/plyrgram/gifts/gift_08.png',
      'assets/plyrgram/gifts/gift_09.png',
      'assets/plyrgram/gifts/gift_10.png',
      'assets/plyrgram/gifts/gift_11.png',
      'assets/plyrgram/gifts/gift_12.png',
      'assets/plyrgram/gifts/gift_13.png',
      'assets/plyrgram/gifts/gift_14.png',
      'assets/plyrgram/gifts/gift_15.png',
      'assets/plyrgram/gifts/gift_16.png',
      'assets/plyrgram/gifts/gift_17.png',
      'assets/plyrgram/gifts/gift_18.png',
      'assets/plyrgram/gifts/gift_19.png',
      'assets/plyrgram/gifts/gift_20.png',
      'assets/plyrgram/gifts/gift_21.png',
      'assets/plyrgram/gifts/gift_22.png',
      'assets/plyrgram/gifts/gift_23.png',
      'assets/plyrgram/gifts/gift_24.png',
      'assets/plyrgram/gifts/gift_25.png',
      'assets/plyrgram/gifts/gift_26.png',
      'assets/plyrgram/gifts/gift_27.png',
      'assets/plyrgram/gifts/gift_28.png',
      'assets/plyrgram/gifts/gift_29.png',
      'assets/plyrgram/gifts/gift_30.png',
      'assets/plyrgram/gifts/gift_31.png',
      'assets/plyrgram/gifts/gift_32.png',
      'assets/plyrgram/gifts/gift_33.png',
      'assets/plyrgram/gifts/gift_34.png',
      'assets/plyrgram/gifts/gift_35.png',
    ],
    'Стикеры': [
      ...plyrgramStickerAssetPaths,
    ],
    'Иконки': [
      'assets/plyrgram/icons/archive.png',
      'assets/plyrgram/icons/attach.png',
      'assets/plyrgram/icons/bell.png',
      'assets/plyrgram/icons/calls.png',
      'assets/plyrgram/icons/camera.png',
      'assets/plyrgram/icons/channel.png',
      'assets/plyrgram/icons/chat.png',
      'assets/plyrgram/icons/check.png',
      'assets/plyrgram/icons/close.png',
      'assets/plyrgram/icons/cloud.png',
      'assets/plyrgram/icons/contacts.png',
      'assets/plyrgram/icons/download.png',
      'assets/plyrgram/icons/edit.png',
      'assets/plyrgram/icons/emoji.png',
      'assets/plyrgram/icons/folder.png',
      'assets/plyrgram/icons/gallery.png',
      'assets/plyrgram/icons/gift.png',
      'assets/plyrgram/icons/group.png',
      'assets/plyrgram/icons/heart.png',
      'assets/plyrgram/icons/location.png',
      'assets/plyrgram/icons/lock.png',
      'assets/plyrgram/icons/menu.png',
      'assets/plyrgram/icons/microphone.png',
      'assets/plyrgram/icons/premium.png',
      'assets/plyrgram/icons/search.png',
      'assets/plyrgram/icons/send.png',
      'assets/plyrgram/icons/settings.png',
      'assets/plyrgram/icons/shield.png',
      'assets/plyrgram/icons/stars.png',
      'assets/plyrgram/icons/story.png',
      'assets/plyrgram/icons/upload.png',
      'assets/plyrgram/icons/video.png',
    ],
    'Иллюстрации': [
      'assets/plyrgram/illustrations/chat_empty.png',
      'assets/plyrgram/illustrations/cloud_sync.png',
      'assets/plyrgram/illustrations/gift_empty.png',
      'assets/plyrgram/illustrations/media_empty.png',
      'assets/plyrgram/illustrations/notifications.png',
      'assets/plyrgram/illustrations/search_empty.png',
      'assets/plyrgram/illustrations/security.png',
      'assets/plyrgram/illustrations/welcome.png',
    ],
    'Эмодзи и реакции': [
      ...plyrgramEmojiAssetPaths,
    ],
    'Фоны чатов': [
      'assets/plyrgram/wallpapers/wallpaper_01.jpg',
      'assets/plyrgram/wallpapers/wallpaper_02.jpg',
      'assets/plyrgram/wallpapers/wallpaper_03.jpg',
      'assets/plyrgram/wallpapers/wallpaper_04.jpg',
      'assets/plyrgram/wallpapers/wallpaper_05.jpg',
      'assets/plyrgram/wallpapers/wallpaper_06.jpg',
      'assets/plyrgram/wallpapers/wallpaper_07.jpg',
      'assets/plyrgram/wallpapers/wallpaper_08.jpg',
      'assets/plyrgram/wallpapers/wallpaper_09.jpg',
      'assets/plyrgram/wallpapers/wallpaper_10.jpg',
      'assets/plyrgram/wallpapers/wallpaper_11.jpg',
      'assets/plyrgram/wallpapers/wallpaper_12.jpg',
      'assets/plyrgram/wallpapers/wallpaper_13.jpg',
      'assets/plyrgram/wallpapers/wallpaper_14.jpg',
      'assets/plyrgram/wallpapers/wallpaper_15.jpg',
      'assets/plyrgram/wallpapers/wallpaper_16.jpg',
      'assets/plyrgram/wallpapers/wallpaper_17.jpg',
      'assets/plyrgram/wallpapers/wallpaper_18.jpg',
      'assets/plyrgram/wallpapers/wallpaper_19.jpg',
      'assets/plyrgram/wallpapers/wallpaper_20.jpg',
    ],
    'Узоры коллекционных предметов': [
      'assets/plyrgram/collectible_patterns/pattern_01.png',
      'assets/plyrgram/collectible_patterns/pattern_02.png',
      'assets/plyrgram/collectible_patterns/pattern_03.png',
      'assets/plyrgram/collectible_patterns/pattern_04.png',
      'assets/plyrgram/collectible_patterns/pattern_05.png',
      'assets/plyrgram/collectible_patterns/pattern_06.png',
      'assets/plyrgram/collectible_patterns/pattern_07.png',
      'assets/plyrgram/collectible_patterns/pattern_08.png',
      'assets/plyrgram/collectible_patterns/pattern_09.png',
      'assets/plyrgram/collectible_patterns/pattern_10.png',
      'assets/plyrgram/collectible_patterns/pattern_11.png',
      'assets/plyrgram/collectible_patterns/pattern_12.png',
      'assets/plyrgram/collectible_patterns/pattern_13.png',
      'assets/plyrgram/collectible_patterns/pattern_14.png',
      'assets/plyrgram/collectible_patterns/pattern_15.png',
      'assets/plyrgram/collectible_patterns/pattern_16.png',
      'assets/plyrgram/collectible_patterns/pattern_17.png',
      'assets/plyrgram/collectible_patterns/pattern_18.png',
      'assets/plyrgram/collectible_patterns/pattern_19.png',
      'assets/plyrgram/collectible_patterns/pattern_20.png',
      'assets/plyrgram/collectible_patterns/pattern_21.png',
      'assets/plyrgram/collectible_patterns/pattern_22.png',
      'assets/plyrgram/collectible_patterns/pattern_23.png',
      'assets/plyrgram/collectible_patterns/pattern_24.png',
      'assets/plyrgram/collectible_patterns/pattern_25.png',
      'assets/plyrgram/collectible_patterns/pattern_26.png',
      'assets/plyrgram/collectible_patterns/pattern_27.png',
      'assets/plyrgram/collectible_patterns/pattern_28.png',
      'assets/plyrgram/collectible_patterns/pattern_29.png',
      'assets/plyrgram/collectible_patterns/pattern_30.png',
    ],
  };

  @override
  Widget build(BuildContext context) {
    final entries = _groups.entries.toList();
    return DefaultTabController(
      length: entries.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Библиотека PlyrGram'),
          bottom: TabBar(
            isScrollable: true,
            tabs: [for (final entry in entries) Tab(text: '${entry.key} (${entry.value.length})')],
          ),
        ),
        body: TabBarView(
          children: [
            for (final entry in entries)
              GridView.builder(
                padding: const EdgeInsets.all(12),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3, crossAxisSpacing: 10, mainAxisSpacing: 10,
                ),
                itemCount: entry.value.length,
                itemBuilder: (context, index) {
                  final asset = entry.value[index];
                  return InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => showDialog<void>(
                      context: context,
                      builder: (_) => Dialog(
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            SizedBox(height: 260, child: Image.asset(asset, fit: BoxFit.contain)),
                            const SizedBox(height: 8),
                            Text(asset.split('/').last, textAlign: TextAlign.center),
                          ]),
                        ),
                      ),
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      padding: const EdgeInsets.all(8),
                      child: Image.asset(asset, fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined)),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _PageHeader extends StatelessWidget {
  final String title;
  final IconData action;
  const _PageHeader({required this.title, required this.action});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 12, 14),
        child: Row(
          children: [
            Expanded(
              child: Text(title,
                  style: const TextStyle(
                      fontSize: 25, fontWeight: FontWeight.w800)),
            ),
            IconButton(
              onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Эта функция появится позже')),
              ),
              icon: Icon(action, color: violet),
            ),
          ],
        ),
      );
}

InputDecoration _searchDecoration(String hint) => InputDecoration(
      hintText: hint,
      prefixIcon: const Icon(Icons.search),
      filled: true,
      fillColor: panel,
      contentPadding: const EdgeInsets.symmetric(vertical: 0),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide.none,
      ),
    );


// -----------------------------------------------------------------------------
// PlyrGram Gifts: local prototype of a collectible gifts system.
// Purchases, upgrades and transfers are demo-only and use virtual Plyr Stars.
// No blockchain, real-money payments or external marketplace is connected.
// -----------------------------------------------------------------------------


void _showSettingsNotice(BuildContext context, String section) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('$section — раздел ещё в разработке')),
  );
}

class PrivacyPage extends StatefulWidget {
  const PrivacyPage({super.key});

  @override
  State<PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends State<PrivacyPage> {
  Map<String, dynamic> _values = const {
    'show_internal_id': false,
    'show_profile_photo': true,
    'allow_group_invites': true,
    'read_receipts': true,
  };
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final result = await PlyrgramApi.request('/me/privacy');
      if (!mounted) return;
      setState(() {
        _values = {..._values, ...result};
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Не удалось загрузить настройки: $e';
      });
    }
  }

  Future<void> _setValue(String key, bool value) async {
    final previous = _values[key] == true;
    setState(() {
      _values = {..._values, key: value};
      _saving = true;
      _error = null;
    });
    try {
      final result = await PlyrgramApi.request('/me/privacy', method: 'PATCH', body: {key: value});
      if (!mounted) return;
      setState(() => _values = {..._values, ...result});
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _values = {..._values, key: previous};
        _error = 'Не удалось сохранить настройку: $e';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Конфиденциальность')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                  ),
                if (_saving) const LinearProgressIndicator(),
                const Text('Кто может видеть', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 8),
                SwitchListTile(
                  value: _values['show_profile_photo'] == true,
                  onChanged: _saving ? null : (value) => _setValue('show_profile_photo', value),
                  title: const Text('Фото профиля'),
                  subtitle: const Text('Разрешить отображение фотографии профиля другим участникам.'),
                ),
                SwitchListTile(
                  value: _values['show_internal_id'] == true,
                  onChanged: _saving ? null : (value) => _setValue('show_internal_id', value),
                  title: const Text('Внутренний ID'),
                  subtitle: const Text('Показывать внутренний идентификатор в профиле.'),
                ),
                const Divider(height: 28),
                const Text('Группы и сообщения', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 8),
                SwitchListTile(
                  value: _values['allow_group_invites'] == true,
                  onChanged: _saving ? null : (value) => _setValue('allow_group_invites', value),
                  title: const Text('Приглашения в группы'),
                  subtitle: const Text('Разрешить добавлять тебя в группы.'),
                ),
                SwitchListTile(
                  value: _values['read_receipts'] == true,
                  onChanged: _saving ? null : (value) => _setValue('read_receipts', value),
                  title: const Text('Отчёты о прочтении'),
                  subtitle: const Text('Если отключить, другие не увидят, что ты прочитал их сообщения. Счётчики непрочитанного продолжат работать.'),
                ),
              ],
            ),
    );
  }
}


enum FeatureSection { premium, stickers, giveaways, wallet }

class _FeatureShortcut extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _FeatureShortcut({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      color: panel,
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: violet.withValues(alpha: .12),
          child: Icon(icon, color: violet),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right, color: muted),
        onTap: onTap,
      ),
    );
  }
}

class FeatureHubPage extends StatelessWidget {
  final FeatureSection section;

  const FeatureHubPage({super.key, required this.section});

  @override
  Widget build(BuildContext context) {
    final (title, description, icon) = switch (section) {
      FeatureSection.premium => (
          'PlyrGram Premium',
          'Раздел оформления и дополнительных возможностей. Платная подписка в этой сборке не подключена.',
          Icons.workspace_premium_rounded,
        ),
      FeatureSection.stickers => (
          'Стикеры и реакции',
          'Встроенные наборы стикеров и графические ресурсы PlyrGram.',
          Icons.emoji_emotions_outlined,
        ),
      FeatureSection.giveaways => (
          'События с подарками',
          'Информационный раздел. Реальные розыгрыши, ставки и оплата здесь не проводятся.',
          Icons.celebration_outlined,
        ),
      FeatureSection.wallet => (
          'Plyr Stars',
          'Тестовые баллы приложения. Они не являются деньгами или криптовалютой.',
          Icons.stars_rounded,
        ),
    };

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          CircleAvatar(
            radius: 34,
            backgroundColor: violet.withValues(alpha: .12),
            child: Icon(icon, color: violet, size: 34),
          ),
          const SizedBox(height: 18),
          Text(description, textAlign: TextAlign.center,
            style: const TextStyle(color: muted, height: 1.45)),
          if (section == FeatureSection.wallet) ...[
            const SizedBox(height: 20),
            Card(
              color: panel,
              child: ListTile(
                leading: const Icon(Icons.star_rounded, color: Color(0xFFFFC857)),
                title: Text('${PlyrGramDemoWallet.stars} тестовых Stars',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: const Text('Локальный демонстрационный баланс'),
              ),
            ),
          ],
          if (section == FeatureSection.stickers) ...[
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const AssetLibraryPage())),
              icon: const Icon(Icons.collections_outlined),
              label: const Text('Открыть библиотеку ресурсов'),
            ),
          ],
          if (section == FeatureSection.wallet) ...[
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const GiftsPage())),
              icon: const Icon(Icons.card_giftcard),
              label: const Text('Открыть подарки'),
            ),
          ],
        ],
      ),
    );
  }
}
