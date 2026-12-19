import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plyrgram/gifts/gift_artwork.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('all mapped collectible artwork assets are registered and readable', () async {
    expect(giftArtworkAssets, hasLength(16));
    expect(giftArtworkAssets.keys, containsAll(<String>[
      'planet', 'robot', 'teddy', 'key', 'heart', 'chest', 'diamond', 'turtle',
      'gem', 'phoenix', 'medal', 'comet', 'sunglasses', 'dragon', 'snow_globe', 'unicorn',
    ]));

    for (final assetPath in giftArtworkAssets.values) {
      expect(assetPath, startsWith('assets/plyrgram/gifts/'));
      final data = await rootBundle.load(assetPath);
      expect(data.lengthInBytes, greaterThan(32), reason: assetPath);
    }
  });

  testWidgets('gift artwork keeps an emoji fallback when no model image exists', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: PlyrGiftArt(emoji: '🎁', assetPath: null, size: 64),
      ),
    ));
    expect(find.text('🎁'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
