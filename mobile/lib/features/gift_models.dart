part of '../main.dart';

class PlyrGramDemoWallet {
  static const _storageKey = 'plyrgram_gifts_wallet_v1';
  static int stars = 1200;

  static Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    stars = prefs.getInt(_storageKey) ?? stars;
  }

  static Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_storageKey, stars);
  }
}

const List<String> nftBackgroundNames = [
  'Аметист', 'Ледяной', 'Закат', 'Изумруд', 'Космос',
  'Розовый неон', 'Золото', 'Океан', 'Галактика', 'Графит',
  'Северное сияние', 'Лава', 'Полярный лёд', 'Киберпанк',
  'Вишня', 'Мята', 'Солнечная вспышка', 'Глубокий космос',
  'Жемчуг', 'Тёмный рубин',
];

const List<List<Color>> nftBackgrounds = [
  [Color(0xFF6137B7), Color(0xFF19133B)],
  [Color(0xFF50B7D9), Color(0xFF17365D)],
  [Color(0xFFFF8B65), Color(0xFF652A72)],
  [Color(0xFF29B88B), Color(0xFF123E45)],
  [Color(0xFF293C91), Color(0xFF100D2C)],
  [Color(0xFFFF77BA), Color(0xFF612A83)],
  [Color(0xFFFFD36E), Color(0xFF804319)],
  [Color(0xFF42A5D5), Color(0xFF153C61)],
  [Color(0xFF9B6BFF), Color(0xFF251052)],
  [Color(0xFF687386), Color(0xFF171D2A)],
  [Color(0xFF5FD6B2), Color(0xFF234A8B)],
  [Color(0xFFFF7043), Color(0xFF4A132F)],
  [Color(0xFFB7F0F6), Color(0xFF354D87)],
  [Color(0xFF00D2FF), Color(0xFF3A0CA3)],
  [Color(0xFFB31237), Color(0xFF2B0A25)],
  [Color(0xFF8EE6C2), Color(0xFF165B59)],
  [Color(0xFFFFD166), Color(0xFFEA5455)],
  [Color(0xFF2D1B69), Color(0xFF050816)],
  [Color(0xFFF4EBD0), Color(0xFF907FA4)],
  [Color(0xFF8C1C3A), Color(0xFF1E1028)],
];

const List<String> nftPatternNames = [
  'Звёзды', 'Точки', 'Сетка', 'Ромбы', 'Кольца', 'Волны',
  'Искры', 'Полосы', 'Шестиугольники', 'Без узора',
  'Спираль', 'Треугольники', 'Диагональ', 'Соты',
  'Конфетти', 'Орбиты', 'Кристаллы', 'Лепестки', 'Вихри', 'Мозаика',
  'Рябь', 'Зигзаг', 'Пиксели', 'Искристая пыль', 'Линии', 'Геометрия',
  'Световые кольца', 'Космическая пыль', 'Соты неон', 'Волны света',
];

enum GiftRarity { common, rare, epic, legendary }

extension GiftRarityLabel on GiftRarity {
  String get label => switch (this) {
        GiftRarity.common => 'Обычный',
        GiftRarity.rare => 'Редкий',
        GiftRarity.epic => 'Эпический',
        GiftRarity.legendary => 'Легендарный',
      };

  Color get color => switch (this) {
        GiftRarity.common => const Color(0xFF8C96A8),
        GiftRarity.rare => const Color(0xFF45A9E8),
        GiftRarity.epic => const Color(0xFFB36BFF),
        GiftRarity.legendary => const Color(0xFFFFB84D),
      };
}



class PlyrGift {
  final String id;
  final String name;
  final String emoji;
  final int price;
  final GiftRarity rarity;
  final String description;
  final bool collectible;
  String? get artworkAsset => giftArtworkAssets[id];

  const PlyrGift({
    required this.id,
    required this.name,
    required this.emoji,
    required this.price,
    required this.rarity,
    required this.description,
    this.collectible = false,
  });
}

const List<PlyrGift> plyrGiftCatalog = [
  PlyrGift(
    id: 'rose',
    name: 'Фиолетовая роза',
    emoji: '🌹',
    price: 25,
    rarity: GiftRarity.common,
    description: 'Небольшой знак внимания для хорошего настроения.',
  ),
  PlyrGift(
    id: 'coffee',
    name: 'Утренний кофе',
    emoji: '☕',
    price: 40,
    rarity: GiftRarity.common,
    description: 'Тёплый виртуальный подарок для уютного дня.',
  ),
  PlyrGift(
    id: 'heart',
    name: 'Кристальное сердце',
    emoji: '💜',
    price: 75,
    rarity: GiftRarity.rare,
    description: 'Коллекционный символ дружбы и поддержки.',
    collectible: true,
  ),
  PlyrGift(
    id: 'rocket',
    name: 'Космическая ракета',
    emoji: '🚀',
    price: 120,
    rarity: GiftRarity.rare,
    description: 'Пусть каждое новое сообщение будет взлётом.',
    collectible: true,
  ),
  PlyrGift(
    id: 'crown',
    name: 'Королевская корона',
    emoji: '👑',
    price: 250,
    rarity: GiftRarity.epic,
    description: 'Особенный предмет для заметной коллекции.',
    collectible: true,
  ),
  PlyrGift(
    id: 'dragon',
    name: 'Золотой дракон',
    emoji: '🐉',
    price: 500,
    rarity: GiftRarity.legendary,
    description: 'Редкий цифровой коллекционный подарок.',
    collectible: true,
  ),
  PlyrGift(id: 'planet', name: 'Мини-планета', emoji: '🪐', price: 180,
      rarity: GiftRarity.rare, description: 'Маленькая вселенная в твоей коллекции.', collectible: true),
  PlyrGift(id: 'moon', name: 'Лунный талисман', emoji: '🌙', price: 90,
      rarity: GiftRarity.common, description: 'Спокойный свет для ночных переписок.'),
  PlyrGift(id: 'diamond', name: 'Сияющий алмаз', emoji: '💎', price: 320,
      rarity: GiftRarity.epic, description: 'Кристалл с индивидуальным оформлением.', collectible: true),
  PlyrGift(id: 'trophy', name: 'Золотой кубок', emoji: '🏆', price: 280,
      rarity: GiftRarity.epic, description: 'Награда за большое достижение.', collectible: true),
  PlyrGift(id: 'teddy', name: 'Плюшевый мишка', emoji: '🧸', price: 65,
      rarity: GiftRarity.common, description: 'Мягкий подарок для хорошего настроения.'),
  PlyrGift(id: 'flower', name: 'Букет цветов', emoji: '💐', price: 85,
      rarity: GiftRarity.common, description: 'Яркий букет без повода.'),
  PlyrGift(id: 'cake', name: 'Праздничный торт', emoji: '🎂', price: 110,
      rarity: GiftRarity.rare, description: 'Праздничный предмет с коллекционным номером.', collectible: true),
  PlyrGift(id: 'music', name: 'Музыкальная нота', emoji: '🎵', price: 55,
      rarity: GiftRarity.common, description: 'Для тех, кто делится музыкой.'),
  PlyrGift(id: 'gem', name: 'Радужный кристалл', emoji: '🔮', price: 210,
      rarity: GiftRarity.rare, description: 'Мистический предмет с узорами.', collectible: true),
  PlyrGift(id: 'firework', name: 'Фейерверк', emoji: '🎆', price: 150,
      rarity: GiftRarity.rare, description: 'Анимированное настроение для чата.', collectible: true),
  PlyrGift(id: 'turtle', name: 'Космическая черепаха', emoji: '🐢', price: 130,
      rarity: GiftRarity.rare, description: 'Необычный талисман коллекции.', collectible: true),
  PlyrGift(id: 'unicorn', name: 'Звёздный единорог', emoji: '🦄', price: 420,
      rarity: GiftRarity.legendary, description: 'Редкий фантазийный предмет.', collectible: true),
  PlyrGift(id: 'phoenix', name: 'Огненный феникс', emoji: '🔥', price: 550,
      rarity: GiftRarity.legendary, description: 'Легендарный символ нового начала.', collectible: true),
  PlyrGift(id: 'chest', name: 'Сундук сокровищ', emoji: '🧰', price: 350,
      rarity: GiftRarity.epic, description: 'Коллекционный сундук с редким стилем.', collectible: true),
  PlyrGift(id: 'sakura', name: 'Ветка сакуры', emoji: '🌸', price: 95,
      rarity: GiftRarity.common, description: 'Весенний подарок с мягким сиянием.'),
  PlyrGift(id: 'sunglasses', name: 'Неоновые очки', emoji: '🕶️', price: 75,
      rarity: GiftRarity.common, description: 'Стильный аксессуар для профиля.'),
  PlyrGift(id: 'planet_ring', name: 'Кольцо Сатурна', emoji: '💫', price: 390,
      rarity: GiftRarity.epic, description: 'Космический коллекционный объект.', collectible: true),
  PlyrGift(id: 'robot', name: 'Мини-робот', emoji: '🤖', price: 240,
      rarity: GiftRarity.epic, description: 'Механический друг с уникальным номером.', collectible: true),
  PlyrGift(id: 'sapphire', name: 'Сапфировая звезда', emoji: '🌟', price: 600,
      rarity: GiftRarity.legendary, description: 'Легендарный сияющий коллекционный предмет.', collectible: true),
  PlyrGift(id: 'comet', name: 'Лазурная комета', emoji: '☄️', price: 310,
      rarity: GiftRarity.epic, description: 'Комета с ярким следом для коллекции.', collectible: true),
  PlyrGift(id: 'butterfly', name: 'Крылья бабочки', emoji: '🦋', price: 105,
      rarity: GiftRarity.rare, description: 'Лёгкий подарок с переливчатым настроением.', collectible: true),
  PlyrGift(id: 'key', name: 'Ключ от галактики', emoji: '🗝️', price: 230,
      rarity: GiftRarity.rare, description: 'Символ новых возможностей и открытий.', collectible: true),
  PlyrGift(id: 'pearl', name: 'Жемчужина', emoji: '🦪', price: 175,
      rarity: GiftRarity.rare, description: 'Сдержанный коллекционный предмет.', collectible: true),
  PlyrGift(id: 'tulip', name: 'Неоновый тюльпан', emoji: '🌷', price: 70,
      rarity: GiftRarity.common, description: 'Яркий небольшой подарок.', collectible: true),
  PlyrGift(id: 'planet_saturn', name: 'Сатурн', emoji: '🪐', price: 440,
      rarity: GiftRarity.epic, description: 'Планета с индивидуальной оболочкой.', collectible: true),
  PlyrGift(id: 'medal', name: 'Медаль победителя', emoji: '🥇', price: 190,
      rarity: GiftRarity.rare, description: 'Награда за особенный момент.', collectible: true),
  PlyrGift(id: 'snow_globe', name: 'Снежный шар', emoji: '❄️', price: 140,
      rarity: GiftRarity.rare, description: 'Зимняя миниатюра в коллекции.', collectible: true),
  PlyrGift(id: 'clover', name: 'Четырёхлистник', emoji: '🍀', price: 60,
      rarity: GiftRarity.common, description: 'Маленький талисман удачи.'),
  PlyrGift(id: 'aurora', name: 'Аврора', emoji: '🌌', price: 720,
      rarity: GiftRarity.legendary, description: 'Легендарное сияние северного неба.', collectible: true),
];

class OwnedPlyrGift {
  final PlyrGift gift;
  final int number;
  final DateTime receivedAt;
  final String? serverId;
  int patternIndex;
  int backgroundIndex;

  OwnedPlyrGift(this.gift, this.number, this.receivedAt,
      {this.patternIndex = 0, this.backgroundIndex = 0, this.serverId});
}
