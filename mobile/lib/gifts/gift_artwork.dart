import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Original PlyrGram collectible art. Artwork paths are local app assets;
/// ordinary chat gifts without a dedicated model keep their emoji fallback.
const Map<String, String> giftArtworkAssets = {
  'planet': 'assets/plyrgram/gifts/collectible_01.png',
  'robot': 'assets/plyrgram/gifts/collectible_02.png',
  'teddy': 'assets/plyrgram/gifts/collectible_03.png',
  'key': 'assets/plyrgram/gifts/collectible_04.png',
  'heart': 'assets/plyrgram/gifts/collectible_05.png',
  'chest': 'assets/plyrgram/gifts/collectible_06.png',
  'diamond': 'assets/plyrgram/gifts/collectible_07.png',
  'turtle': 'assets/plyrgram/gifts/collectible_08.png',
  'gem': 'assets/plyrgram/gifts/collectible_09.png',
  'phoenix': 'assets/plyrgram/gifts/collectible_10.png',
  'medal': 'assets/plyrgram/gifts/collectible_11.png',
  'comet': 'assets/plyrgram/gifts/collectible_12.png',
  'sunglasses': 'assets/plyrgram/gifts/collectible_13.png',
  'dragon': 'assets/plyrgram/gifts/collectible_14.png',
  'snow_globe': 'assets/plyrgram/gifts/collectible_15.png',
  'unicorn': 'assets/plyrgram/gifts/collectible_16.png',
};

class PlyrGiftArt extends StatefulWidget {
  final String? assetPath;
  final String emoji;
  final double size;

  const PlyrGiftArt({super.key, required this.emoji, this.assetPath, this.size = 64});

  @override
  State<PlyrGiftArt> createState() => _PlyrGiftArtState();
}

class _PlyrGiftArtState extends State<PlyrGiftArt>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, child) {
      final wave = math.sin(_controller.value * math.pi);
      return Transform.translate(
        offset: Offset(0, -3.5 * wave),
        child: Transform.rotate(
          angle: .025 * math.sin(_controller.value * math.pi * 2),
          child: child,
        ),
      );
    },
    child: widget.assetPath == null
        ? Text(widget.emoji, style: TextStyle(fontSize: widget.size * .72))
        : Image.asset(
            widget.assetPath!,
            width: widget.size,
            height: widget.size,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => Text(
              widget.emoji,
              style: TextStyle(fontSize: widget.size * .72),
            ),
          ),
  );
}
