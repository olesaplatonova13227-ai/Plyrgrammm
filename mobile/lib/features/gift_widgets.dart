part of '../main.dart';

class _GiftStoreCard extends StatelessWidget {
  final PlyrGift gift;
  final VoidCallback onTap;
  const _GiftStoreCard({required this.gift, required this.onTap});

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: nftBackgrounds[gift.id.hashCode.abs() % nftBackgrounds.length],
            begin: Alignment.topLeft, end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: gift.rarity.color.withValues(alpha: .70)),
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Expanded(child: Center(child: NftGiftArtwork(
            emoji: gift.emoji, artworkAsset: gift.artworkAsset, rarity: gift.rarity, size: 78,
            backgroundIndex: gift.id.hashCode.abs() % nftBackgrounds.length,
            patternIndex: gift.id.hashCode.abs() % nftPatternNames.length,
          ))),
          Text(gift.name, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 11)),
          const SizedBox(height: 3),
          Text('${gift.price} ⭐', style: const TextStyle(color: Color(0xFFFFD166), fontWeight: FontWeight.w800, fontSize: 10)),
        ]),
      ),
    ),
  );
}

class _GiftCollectionCard extends StatelessWidget {
  final OwnedPlyrGift owned;
  final bool isFeatured;
  final VoidCallback onTap;
  const _GiftCollectionCard({required this.owned, required this.onTap, this.isFeatured = false});

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Stack(children: [
        Positioned.fill(
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: nftBackgrounds[owned.backgroundIndex % nftBackgrounds.length],
                begin: Alignment.topLeft, end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: owned.gift.rarity.color.withValues(alpha: .75), width: 1.2),
              boxShadow: [BoxShadow(color: owned.gift.rarity.color.withValues(alpha: .16), blurRadius: 12)],
            ),
          ),
        ),
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.all(9),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Expanded(child: Center(child: NftGiftArtwork(
                emoji: owned.gift.emoji, artworkAsset: owned.gift.artworkAsset, rarity: owned.gift.rarity, size: 78,
                backgroundIndex: owned.backgroundIndex, patternIndex: owned.patternIndex,
              ))),
              Text(owned.gift.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 11)),
              const SizedBox(height: 2),
              Text(owned.gift.rarity.label, style: TextStyle(color: owned.gift.rarity.color, fontSize: 9, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
        Positioned(right: 0, top: 0, child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: owned.gift.rarity.color.withValues(alpha: .88),
            borderRadius: const BorderRadius.only(topRight: Radius.circular(17), bottomLeft: Radius.circular(10)),
          ),
          child: Text('#${owned.number}', style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w900)),
        )),
        if (isFeatured)
          const Positioned(left: 7, top: 7, child: Icon(Icons.push_pin, size: 15, color: Colors.white)),
      ]),
    ),
  );

}

class _GiftCraftingDialog extends StatefulWidget {
  final List<OwnedPlyrGift> inputs;
  final PlyrGift result;
  const _GiftCraftingDialog({required this.inputs, required this.result});

  @override
  State<_GiftCraftingDialog> createState() => _GiftCraftingDialogState();
}

class _GiftCraftingDialogState extends State<_GiftCraftingDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _timeline;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _timeline = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5200),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _finished = true);
        }
      });
    _timeline.forward();
  }

  @override
  void dispose() {
    _timeline.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rarity = widget.result.rarity;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24),
      child: AnimatedBuilder(
        animation: _timeline,
        builder: (context, _) {
          final t = _timeline.value;
          final revealing = t >= .58;
          final merge = Curves.easeInOutCubic.transform((t / .58).clamp(0.0, 1.0).toDouble());
          final reveal = Curves.elasticOut.transform(((t - .58) / .20).clamp(0.0, 1.0).toDouble());
          final pulse = .5 + .5 * math.sin(t * math.pi * 18);
          return Container(
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF26334B), Color(0xFF141B2B)],
                begin: Alignment.topLeft, end: Alignment.bottomRight),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: rarity.color.withValues(alpha: .55)),
              boxShadow: [
                BoxShadow(color: rarity.color.withValues(alpha: .16 + .22 * pulse),
                  blurRadius: 28 + 18 * pulse, spreadRadius: 2 + 3 * pulse),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(revealing ? 'Новый подарок!' :
                    (widget.inputs.length == 1 ? 'Улучшение подарка' : 'Объединение подарков'),
                  style: const TextStyle(color: Colors.white,
                    fontSize: 19, fontWeight: FontWeight.w800)),
                const SizedBox(height: 22),
                SizedBox(
                  height: 174,
                  child: Stack(alignment: Alignment.center, children: [
                    if (!revealing) ...[
                      for (int i = 0; i < widget.inputs.length; i++)
                        Transform.translate(
                          offset: Offset(
                            math.cos((2 * math.pi * i / widget.inputs.length) - math.pi / 2) *
                                92 * (1 - merge),
                            math.sin((2 * math.pi * i / widget.inputs.length) - math.pi / 2) *
                                58 * (1 - merge)),
                          child: Transform.scale(
                            scale: 1 - .68 * merge,
                            child: Opacity(
                              opacity: (1 - merge * .92).clamp(0.0, 1.0).toDouble(),
                              child: NftGiftArtwork(
                                emoji: widget.inputs[i].gift.emoji,
                                artworkAsset: widget.inputs[i].gift.artworkAsset,
                                rarity: widget.inputs[i].gift.rarity,
                                size: 66,
                                backgroundIndex: widget.inputs[i].backgroundIndex,
                                patternIndex: widget.inputs[i].patternIndex),
                            ),
                          ),
                        ),
                      Transform.rotate(
                        angle: t * math.pi * 7,
                        child: Transform.scale(
                          scale: .65 + .22 * pulse + .35 * merge,
                          child: Container(
                            width: 104, height: 104,
                            decoration: BoxDecoration(
                              gradient: RadialGradient(colors: [
                                rarity.color.withValues(alpha: .65),
                                rarity.color.withValues(alpha: .08),
                              ]),
                              borderRadius: BorderRadius.circular(32),
                              boxShadow: [BoxShadow(
                                color: rarity.color.withValues(alpha: .4),
                                blurRadius: 30, spreadRadius: 4)],
                            ),
                            child: Icon(Icons.auto_awesome_rounded,
                              color: Colors.white.withValues(alpha: .9), size: 58),
                          ),
                        ),
                      ),
                    ] else ...[
                      for (int i = 0; i < 18; i++)
                        Positioned(
                          left: 8 + (i * 43.0) % 270,
                          top: 4 + (i * 37.0) % 158,
                          child: Opacity(
                            opacity: (1 - (t - .58) * 1.2).clamp(0.0, 1.0).toDouble(),
                            child: Transform.rotate(
                              angle: t * 9 + i,
                              child: Icon(
                                i.isEven ? Icons.auto_awesome : Icons.circle,
                                color: [rarity.color, const Color(0xFFFFD166),
                                  const Color(0xFF70D6C1)][i % 3],
                                size: 7 + (i % 4) * 4),
                            ),
                          ),
                        ),
                      Transform.scale(
                        scale: .2 + .8 * reveal,
                        child: NftGiftArtwork(
                          emoji: widget.result.emoji,
                          artworkAsset: widget.result.artworkAsset,
                          rarity: rarity,
                          size: 136,
                          backgroundIndex: widget.result.id.length % nftBackgrounds.length,
                          patternIndex: widget.result.id.length % nftPatternNames.length),
                      ),
                    ],
                  ]),
                ),
                const SizedBox(height: 12),
                if (!revealing) ...[
                  Text(widget.inputs.length == 1
                    ? 'Улучшаем один подарок…'
                    : 'Объединяем ${widget.inputs.length} подарка…',
                    style: const TextStyle(color: Colors.white70)),
                  const SizedBox(height: 14),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: t,
                      minHeight: 7,
                      backgroundColor: Colors.white12,
                      valueColor: AlwaysStoppedAnimation<Color>(rarity.color)),
                  ),
                  const SizedBox(height: 12),
                  const Text('Шанс потери предметов не используется: результат гарантирован. Выбранные подарки заменятся одним новым.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white38, fontSize: 10)),
                ] else ...[
                  Text(widget.result.name,
                    style: const TextStyle(color: Colors.white,
                      fontSize: 21, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 7),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: rarity.color.withValues(alpha: .17),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: rarity.color.withValues(alpha: .5))),
                    child: Text(rarity.label,
                      style: TextStyle(color: rarity.color,
                        fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(height: 8),
                  const Text('Новый коллекционный подарок готов. Входные подарки заменены результатом.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white60, fontSize: 12)),
                  const SizedBox(height: 14),
                  if (_finished)
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: violet),
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.check_circle_outline_rounded),
                        label: const Text('Забрать подарок'),
                      ),
                    )
                  else
                    const Text('Подготовка результата…',
                      style: TextStyle(color: Colors.white54, fontSize: 11)),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

// Original PlyrGram collectible artwork: procedural backgrounds and patterns.
// These are newly drawn vector effects, not extracted Mechagram/Telegram assets.

class _PlyrEmptyState extends StatelessWidget {
  final IconData icon;
  final String text;
  const _PlyrEmptyState({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(24),
    decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(18)),
    child: Column(children: [
      Icon(icon, size: 34, color: muted),
      const SizedBox(height: 8),
      Text(text, style: const TextStyle(color: muted)),
    ]),
  );
}


// Original PlyrGram collectible artwork: procedural backgrounds and patterns.
// These are newly drawn vector effects, not extracted Mechagram/Telegram assets.
class NftGiftArtwork extends StatelessWidget {
  final String emoji;
  final String? artworkAsset;
  final GiftRarity rarity;
  final double size;
  final int backgroundIndex;
  final int patternIndex;

  const NftGiftArtwork({super.key, required this.emoji, this.artworkAsset, required this.rarity,
    this.size = 104, this.backgroundIndex = 0, this.patternIndex = 0});

  @override
  Widget build(BuildContext context) {
    final colors = nftBackgrounds[backgroundIndex % nftBackgrounds.length];
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * .24),
        gradient: LinearGradient(colors: colors, begin: Alignment.topLeft, end: Alignment.bottomRight),
        border: Border.all(color: rarity.color.withValues(alpha: .85), width: 1.3),
        boxShadow: [BoxShadow(color: rarity.color.withValues(alpha: .22), blurRadius: 16, spreadRadius: 1)],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * .22),
        child: Stack(alignment: Alignment.center, children: [
          Positioned.fill(child: Image.asset(
            'assets/plyrgram/collectible_patterns/pattern_${((patternIndex % 30) + 1).toString().padLeft(2, '0')}.png',
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          )),
          Positioned(top: size * .08, right: size * .10,
            child: Icon(Icons.auto_awesome, color: Colors.white.withValues(alpha: .72), size: size * .13)),
          PlyrGiftArt(emoji: emoji, assetPath: artworkAsset, size: size * .76),
        ]),
      ),
    );
  }
}


class NftCustomizationPage extends StatefulWidget {
  final OwnedPlyrGift owned;

  const NftCustomizationPage({super.key, required this.owned});

  @override
  State<NftCustomizationPage> createState() => _NftCustomizationPageState();
}

class _NftCustomizationPageState extends State<NftCustomizationPage> {
  late int _backgroundIndex;
  late int _patternIndex;

  @override
  void initState() {
    super.initState();
    _backgroundIndex = widget.owned.backgroundIndex % nftBackgrounds.length;
    _patternIndex = widget.owned.patternIndex % nftPatternNames.length;
  }

  @override
  Widget build(BuildContext context) {
    final gift = widget.owned.gift;
    return Scaffold(
      appBar: AppBar(title: const Text('Оформление подарка')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: NftGiftArtwork(
              emoji: gift.emoji,
              artworkAsset: gift.artworkAsset,
              rarity: gift.rarity,
              size: 190,
              backgroundIndex: _backgroundIndex,
              patternIndex: _patternIndex,
            ),
          ),
          const SizedBox(height: 22),
          const Text('Фон', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: nftBackgrounds.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              crossAxisSpacing: 9,
              mainAxisSpacing: 9,
              childAspectRatio: 1.15,
            ),
            itemBuilder: (context, index) {
              final selected = index == _backgroundIndex;
              return InkWell(
                borderRadius: BorderRadius.circular(13),
                onTap: () => setState(() => _backgroundIndex = index),
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: nftBackgrounds[index]),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: selected ? Theme.of(context).colorScheme.primary : Colors.white24,
                      width: selected ? 3 : 1,
                    ),
                  ),
                  child: selected
                      ? const Icon(Icons.check_circle, color: Colors.white)
                      : null,
                ),
              );
            },
          ),
          const SizedBox(height: 22),
          const Text('Узор', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: List.generate(nftPatternNames.length, (index) {
              return ChoiceChip(
                label: Text(nftPatternNames[index]),
                selected: _patternIndex == index,
                onSelected: (_) => setState(() => _patternIndex = index),
              );
            }),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: () {
              widget.owned.backgroundIndex = _backgroundIndex;
              widget.owned.patternIndex = _patternIndex;
              Navigator.pop(context, true);
            },
            icon: const Icon(Icons.check),
            label: const Text('Сохранить оформление'),
          ),
        ],
      ),
    );
  }
}
