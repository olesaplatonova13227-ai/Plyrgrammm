import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plyrgram/main.dart' show GiftRarity, NftGiftArtwork;

void main() {
  testWidgets('PlyrGram collectible artwork builds inside a Material app', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: NftGiftArtwork(
              emoji: '🎁',
              rarity: GiftRarity.rare,
              size: 96,
            ),
          ),
        ),
      ),
    );

    expect(find.byType(NftGiftArtwork), findsOneWidget);
  });
}
