import 'package:flutter_test/flutter_test.dart';
import 'package:plyrgram/emoji_catalog.dart';

void main() {
  test('sticker catalogue contains 80 unique bundled assets', () {
    expect(plyrgramStickerAssetPaths.length, 80);
    expect(plyrgramStickerAssetPaths.toSet().length, 80);
    expect(plyrgramStickerAssetPaths.every((path) =>
      RegExp(r'^assets/plyrgram/stickers/sticker_\d{2}\.png$').hasMatch(path)), isTrue);
  });

  test('sticker catalogue can be divided into four packs of 20', () {
    for (var pack = 0; pack < 4; pack++) {
      expect(plyrgramStickerAssetPaths.skip(pack * 20).take(20).length, 20);
    }
  });
}
