part of '../online_hub_page.dart';

class _CollectibleDetailPage extends StatefulWidget {
  final Map<String, dynamic> item;
  final bool isFeatured;
  const _CollectibleDetailPage({required this.item, this.isFeatured = false});
  @override
  State<_CollectibleDetailPage> createState() => _CollectibleDetailPageState();
}

class _CollectibleDetailPageState extends State<_CollectibleDetailPage> {
  late int background = widget.item['background_index'] as int? ?? 0;
  late int pattern = widget.item['pattern_index'] as int? ?? 0;
  bool saving = false;

  Future<void> _saveStyle() async {
    setState(() => saving = true);
    try {
      await PlyrgramApi.request('/collectibles/${widget.item['id']}/style', method: 'PATCH',
        body: {'background_index': background, 'pattern_index': pattern});
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Оформление коллекционного предмета сохранено на сервере')));
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
    if (mounted) setState(() => saving = false);
  }


  Future<void> _upgrade() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      final result = await PlyrgramApi.request(
        '/collectibles/${widget.item['id']}/upgrade', method: 'POST');
      if (!mounted) return;
      setState(() {
        background = result['background_index'] as int;
        pattern = result['pattern_index'] as int;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Улучшение №${result['level']}: ${result['quality']} · −50 Plyr Stars · баланс ${result['balance']}'),
      ));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _listForSale() async {
    final controller = TextEditingController(text: '125');
    final price = await showDialog<int>(context: context, builder: (c) => AlertDialog(
      title: const Text('Выставить на маркетплейс'),
      content: TextField(
        controller: controller, autofocus: true, keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: 'Цена в Plyr Stars', helperText: 'Минимальная цена — 125 Stars'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
        FilledButton(onPressed: () {
          final value = int.tryParse(controller.text.trim());
          if (value == null || value < 125) return;
          Navigator.pop(c, value);
        }, child: const Text('Выставить')),
      ],
    ));
    controller.dispose();
    if (price == null) return;
    try {
      await PlyrgramApi.request('/collectibles/${widget.item['id']}/list',
        method: 'POST', body: {'price': price});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Предмет выставлен. Комиссия маркетплейса — 0%.')),
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _showHistory() async {
    try {
      final data = await PlyrgramApi.request('/collectibles/${widget.item['id']}/history');
      if (!mounted) return;
      final entries = (data['ownership_history'] as List).cast<Map<String, dynamic>>();
      await showDialog<void>(context: context, builder: (c) => AlertDialog(
        title: const Text('История владельцев'),
        content: entries.isEmpty
            ? const Text('Передач пока не было.')
            : SizedBox(width: 320, child: ListView(shrinkWrap: true, children: entries.map((entry) => ListTile(
                dense: true, leading: const Icon(Icons.swap_horiz_rounded, color: _onlineViolet),
                title: Text('@${entry['from']} → @${entry['to']}'),
                subtitle: Text(entry['transferred_at'].toString()),
              )).toList())),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Закрыть'))],
      ));
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
  }

  Future<void> _wear() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await PlyrgramApi.request('/collectibles/${widget.item['id']}/wear', method: 'POST');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Подарок закреплён в профиле'),
      ));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _removeFromProfile() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await PlyrgramApi.request('/me/featured-gift', method: 'DELETE');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Подарок снят из профиля'),
      ));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _transfer() async {
    final controller = TextEditingController();
    final username = await showDialog<String>(context: context, builder: (c) => AlertDialog(
      title: const Text('Передать предмет'),
      content: TextField(controller: controller, decoration: const InputDecoration(labelText: 'Имя пользователя получателя')),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, controller.text.trim()), child: const Text('Передать'))],
    ));
    controller.dispose();
    if (username == null || username.isEmpty) return;
    try {
      await PlyrgramApi.request('/collectibles/${widget.item['id']}/transfer', method: 'POST', body: {'receiver_username': username.trim().replaceAll('@', '')});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Коллекционный предмет передан')));
      Navigator.pop(context);
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Коллекционный предмет')),
    body: ListView(padding: const EdgeInsets.all(18), children: [
      Center(child: Container(
        width: 220, height: 190,
        decoration: BoxDecoration(
          color: Colors.primaries[background % Colors.primaries.length].withValues(alpha: .18),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: _onlineViolet.withValues(alpha: .35)),
        ),
        child: Stack(fit: StackFit.expand, children: [
          ClipRRect(borderRadius: BorderRadius.circular(24),
            child: Opacity(opacity: .42, child: Image.asset(
              'assets/plyrgram/collectible_patterns/pattern_${(pattern + 1).toString().padLeft(2, '0')}.png',
              fit: BoxFit.cover,
            ))),
          Center(child: PlyrGiftArt(
            emoji: (widget.item['emoji'] ?? '🎁').toString(),
            assetPath: giftArtworkAssets[widget.item['gift_id']?.toString()],
            size: 150,
          )),
        ]),
      )),
      Text(widget.item['name'].toString(), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 23)),
      Text('Серийный номер #${widget.item['serial_number']} · ${widget.item['rarity']} · уровень ${((widget.item['metadata'] as Map?)?['upgrade_level'] as num?)?.toInt() ?? 0}',
        textAlign: TextAlign.center, style: const TextStyle(color: _onlineMuted)),
      const SizedBox(height: 22),
      const Text('Оформление', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
      DropdownButtonFormField<int>(value: background, decoration: const InputDecoration(labelText: 'Фон коллекции'),
        items: List.generate(20, (i) => DropdownMenuItem(value: i, child: Text('Фон ${i + 1}'))),
        onChanged: (v) { if (v != null) setState(() => background = v); }),
      const SizedBox(height: 12),
      DropdownButtonFormField<int>(value: pattern, decoration: const InputDecoration(labelText: 'Узор'),
        items: List.generate(30, (i) => DropdownMenuItem(value: i, child: Text('Узор ${i + 1}'))) ,
        onChanged: (v) { if (v != null) setState(() => pattern = v); }),
      const SizedBox(height: 16),
      FilledButton(onPressed: saving ? null : _saveStyle, style: FilledButton.styleFrom(backgroundColor: _onlineViolet),
        child: Text(saving ? 'Сохранение…' : 'Сохранить оформление')),
      FilledButton.tonalIcon(
        onPressed: saving ? null : _upgrade,
        icon: const Icon(Icons.auto_awesome),
        label: const Text('Случайное улучшение · 50 Plyr Stars'),
      ),
      OutlinedButton.icon(
        onPressed: saving ? null : (widget.isFeatured ? _removeFromProfile : _wear),
        icon: Icon(widget.isFeatured ? Icons.push_pin_outlined : Icons.checkroom_outlined),
        label: Text(widget.isFeatured ? 'Снять из профиля' : 'Показать в профиле')),
      OutlinedButton.icon(onPressed: _listForSale,
        icon: const Icon(Icons.storefront_outlined), label: const Text('Выставить на маркетплейс · от 125 Stars')),
      OutlinedButton.icon(onPressed: _transfer, icon: const Icon(Icons.send_rounded), label: const Text('Передать другому пользователю')),
      OutlinedButton.icon(onPressed: _showHistory, icon: const Icon(Icons.history_rounded), label: const Text('История владения')),
      const SizedBox(height: 12),
      const Text('Это коллекционный объект в базе Plyrgram с серверным учётом владельца и истории стилей. Он не размещён в блокчейне, не имеет рыночной стоимости и не является торгуемым NFT.',
        style: TextStyle(color: _onlineMuted, fontSize: 12)),
    ]),
  );
}
