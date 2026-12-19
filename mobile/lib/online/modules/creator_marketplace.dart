part of '../online_hub_page.dart';

class CreatorPanelPage extends StatefulWidget {
  const CreatorPanelPage({super.key});
  @override
  State<CreatorPanelPage> createState() => _CreatorPanelPageState();
}

class _CreatorPanelPageState extends State<CreatorPanelPage> {
  bool loading = true;
  String? error;
  List<Map<String, dynamic>> reports = [];

  Future<void> _load() async {
    try {
      final result = await PlyrgramApi.request('/creator/reports?status=pending');
      if (!mounted) return;
      setState(() {
        reports = (result['reports'] as List).cast<Map<String, dynamic>>();
        error = null;
      });
    } catch (e) { if (mounted) setState(() => error = e.toString()); }
    if (mounted) setState(() => loading = false);
  }

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _action(Map<String, dynamic> report, String action) async {
    try {
      await PlyrgramApi.request('/creator/reports/${report['id']}',
        method: 'PATCH', body: {'action': action});
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _toggleVerified(String username, bool value) async {
    try {
      await PlyrgramApi.request('/creator/users/$username/verified',
        method: 'PATCH', body: {'verified': value});
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(value ? 'Синяя галочка выдана' : 'Синяя галочка снята')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Панель создателя'),
      actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh))]),
    body: loading ? const Center(child: CircularProgressIndicator()) : RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.all(14), children: [
        const Text('Ожидающие жалобы', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
        if (error != null) Padding(padding: const EdgeInsets.all(8), child: Text(error!)),
        if (reports.isEmpty && error == null)
          const Padding(padding: EdgeInsets.all(18), child: Text('Новых жалоб нет.')),
        ...reports.map((report) => Card(child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('@${report['reported_username']}',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            Text('Жалоба от @${report['reporter_username']}'),
            const SizedBox(height: 5),
            Text('Причина: ${report['reason']}'),
            if ((report['details']?.toString() ?? '').isNotEmpty)
              Text('Подробности: ${report['details']}'),
            const SizedBox(height: 7),
            Wrap(spacing: 8, runSpacing: 4, children: [
              OutlinedButton.icon(
                onPressed: () => _toggleVerified(report['reported_username'].toString(),
                  report['is_verified'] != true),
                icon: Icon(report['is_verified'] == true ? Icons.verified : Icons.verified_outlined),
                label: Text(report['is_verified'] == true ? 'Снять галочку' : 'Выдать галочку'),
              ),
              FilledButton.tonal(onPressed: () => _action(report, 'review'),
                child: const Text('Проверено')),
              OutlinedButton(onPressed: () => _action(report, 'dismiss'),
                child: const Text('Отклонить')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
                onPressed: () async {
                  final yes = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
                    title: const Text('Заблокировать аккаунт?'),
                    content: const Text('Пользователь не сможет войти в PlyrGram, пока его не разблокируют.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
                      FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Заблокировать')),
                    ],
                  ));
                  if (yes == true) await _action(report, 'ban');
                },
                child: const Text('Заблокировать'),
              ),
            ]),
          ]),
        ))),
      ]),
    ),
  );
}


class MarketplacePage extends StatefulWidget {
  const MarketplacePage({super.key});
  @override
  State<MarketplacePage> createState() => _MarketplacePageState();
}

class _MarketplacePageState extends State<MarketplacePage> {
  List<Map<String, dynamic>> listings = [];
  bool loading = true;
  String? error;
  int minPrice = 125;

  Future<void> _load() async {
    try {
      final data = await PlyrgramApi.request('/marketplace/listings');
      if (!mounted) return;
      setState(() {
        listings = (data['listings'] as List).cast<Map<String, dynamic>>();
        minPrice = data['minimum_price'] as int? ?? 125;
        error = null;
      });
    } catch (e) { if (mounted) setState(() => error = e.toString()); }
    if (mounted) setState(() => loading = false);
  }

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _buy(Map<String, dynamic> listing) async {
    final yes = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Купить коллекционный предмет?'),
      content: Text('${listing['name']} #${listing['serial_number']} за ${listing['price']} Plyr Stars. Комиссия — 0%.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Купить')),
      ],
    ));
    if (yes != true) return;
    try {
      final result = await PlyrgramApi.request(
        '/marketplace/listings/${listing['id']}/buy', method: 'POST');
      await _load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Покупка завершена. Баланс: ${result['buyer_balance']} Plyr Stars')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _cancel(Map<String, dynamic> listing) async {
    try {
      await PlyrgramApi.request('/marketplace/listings/${listing['id']}', method: 'DELETE');
      await _load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Объявление снято с продажи')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Маркетплейс PlyrGram'),
      actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh))]),
    body: loading ? const Center(child: CircularProgressIndicator()) : RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.all(14), children: [
        Card(child: ListTile(
          leading: const Icon(Icons.storefront_outlined, color: _onlineViolet),
          title: const Text('Комиссия 0% · Plyr Stars'),
          subtitle: Text('Минимальная цена — $minPrice Stars. Сейчас используются тестовые баллы, они не имеют денежной стоимости.'),
        )),
        if (error != null) Padding(padding: const EdgeInsets.all(10), child: Text(error!)),
        if (listings.isEmpty && error == null)
          const Padding(padding: EdgeInsets.all(22), child: Text('Активных объявлений пока нет.', textAlign: TextAlign.center)),
        ...listings.map((item) => Card(child: ListTile(
          leading: CircleAvatar(
            backgroundColor: _onlineViolet.withValues(alpha: .16),
            child: Text(item['emoji']?.toString() ?? '🎁', style: const TextStyle(fontSize: 24)),
          ),
          title: Text('${item['name']} #${item['serial_number']}'),
          subtitle: Text('@${item['seller_username']} · ${item['rarity']}\\n${item['price']} Plyr Stars',
            maxLines: 2, overflow: TextOverflow.ellipsis),
          isThreeLine: true,
          trailing: item['is_mine'] == true
            ? IconButton(tooltip: 'Снять с продажи', onPressed: () => _cancel(item),
                icon: const Icon(Icons.remove_shopping_cart_outlined))
            : FilledButton(onPressed: () => _buy(item), child: const Text('Купить')),
        ))),
      ]),
    ),
  );
}
