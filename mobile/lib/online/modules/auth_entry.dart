part of '../online_hub_page.dart';

class OnlineHubPage extends StatefulWidget {
  final VoidCallback? onAuthenticated;
  const OnlineHubPage({super.key, this.onAuthenticated});

  @override
  State<OnlineHubPage> createState() => _OnlineHubPageState();
}

class _OnlineHubPageState extends State<OnlineHubPage> {
  bool loading = true;
  bool signedIn = false;
  String? username;
  String? error;
  String? botUrl;
  Map<String, dynamic>? me;
  final apiController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    apiController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      apiController.text = await PlyrgramApi.baseUrl;
      if (!apiController.text.contains('YOUR_API_HOST')) {
        final config = await PlyrgramApi.request('/public/config', auth: false);
        botUrl = config['telegram_bot_url']?.toString();
      }
      final token = await PlyrgramApi.token;
      if (token != null) {
        final profile = await PlyrgramApi.request('/me');
        me = profile;
        username = profile['username']?.toString();
        signedIn = true;
      }
    } catch (e) {
      error = e.toString();
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> _saveApi() async {
    try {
      await PlyrgramApi.saveBaseUrl(apiController.text);
      final config = await PlyrgramApi.request('/public/config', auth: false);
      if (!mounted) return;
      setState(() {
        botUrl = config['telegram_bot_url']?.toString();
        error = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Адрес API сохранён')));
    } catch (e) {
      setState(() => error = e.toString());
    }
  }

  Future<void> _openBot() async {
    final value = botUrl;
    if (value == null) {
      if (mounted) setState(() => error = 'Администратор сервера ещё не указал имя бота.');
      return;
    }
    final uri = Uri.tryParse(value);
    if (uri == null || uri.scheme != 'https' || uri.host != 't.me') {
      if (mounted) setState(() => error = 'Ссылка на бота в конфигурации сервера некорректна.');
      return;
    }
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) setState(() => error = 'Не удалось открыть Telegram.');
  }

  Future<void> _signedIn(Map<String, dynamic> data) async {
    await PlyrgramApi.saveSession(data['access_token'].toString(), data['user']['username'].toString());
    widget.onAuthenticated?.call();
    setState(() {
      me = data['user'] as Map<String, dynamic>;
      username = me?['username']?.toString();
      signedIn = true;
      error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('PlyrGram Online'),
        actions: [
          if (signedIn) IconButton(tooltip: 'Выйти', onPressed: () async {
            await PlyrgramApi.signOut();
            setState(() { signedIn = false; me = null; username = null; });
          }, icon: const Icon(Icons.logout_rounded)),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator(color: _onlineViolet))
          : signedIn
              ? _OnlineDashboard(username: username ?? '', profile: me ?? {})
              : ListView(
                  padding: const EdgeInsets.all(18),
                  children: [
                    const Icon(Icons.cloud_sync_rounded, size: 54, color: _onlineViolet),
                    const SizedBox(height: 8),
                    const Text('Подключение к серверу', textAlign: TextAlign.center,
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 21)),
                    const SizedBox(height: 6),
                    const Text('Сначала укажи HTTPS-адрес размещённого PlyrGram API. Сервер должен быть запущен и доступен в интернете.',
                      textAlign: TextAlign.center, style: TextStyle(color: _onlineMuted)),
                    const SizedBox(height: 18),
                    TextField(controller: apiController, keyboardType: TextInputType.url,
                      decoration: const InputDecoration(labelText: 'URL API', hintText: 'https://api.example.com')),
                    const SizedBox(height: 8),
                    FilledButton(onPressed: _saveApi, style: FilledButton.styleFrom(backgroundColor: _onlineViolet),
                      child: const Text('Сохранить адрес')),
                    const SizedBox(height: 18),
                    _AuthForm(onSuccess: _signedIn),
                    if (botUrl != null) Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: OutlinedButton.icon(
                        onPressed: _openBot,
                        icon: const Icon(Icons.telegram),
                        label: const Text('Открыть бота PlyrGram и получить ID'),
                      ),
                    ),
                    if (error != null) Padding(padding: const EdgeInsets.only(top: 14), child: Text(error!, style: const TextStyle(color: Colors.orangeAccent))),
                    const SizedBox(height: 20),
                    const Text('Plyr Stars здесь — только тестовые баллы без реальной стоимости. Коллекционные предметы хранятся на сервере Plyrgram, но не являются NFT в блокчейне.',
                      style: TextStyle(color: _onlineMuted, fontSize: 12)),
                  ],
                ),
    );
  }
}
