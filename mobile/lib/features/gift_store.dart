part of '../main.dart';

class GiftsPage extends StatefulWidget {
  const GiftsPage({super.key});

  @override
  State<GiftsPage> createState() => _GiftsPageState();
}

class _GiftsPageState extends State<GiftsPage>
    with SingleTickerProviderStateMixin {
  static const _collectionStorageKey = 'plyrgram_gifts_collection_v1';
  static const _walletStorageKey = 'plyrgram_gifts_wallet_v1';
  static const _serialStorageKey = 'plyrgram_gifts_serial_v1';
  late final TabController tabs;
  bool _collectionLoaded = false;
  bool _usingServerInventory = false;
  int _serverWalletBalance = 0;
  String? _inventoryNotice;
  String? _featuredCollectibleId;
  List<PlyrGift> _giftCatalog = List<PlyrGift>.from(plyrGiftCatalog);
  List<Map<String, dynamic>> marketplaceListings = [];
  String _marketSearch = '';
  GiftRarity? _marketRarity;
  bool _marketOnlyMine = false;
  final Set<String> _pendingGiftPurchases = {};
  int get balance => _usingServerInventory ? _serverWalletBalance : PlyrGramDemoWallet.stars;
  set balance(int value) {
    if (_usingServerInventory) {
      _serverWalletBalance = value;
    } else {
      PlyrGramDemoWallet.stars = value;
    }
  }
  int serial = 1003;
  GiftRarity? selectedRarity;
  String collectionSort = 'date';
  final List<OwnedPlyrGift> collection = [
    OwnedPlyrGift(plyrGiftCatalog[0], 1001, DateTime(2026, 12, 1)),
    OwnedPlyrGift(plyrGiftCatalog[2], 1002, DateTime(2026, 12, 3)),
    OwnedPlyrGift(plyrGiftCatalog[3], 1003, DateTime(2026, 12, 5)),
  ];

  @override
  void initState() {
    super.initState();
    tabs = TabController(length: 3, vsync: this);
    _restoreGiftState();
  }

  GiftRarity _parseRarity(Object? value) => switch (value?.toString()) {
        'rare' => GiftRarity.rare,
        'epic' => GiftRarity.epic,
        'legendary' => GiftRarity.legendary,
        _ => GiftRarity.common,
      };

  PlyrGift _giftFromServer(Map<String, dynamic> row) {
    final id = (row['gift_id'] ?? row['id'] ?? '').toString();
    PlyrGift? local;
    for (final candidate in plyrGiftCatalog) {
      if (candidate.id == id) { local = candidate; break; }
    }
    return PlyrGift(
      id: id.isEmpty ? 'server_gift' : id,
      name: (row['name'] ?? local?.name ?? 'Подарок PlyrGram').toString(),
      emoji: (row['emoji'] ?? local?.emoji ?? '🎁').toString(),
      price: (row['price'] as num?)?.toInt() ?? local?.price ?? 0,
      rarity: _parseRarity(row['rarity'] ?? local?.rarity.name),
      description: (row['description'] ?? local?.description ?? 'Коллекционный подарок PlyrGram').toString(),
      collectible: row['collectible'] as bool? ?? true,
    );
  }

  Future<bool> _syncServerInventory() async {
    if (await PlyrgramApi.token == null) return false;
    final walletData = await PlyrgramApi.request('/wallet');
    final catalogData = await PlyrgramApi.request('/gifts', auth: false);
    final collectionData = await PlyrgramApi.request('/me/collection');
    Map<String, dynamic>? featuredData;
    Map<String, dynamic>? marketData;
    try {
      featuredData = await PlyrgramApi.request('/me/featured-gift');
    } catch (_) {
      // Older API deployments may not have the profile showcase endpoint yet.
    }
    try {
      marketData = await PlyrgramApi.request('/marketplace/listings');
    } catch (_) {
      // Keep the inventory usable when an older server has no marketplace API.
    }

    final serverCatalog = (catalogData['gifts'] as List<dynamic>? ?? const [])
        .map((row) => _giftFromServer(Map<String, dynamic>.from(row as Map)))
        .toList();
    final serverItems = (collectionData['collectibles'] as List<dynamic>? ?? const [])
        .map((row) {
          final item = Map<String, dynamic>.from(row as Map);
          final gift = _giftFromServer(item);
          final number = (item['serial_number'] as num?)?.toInt() ?? 0;
          return OwnedPlyrGift(
            gift,
            number,
            DateTime.tryParse(item['created_at']?.toString() ?? '') ?? DateTime.now(),
            serverId: item['id']?.toString(),
            patternIndex: ((item['pattern_index'] as num?)?.toInt() ?? 0) % nftPatternNames.length,
            backgroundIndex: ((item['background_index'] as num?)?.toInt() ?? 0) % nftBackgrounds.length,
          );
        }).toList();

    if (!mounted) return false;
    setState(() {
      _usingServerInventory = true;
      _serverWalletBalance = (walletData['test_stars'] as num?)?.toInt() ?? 0;
      _giftCatalog = serverCatalog.isEmpty ? List<PlyrGift>.from(plyrGiftCatalog) : serverCatalog;
      collection..clear()..addAll(serverItems);
      if (serverItems.isNotEmpty) {
        serial = serverItems.map((item) => item.number).reduce((a, b) => a > b ? a : b);
      }
      final featuredRow = featuredData?['featured'];
      _featuredCollectibleId = featuredRow is Map
          ? featuredRow['id']?.toString()
          : null;
      marketplaceListings = (marketData?['listings'] as List<dynamic>? ?? const [])
          .map((row) => Map<String, dynamic>.from(row as Map)).toList();
      _inventoryNotice = null;
      _collectionLoaded = true;
    });
    return true;
  }

  Future<void> _restoreGiftState() async {
    try {
      if (await _syncServerInventory()) return;
    } catch (error) {
      _inventoryNotice = 'Серверная коллекция временно недоступна. Показаны сохранённые данные устройства.';
    }

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_collectionStorageKey);
    final savedWallet = prefs.getInt(_walletStorageKey);
    final savedSerial = prefs.getInt(_serialStorageKey);
    if (!mounted) return;
    setState(() {
      _usingServerInventory = false;
      if (savedWallet != null) balance = savedWallet;
      if (savedSerial != null) serial = savedSerial;
      if (raw != null) {
        try {
          final decoded = jsonDecode(raw) as List<dynamic>;
          collection
            ..clear()
            ..addAll(decoded.map((entry) {
              final item = Map<String, dynamic>.from(entry as Map);
              final gift = _giftCatalog.firstWhere(
                (candidate) => candidate.id == item['giftId'],
                orElse: () => _giftCatalog.first,
              );
              final number = (item['number'] as num?)?.toInt() ?? ++serial;
              if (number > serial) serial = number;
              return OwnedPlyrGift(
                gift,
                number,
                DateTime.tryParse(item['receivedAt']?.toString() ?? '') ?? DateTime.now(),
                patternIndex: ((item['patternIndex'] as num?)?.toInt() ?? 0) % nftPatternNames.length,
                backgroundIndex: ((item['backgroundIndex'] as num?)?.toInt() ?? 0) % nftBackgrounds.length,
              );
            }));
        } catch (_) {
          // Keep the local demo starter collection if a previous save is malformed.
        }
      }
      _collectionLoaded = true;
    });
    await _saveGiftState();
  }

  Future<void> _saveGiftState() async {
    if (_usingServerInventory) return; // Server is the source of truth for signed-in accounts.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_collectionStorageKey, jsonEncode(collection.map((item) => {
      'giftId': item.gift.id,
      'number': item.number,
      'receivedAt': item.receivedAt.toIso8601String(),
      'patternIndex': item.patternIndex,
      'backgroundIndex': item.backgroundIndex,
    }).toList()));
    await prefs.setInt(_walletStorageKey, balance);
    await prefs.setInt(_serialStorageKey, serial);
  }

  int _catalogIndex(PlyrGift gift) {
    final index = _giftCatalog.indexWhere((candidate) => candidate.id == gift.id);
    return index < 0 ? 0 : index;
  }

  @override
  void dispose() {
    tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _giftCatalog
        .where((gift) =>
            selectedRarity == null || gift.rarity == selectedRarity)
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Подарки',
            style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: 'Кошелёк Plyr Stars',
            onPressed: _showStarsWallet,
            icon: const Icon(Icons.account_balance_wallet_outlined),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: violet.withValues(alpha: .16),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.star_rounded,
                        color: Color(0xFFFFD166), size: 17),
                    const SizedBox(width: 4),
                    Text('$balance',
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                  ],
                ),
              ),
            ),
          ),
        ],
        bottom: TabBar(
          controller: tabs,
          indicatorColor: violet,
          labelColor: Colors.white,
          unselectedLabelColor: muted,
          tabs: const [
            Tab(text: 'Магазин'),
            Tab(text: 'Моя коллекция'),
            Tab(text: 'Маркет'),
          ],
        ),
      ),
      body: TabBarView(
        controller: tabs,
        children: [
          _buildStore(catalog),
          _buildCollection(),
          _buildMarketplace(),
        ],
      ),
    );
  }

  Future<void> _buyMarketplaceGift(Map<String, dynamic> listing) async {
    if (!_usingServerInventory) {
      _toast('Маркетплейс работает после подключения серверной коллекции');
      return;
    }
    try {
      await PlyrgramApi.request('/marketplace/listings/${listing['id']}/buy', method: 'POST');
      await _syncServerInventory();
      if (mounted) _toast('Подарок куплен за ${listing['price']} тестовых Plyr Stars');
    } catch (error) {
      if (mounted) _toast('Не удалось купить подарок: $error');
    }
  }

  Future<void> _cancelMarketplaceListing(Map<String, dynamic> listing) async {
    try {
      await PlyrgramApi.request('/marketplace/listings/${listing['id']}', method: 'DELETE');
      await _syncServerInventory();
      if (mounted) _toast('Объявление снято с продажи');
    } catch (error) {
      if (mounted) _toast('Не удалось снять объявление: $error');
    }
  }

  Widget _buildMarketplace() {
    if (!_usingServerInventory) {
      return const Center(child: Padding(
        padding: EdgeInsets.all(24),
        child: Text('Войди в аккаунт и подключи сервер, чтобы смотреть маркетплейс.',
          textAlign: TextAlign.center, style: TextStyle(color: muted)),
      ));
    }

    final query = _marketSearch.trim().toLowerCase();
    final filteredListings = marketplaceListings.where((listing) {
      final searchable = [
        listing['name'], listing['gift_id'], listing['seller_username'],
        listing['serial_number'],
      ].whereType<Object>().join(' ').toLowerCase();
      final matchesQuery = query.isEmpty || searchable.contains(query);
      final matchesRarity = _marketRarity == null ||
          _parseRarity(listing['rarity']) == _marketRarity;
      final matchesMine = !_marketOnlyMine || listing['is_mine'] == true;
      return matchesQuery && matchesRarity && matchesMine;
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
          child: TextField(
            onChanged: (value) => setState(() => _marketSearch = value),
            decoration: InputDecoration(
              hintText: 'Поиск по подарку, модели или продавцу',
              prefixIcon: const Icon(Icons.search_rounded),
              filled: true,
              fillColor: panel,
              contentPadding: const EdgeInsets.symmetric(vertical: 11),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(15),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        SizedBox(
          height: 42,
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            scrollDirection: Axis.horizontal,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: ChoiceChip(
                  label: const Text('Все'),
                  selected: _marketRarity == null,
                  onSelected: (_) => setState(() => _marketRarity = null),
                  selectedColor: violet.withValues(alpha: .24),
                  backgroundColor: panel,
                ),
              ),
              for (final rarity in GiftRarity.values)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: ChoiceChip(
                    label: Text(rarity.label),
                    selected: _marketRarity == rarity,
                    onSelected: (_) => setState(() => _marketRarity = rarity),
                    selectedColor: rarity.color.withValues(alpha: .20),
                    backgroundColor: panel,
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: FilterChip(
                  label: const Text('Мои объявления'),
                  selected: _marketOnlyMine,
                  onSelected: (value) => setState(() => _marketOnlyMine = value),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async { await _syncServerInventory(); },
            color: violet,
            child: filteredListings.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 70),
                      _PlyrEmptyState(
                        icon: Icons.search_off_rounded,
                        text: marketplaceListings.isEmpty
                            ? 'Пока нет активных объявлений. Выставленные подарки появятся здесь.'
                            : 'По этим фильтрам подарки не найдены.',
                      ),
                    ],
                  )
                : GridView.builder(
                    padding: const EdgeInsets.all(14),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: .78,
                    ),
                    itemCount: filteredListings.length,
                    itemBuilder: (context, index) {
                      final listing = filteredListings[index];
                      final rarity = _parseRarity(listing['rarity']);
                      final backgroundIndex = (listing['background_index'] as num?)?.toInt() ?? 0;
                      final patternIndex = (listing['pattern_index'] as num?)?.toInt() ?? 0;
                      return Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF20232D),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: rarity.color.withValues(alpha: .5)),
                        ),
                        child: Column(children: [
                          Expanded(child: Center(child: NftGiftArtwork(
                            emoji: (listing['emoji'] ?? '🎁').toString(),
                            artworkAsset: giftArtworkAssets[listing['gift_id']?.toString()],
                            rarity: rarity,
                            size: 112,
                            backgroundIndex: backgroundIndex,
                            patternIndex: patternIndex,
                          ))),
                          Text((listing['name'] ?? 'Подарок').toString(),
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800, color: Colors.white)),
                          Text('#${listing['serial_number']} · @${listing['seller_username']}',
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white54, fontSize: 10)),
                          const SizedBox(height: 4),
                          Text('${listing['price']} ⭐',
                            style: const TextStyle(color: Color(0xFFFFD166), fontWeight: FontWeight.w800)),
                          const SizedBox(height: 6),
                          SizedBox(width: double.infinity, child: FilledButton(
                            onPressed: listing['is_mine'] == true
                                ? () => _cancelMarketplaceListing(listing)
                                : () => _confirmMarketplacePurchase(listing),
                            style: FilledButton.styleFrom(
                              backgroundColor: listing['is_mine'] == true
                                  ? Colors.white12 : violet),
                            child: Text(listing['is_mine'] == true ? 'Снять' : 'Купить'),
                          )),
                        ]),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  Future<void> _confirmMarketplacePurchase(Map<String, dynamic> listing) async {
    final rarity = _parseRarity(listing['rarity']);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Купить коллекционный подарок?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            NftGiftArtwork(
              emoji: (listing['emoji'] ?? '🎁').toString(),
              artworkAsset: giftArtworkAssets[listing['gift_id']?.toString()],
              rarity: rarity,
              size: 132,
              backgroundIndex: (listing['background_index'] as num?)?.toInt() ?? 0,
              patternIndex: (listing['pattern_index'] as num?)?.toInt() ?? 0,
            ),
            const SizedBox(height: 10),
            Text((listing['name'] ?? 'Подарок PlyrGram').toString(),
              style: const TextStyle(fontWeight: FontWeight.w800)),
            Text('Экземпляр #${listing['serial_number']} · ${rarity.label}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: muted, fontSize: 12)),
            const SizedBox(height: 8),
            Text('${listing['price']} Plyr Stars',
              style: const TextStyle(color: Color(0xFFFFB84D), fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            const Text('Это тестовые внутриигровые баллы, не реальные деньги.',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, fontSize: 11)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: violet),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Подтвердить покупку'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _buyMarketplaceGift(listing);
    }
  }

  Widget _buildStore(List<PlyrGift> gifts) {
    return Column(
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF34265F), Color(0xFF1D2841)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Дарите эмоции',
                        style: TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w800)),
                    SizedBox(height: 5),
                    Text('Собирайте редкие предметы и украшайте профиль',
                        style: TextStyle(color: Colors.white70, fontSize: 12)),
                  ],
                ),
              ),
              const Text('🎁', style: TextStyle(fontSize: 48)),
            ],
          ),
        ),
        SizedBox(
          height: 42,
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            scrollDirection: Axis.horizontal,
            children: [
              _rarityChip('Все', null),
              for (final rarity in GiftRarity.values)
                _rarityChip(rarity.label, rarity),
            ],
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 22),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 9,
              crossAxisSpacing: 9,
              childAspectRatio: .90,
            ),
            itemCount: gifts.length,
            itemBuilder: (context, index) => _GiftStoreCard(
              gift: gifts[index],
              onTap: () => _showGiftDetails(gifts[index]),
            ),
          ),
        ),
      ],
    );
  }

  Widget _rarityChip(String label, GiftRarity? rarity) {
    final active = selectedRarity == rarity;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: ChoiceChip(
        label: Text(label),
        selected: active,
        onSelected: (_) => setState(() => selectedRarity = rarity),
        selectedColor: violet.withValues(alpha: .28),
        backgroundColor: panel,
        side: BorderSide(
          color: active ? violet : Colors.white10,
        ),
      ),
    );
  }

  Widget _buildCollection() {
    if (!_collectionLoaded) {
      return const Center(child: CircularProgressIndicator());
    }
    final sortedCollection = [...collection];
    if (collectionSort == 'number') {
      sortedCollection.sort((a, b) => a.number.compareTo(b.number));
    } else if (collectionSort == 'price') {
      sortedCollection.sort((a, b) => b.gift.price.compareTo(a.gift.price));
    } else {
      sortedCollection.sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
    }
    if (collection.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('🎁', style: TextStyle(fontSize: 54)),
            SizedBox(height: 12),
            Text('Коллекция пока пуста',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            SizedBox(height: 5),
            Text('Полученные подарки появятся здесь',
                style: TextStyle(color: muted)),
          ],
        ),
      );
    }
    return Column(
      children: [
        if (_inventoryNotice != null)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: Colors.orange.withValues(alpha: .10), borderRadius: BorderRadius.circular(12)),
            child: Text(_inventoryNotice!, style: const TextStyle(color: Colors.orange, fontSize: 11)),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
          child: Row(
            children: [
              Expanded(
                child: Text('${collection.length} предмета',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700)),
              ),
              PopupMenuButton<String>(
                tooltip: 'Сортировка',
                initialValue: collectionSort,
                onSelected: (value) => setState(() => collectionSort = value),
                icon: const Icon(Icons.sort_rounded),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'date', child: Text('По дате')),
                  PopupMenuItem(value: 'number', child: Text('По номеру')),
                  PopupMenuItem(value: 'price', child: Text('По цене')),
                ],
              ),
              TextButton.icon(
                onPressed: _upgradeCollection,
                icon: const Icon(Icons.auto_awesome, size: 17),
                label: const Text('Улучшить'),
              ),
            ],
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 20),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 9,
              crossAxisSpacing: 9,
              childAspectRatio: .90,
            ),
            itemCount: sortedCollection.length,
            itemBuilder: (context, index) {
              final owned = sortedCollection[index];
              return _GiftCollectionCard(
                owned: owned,
                isFeatured: _featuredCollectibleId == owned.serverId && owned.serverId != null,
                onTap: () => _showOwnedDetails(owned),
              );
            },
          ),
        ),
      ],
    );
  }

  void _showStarsWallet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: panel,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.stars_rounded,
                  color: Color(0xFFFFD166), size: 54),
              const Text('Кошелёк Plyr Stars',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text('Баланс: $balance ⭐',
                  style: const TextStyle(color: muted)),
              const SizedBox(height: 14),
              const Text('Демо-кошелёк использует только виртуальные звёзды.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted, fontSize: 12)),
              const SizedBox(height: 12),
              if (_usingServerInventory)
                const Text('Баланс загружается с сервера. Пополнение тестовых Stars в приложении отключено.',
                  textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12))
              else
                Wrap(
                  spacing: 8,
                  children: [100, 250, 500].map((amount) {
                    return OutlinedButton(
                      onPressed: () {
                        setState(() => balance += amount);
                        _saveGiftState();
                        PlyrGramDemoWallet.save();
                        Navigator.pop(sheetContext);
                        _toast('Добавлено $amount демо-звёзд');
                      },
                      child: Text('+$amount ⭐'),
                    );
                  }).toList(),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _showGiftDetails(PlyrGift gift) {
    showModalBottomSheet(
      context: context,
      backgroundColor: panel,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(begin: .72, end: 1),
                duration: const Duration(milliseconds: 520),
                curve: Curves.elasticOut,
                builder: (context, value, child) => Transform.scale(
                  scale: value,
                  child: child,
                ),
                child: Container(
                  width: 116,
                  height: 116,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: gift.rarity.color.withValues(alpha: .13),
                    boxShadow: [
                      BoxShadow(
                        color: gift.rarity.color.withValues(alpha: .18),
                        blurRadius: 28,
                        spreadRadius: 4,
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: NftGiftArtwork(
                  emoji: gift.emoji,
                  artworkAsset: gift.artworkAsset,
                  rarity: gift.rarity,
                  size: 116,
                  backgroundIndex: _catalogIndex(gift) % nftBackgrounds.length,
                  patternIndex: _catalogIndex(gift) % nftPatternNames.length,
                ),
                ),
              ),
              const SizedBox(height: 8),
              Text(gift.name,
                  style: const TextStyle(
                      fontSize: 21, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              _rarityBadge(gift.rarity),
              const SizedBox(height: 10),
              Text(gift.description,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: muted)),
              if (gift.collectible) ...[
                const SizedBox(height: 8),
                const Text('Коллекционный предмет',
                    style: TextStyle(color: violet, fontSize: 12)),
              ],
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: violet,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    _buyGift(gift);
                  },
                  icon: const Icon(Icons.star_rounded),
                  label: Text('Получить за ${gift.price} Plyr Stars'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _buyGift(PlyrGift gift) async {
    // Avoid accidental double charges from a repeated tap while the request is in flight.
    if (!_pendingGiftPurchases.add(gift.id)) return;
    try {
      if (_usingServerInventory) {
        try {
          await PlyrgramApi.request('/gifts/purchase', method: 'POST', body: {
            'gift_id': gift.id,
            'background_index': _catalogIndex(gift) % nftBackgrounds.length,
            'pattern_index': _catalogIndex(gift) % nftPatternNames.length,
          });
          if (!mounted) return;
          await _syncServerInventory();
          _toast('${gift.name} добавлен в серверную коллекцию');
        } catch (error) {
          if (mounted) _toast('Не удалось получить подарок: $error');
        }
        return;
      }
      if (balance < gift.price) {
        _toast('Недостаточно Plyr Stars');
        return;
      }
      setState(() {
        balance -= gift.price;
        collection.insert(
          0,
          OwnedPlyrGift(
            gift, ++serial, DateTime.now(),
            patternIndex: serial % nftPatternNames.length,
            backgroundIndex: serial % nftBackgrounds.length,
          ),
        );
      });
      await _saveGiftState();
      await PlyrGramDemoWallet.save();
      if (mounted) _toast('${gift.name} добавлен в локальную демо-коллекцию');
    } finally {
      _pendingGiftPurchases.remove(gift.id);
    }
  }

  void _showOwnedDetails(OwnedPlyrGift owned) {
    final matchingListings = marketplaceListings.where((item) =>
      item['collectible_id']?.toString() == owned.serverId && item['is_mine'] == true
    ).toList();
    final Map<String, dynamic>? activeListing = matchingListings.isEmpty ? null : matchingListings.first;
    final isListed = activeListing != null;
    final isFeatured = _usingServerInventory
        ? owned.serverId != null && _featuredCollectibleId == owned.serverId
        : _featuredCollectibleId == 'local:${owned.number}';
    showModalBottomSheet(
      context: context,
      backgroundColor: panel,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              NftGiftArtwork(
                emoji: owned.gift.emoji,
                artworkAsset: owned.gift.artworkAsset,
                rarity: owned.gift.rarity,
                size: 142,
                backgroundIndex: owned.backgroundIndex,
                patternIndex: owned.patternIndex,
              ),
              const SizedBox(height: 12),
              Text(owned.gift.name,
                  style: const TextStyle(
                      fontSize: 21, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              _rarityBadge(owned.gift.rarity),
              const SizedBox(height: 8),
              Text('Коллекционный номер #${owned.number}',
                  style: const TextStyle(color: muted)),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: const Color(0xFF20232D),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white10),
                ),
                child: Column(children: [
                  _giftMetaRow('Владелец', 'Вы'),
                  _giftMetaRow('Модель', owned.gift.name),
                  _giftMetaRow('Узор', nftPatternNames[owned.patternIndex % nftPatternNames.length]),
                  _giftMetaRow('Фон', nftBackgroundNames[owned.backgroundIndex % nftBackgroundNames.length]),
                  _giftMetaRow('Номер', '#${owned.number}'),
                  _giftMetaRow('Статус', (_usingServerInventory
                    ? owned.serverId != null && _featuredCollectibleId == owned.serverId
                    : _featuredCollectibleId == 'local:${owned.number}')
                    ? 'В профиле' : 'В коллекции'),
                  _giftMetaRow('Цена каталога', '${owned.gift.price} ⭐', last: true),
                ]),
              ),
              const SizedBox(height: 8),
              const Text('Внутриигровой предмет PlyrGram, не NFT в блокчейне.',
                  style: TextStyle(color: muted, fontSize: 10)),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (!isListed) ...[
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        _upgradeCollection(initial: owned);
                      },
                      icon: const Icon(Icons.auto_awesome_rounded),
                      label: const Text('Upgrade'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        Navigator.pop(sheetContext);
                        await Navigator.push(context, MaterialPageRoute(
                          builder: (_) => NftCustomizationPage(owned: owned)));
                        if (mounted) {
                          setState(() {});
                          await _saveGiftState();
                        }
                      },
                      icon: const Icon(Icons.palette_outlined),
                      label: const Text('Оформить'),
                    ),
                    if (!isFeatured)
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetContext);
                          _wearGift(owned);
                        },
                        icon: const Icon(Icons.checkroom_rounded),
                        label: const Text('Wear'),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetContext);
                          _removeFeaturedGift();
                        },
                        icon: const Icon(Icons.push_pin_outlined),
                        label: const Text('Снять из профиля'),
                      ),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        _sendGift(owned);
                      },
                      icon: const Icon(Icons.swap_horiz_rounded),
                      label: const Text('Transfer'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        _listGiftForSale(owned);
                      },
                      icon: const Icon(Icons.sell_outlined),
                      label: const Text('Sell'),
                    ),
                  ] else ...[
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        _cancelMarketplaceListing(activeListing);
                      },
                      icon: const Icon(Icons.remove_shopping_cart_outlined),
                      label: const Text('Снять с продажи'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _giftMetaRow(String title, String value, {bool last = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: Colors.white10))),
    child: Row(children: [
      SizedBox(width: 108, child: Text(title, style: const TextStyle(color: Colors.white60, fontSize: 12))),
      Expanded(child: Text(value, textAlign: TextAlign.right,
        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600))),
    ]),
  );

  Future<void> _removeFeaturedGift() async {
    if (!_usingServerInventory) {
      if (!mounted) return;
      setState(() => _featuredCollectibleId = null);
      _toast('Подарок снят из локального демо-профиля');
      return;
    }
    try {
      await PlyrgramApi.request('/me/featured-gift', method: 'DELETE');
      if (!mounted) return;
      setState(() => _featuredCollectibleId = null);
      _toast('Подарок снят из профиля');
    } catch (error) {
      if (mounted) _toast('Не удалось снять подарок из профиля: $error');
    }
  }

  Future<void> _wearGift(OwnedPlyrGift owned) async {
    if (_usingServerInventory && owned.serverId != null) {
      try {
        await PlyrgramApi.request('/collectibles/${owned.serverId}/wear', method: 'POST');
        if (!mounted) return;
        setState(() => _featuredCollectibleId = owned.serverId);
        _toast('Подарок закреплён в профиле');
      } catch (error) {
        _toast('Не удалось разместить подарок в профиле: $error');
      }
      return;
    }
    setState(() => _featuredCollectibleId = 'local:${owned.number}');
    _toast('Подарок отображается в локальном демо-профиле');
  }

  Future<void> _listGiftForSale(OwnedPlyrGift owned) async {
    if (!_usingServerInventory || owned.serverId == null) {
      _toast('Продажа доступна после входа и синхронизации с сервером');
      return;
    }
    final priceController = TextEditingController(text: '125');
    final price = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Выставить подарок'),
        content: TextField(
          controller: priceController,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Цена в тестовых Plyr Stars', helperText: 'Минимальная цена — 125'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Отмена')),
          FilledButton(onPressed: () {
            final parsed = int.tryParse(priceController.text.trim());
            if (parsed == null || parsed < 125 || parsed > 1000000) return;
            Navigator.pop(dialogContext, parsed);
          }, child: const Text('Выставить')),
        ],
      ),
    );
    priceController.dispose();
    if (price == null) return;
    try {
      await PlyrgramApi.request('/collectibles/${owned.serverId}/list', method: 'POST', body: {'price': price});
      await _syncServerInventory();
      if (mounted) _toast('Подарок выставлен на маркетплейсе за $price ⭐');
    } catch (error) {
      if (mounted) _toast('Не удалось выставить подарок: $error');
    }
  }

  void _sendGift(OwnedPlyrGift owned) {
    final recipient = TextEditingController();
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Отправить подарок'),
        content: TextField(
          controller: recipient,
          decoration: const InputDecoration(
            hintText: 'Имя пользователя',
            prefixIcon: Icon(Icons.person_outline),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () async {
              final name = recipient.text.trim().replaceAll('@', '');
              if (name.isEmpty) return;
              Navigator.pop(dialogContext);
              recipient.dispose();
              if (_usingServerInventory && owned.serverId != null) {
                try {
                  await PlyrgramApi.request('/collectibles/${owned.serverId}/transfer', method: 'POST', body: {'receiver_username': name});
                  if (mounted) {
                    await _syncServerInventory();
                    _toast('Подарок передан пользователю @$name');
                  }
                } catch (error) {
                  if (mounted) _toast('Не удалось передать подарок: $error');
                }
              } else {
                setState(() => collection.remove(owned));
                await _saveGiftState();
                _toast('${owned.gift.name} отправлен пользователю @$name (локальное демо)');
              }
            },
            child: const Text('Отправить'),
          ),
        ],
      ),
    );
  }

  void _upgradeCollection({OwnedPlyrGift? initial}) {
    if (collection.isEmpty) {
      _toast('В коллекции пока нет подарков для улучшения');
      return;
    }
    final selected = <OwnedPlyrGift>[];
    if (initial != null && collection.contains(initial)) selected.add(initial);
    String priceSort = 'date';
    String? modelFilter;
    int? backdropFilter;
    int? symbolFilter;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF171923),
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, refreshSheet) {
          final selectable = collection.where((owned) =>
            (modelFilter == null || owned.gift.id == modelFilter) &&
            (backdropFilter == null || owned.backgroundIndex == backdropFilter) &&
            (symbolFilter == null || owned.patternIndex == symbolFilter)).toList();
          final giftModels = <String, PlyrGift>{
            for (final owned in collection) owned.gift.id: owned.gift,
          }.values.toList();
          if (priceSort == 'cheap') {
            selectable.sort((a, b) => a.gift.price.compareTo(b.gift.price));
          } else if (priceSort == 'expensive') {
            selectable.sort((a, b) => b.gift.price.compareTo(a.gift.price));
          } else if (priceSort == 'model') {
            selectable.sort((a, b) => a.gift.name.compareTo(b.gift.name));
          } else {
            selectable.sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
          }
          final lowestRarity = selected.isEmpty
              ? GiftRarity.common.index
              : selected.map((item) => item.gift.rarity.index)
                  .reduce((a, b) => a < b ? a : b);
          final canCraft = selected.isNotEmpty &&
              selected.length <= 4 &&
              lowestRarity < GiftRarity.values.length - 1;
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                18, 8, 18, 18 + MediaQuery.of(context).viewInsets.bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Center(
                    child: Text('Улучшение подарков',
                      style: TextStyle(color: Colors.white,
                        fontSize: 20, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(height: 6),
                  const Text('Выбери от 1 до 4 подарков. Даже один подарок можно улучшить. Можно добавить ещё предметы для объединения.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white60, fontSize: 12)),
                  const SizedBox(height: 14),
                  Row(
                    children: List.generate(4, (index) {
                      final item = index < selected.length ? selected[index] : null;
                      return Expanded(
                        child: Container(
                          height: 94,
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            color: item?.gift.rarity.color.withValues(alpha: .16)
                                ?? Colors.white.withValues(alpha: .04),
                            borderRadius: BorderRadius.circular(15),
                            border: Border.all(color: item?.gift.rarity.color
                                ?? Colors.white24),
                          ),
                          child: item == null
                              ? const Icon(Icons.add_rounded, color: Colors.white38, size: 28)
                              : Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    NftGiftArtwork(emoji: item.gift.emoji,
                                      artworkAsset: item.gift.artworkAsset, rarity: item.gift.rarity, size: 48,
                                      backgroundIndex: item.backgroundIndex,
                                      patternIndex: item.patternIndex),
                                    Text(item.gift.name, maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white, fontSize: 10)),
                                  ],
                                ),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6, runSpacing: 4,
                    children: [
                      PopupMenuButton<String>(
                        tooltip: 'Сортировка по цене',
                        onSelected: (value) => refreshSheet(() => priceSort = value),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'cheap', child: Text('Сначала дешевле')),
                          PopupMenuItem(value: 'expensive', child: Text('Сначала дороже')),
                          PopupMenuItem(value: 'date', child: Text('По дате')),
                        ],
                        child: Chip(label: Text(priceSort == 'cheap' ? 'Цена ↑' : priceSort == 'expensive' ? 'Цена ↓' : 'Цена')),
                      ),
                      PopupMenuButton<String?>(
                        tooltip: 'Модель подарка',
                        onSelected: (value) => refreshSheet(() => modelFilter = value),
                        itemBuilder: (_) => [
                          const PopupMenuItem<String?>(value: null, child: Text('Все модели')),
                          ...giftModels.map((gift) =>
                            PopupMenuItem<String?>(value: gift.id, child: Text(gift.name))),
                        ],
                        child: Chip(label: Text(modelFilter == null ? 'Модель' : 'Модель ✓')),
                      ),
                      PopupMenuButton<int?>(
                        tooltip: 'Фон подарка',
                        onSelected: (value) => refreshSheet(() => backdropFilter = value),
                        itemBuilder: (_) => [
                          const PopupMenuItem<int?>(value: null, child: Text('Любой фон')),
                          ...List.generate(nftBackgroundNames.length, (i) => PopupMenuItem<int?>(value: i, child: Text(nftBackgroundNames[i]))),
                        ],
                        child: Chip(label: Text(backdropFilter == null ? 'Фон' : nftBackgroundNames[backdropFilter! % nftBackgroundNames.length])),
                      ),
                      PopupMenuButton<int?>(
                        tooltip: 'Узор подарка',
                        onSelected: (value) => refreshSheet(() => symbolFilter = value),
                        itemBuilder: (_) => [
                          const PopupMenuItem<int?>(value: null, child: Text('Любой узор')),
                          ...List.generate(nftPatternNames.length, (i) => PopupMenuItem<int?>(value: i, child: Text(nftPatternNames[i]))),
                        ],
                        child: Chip(label: Text(symbolFilter == null ? 'Узор' : nftPatternNames[symbolFilter! % nftPatternNames.length])),
                      ),
                    ],
                  ),
                  SizedBox(
                    height: 202,
                    child: GridView.builder(
                      itemCount: selectable.length,
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3, mainAxisSpacing: 8,
                        crossAxisSpacing: 8, childAspectRatio: .9),
                      itemBuilder: (_, index) {
                        final owned = selectable[index];
                        final isSelected = selected.contains(owned);
                        return InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => refreshSheet(() {
                            if (isSelected) {
                              selected.remove(owned);
                            } else if (selected.length < 4) {
                              selected.add(owned);
                            }
                          }),
                          child: Container(
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? owned.gift.rarity.color.withValues(alpha: .22)
                                  : const Color(0xFF242836),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: isSelected
                                  ? owned.gift.rarity.color : Colors.white12,
                                width: isSelected ? 2 : 1),
                            ),
                            child: Stack(
                              children: [
                                Center(child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    NftGiftArtwork(emoji: owned.gift.emoji,
                                      artworkAsset: owned.gift.artworkAsset, rarity: owned.gift.rarity, size: 58,
                                      backgroundIndex: owned.backgroundIndex,
                                      patternIndex: owned.patternIndex),
                                    const SizedBox(height: 4),
                                    Text(owned.gift.name, maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white, fontSize: 10)),
                                  ],
                                )),
                                if (isSelected)
                                  const Positioned(right: 5, top: 5,
                                    child: Icon(Icons.check_circle, color: Color(0xFF62D69B), size: 19)),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: canCraft ? () {
                        final chosen = List<OwnedPlyrGift>.from(selected);
                        Navigator.pop(sheetContext);
                        _craftSelectedGifts(chosen);
                      } : null,
                      icon: const Icon(Icons.auto_awesome_rounded),
                      label: Text('Улучшить (${selected.length}/4)'),
                      style: FilledButton.styleFrom(
                        backgroundColor: violet,
                        padding: const EdgeInsets.symmetric(vertical: 14)),
                    ),
                  ),
                  const SizedBox(height: 5),
                  const Center(child: Text('Можно улучшить даже один подарок. Выбранные предметы заменятся новым после подтверждения.',
                    style: TextStyle(color: Colors.white38, fontSize: 10))),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _craftSelectedGifts(List<OwnedPlyrGift> selected) async {
    if (selected.isEmpty || selected.length > 4 ||
        selected.toSet().length != selected.length ||
        selected.any((item) => !collection.contains(item))) {
      return;
    }

    if (_usingServerInventory) {
      final ids = selected.map((item) => item.serverId).toList();
      if (ids.any((id) => id == null || id.isEmpty)) {
        _toast('Не удалось определить ID одного из серверных подарков');
        return;
      }
      try {
        final response = await PlyrgramApi.request('/collectibles/craft', method: 'POST', body: {
          'collectible_ids': ids.cast<String>(),
        });
        final resultRow = Map<String, dynamic>.from(response['result'] as Map);
        final resultGift = _giftFromServer(resultRow);
        final newItem = OwnedPlyrGift(
          resultGift,
          (resultRow['serial_number'] as num?)?.toInt() ?? 0,
          DateTime.tryParse(resultRow['created_at']?.toString() ?? '') ?? DateTime.now(),
          serverId: resultRow['id']?.toString(),
          patternIndex: ((resultRow['pattern_index'] as num?)?.toInt() ?? 0) % nftPatternNames.length,
          backgroundIndex: ((resultRow['background_index'] as num?)?.toInt() ?? 0) % nftBackgrounds.length,
        );
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _GiftCraftingDialog(inputs: selected, result: resultGift),
        );
        if (!mounted) return;
        await _syncServerInventory();
        _toast('Получен новый подарок: ${newItem.gift.name}');
      } catch (error) {
        _toast('Не удалось улучшить подарки: $error');
      }
      return;
    }

    final lowestRarityIndex = selected
        .map((item) => item.gift.rarity.index)
        .reduce((a, b) => a < b ? a : b);
    if (lowestRarityIndex >= GiftRarity.values.length - 1) {
      _toast('Эти подарки уже максимальной редкости');
      return;
    }
    final targetRarity = GiftRarity.values[lowestRarityIndex + 1];
    final candidates = _giftCatalog
        .where((gift) => gift.rarity == targetRarity && gift.collectible)
        .toList();
    final fallback = _giftCatalog
        .where((gift) => gift.rarity == targetRarity)
        .toList();
    final pool = candidates.isNotEmpty ? candidates : fallback;
    if (pool.isEmpty) {
      _toast('Для этой редкости пока нет подарков');
      return;
    }
    final resultGift = pool[math.Random().nextInt(pool.length)];
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _GiftCraftingDialog(inputs: selected, result: resultGift),
    );
    if (!mounted) return;
    setState(() {
      for (final item in selected) {
        collection.remove(item);
      }
      collection.insert(0, OwnedPlyrGift(
        resultGift, ++serial, DateTime.now(),
        patternIndex: serial % nftPatternNames.length,
        backgroundIndex: serial % nftBackgrounds.length,
      ));
    });
    await _saveGiftState();
    _toast('Получен новый подарок: ${resultGift.name}');
  }

  Widget _rarityBadge(GiftRarity rarity) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: rarity.color.withValues(alpha: .15),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: rarity.color.withValues(alpha: .55)),
        ),
        child: Text(rarity.label,
            style: TextStyle(
                color: rarity.color,
                fontSize: 12,
                fontWeight: FontWeight.w700)),
      );

  void _toast(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}
