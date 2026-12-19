part of '../main.dart';

class ContactsPage extends StatefulWidget {
  const ContactsPage({super.key});

  @override
  State<ContactsPage> createState() => _ContactsPageState();
}

class _ContactsPageState extends State<ContactsPage> {
  List<Map<String, dynamic>> contacts = [];
  bool loading = true;
  String? error;
  final search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadContacts();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> _loadContacts() async {
    try {
      final data = await PlyrgramApi.request('/contacts');
      if (!mounted) return;
      setState(() {
        contacts = (data['contacts'] as List).cast<Map<String, dynamic>>();
        error = null;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() { error = e.toString(); loading = false; });
    }
  }

  Future<void> _addContact() async {
    final controller = TextEditingController();
    final username = await showDialog<String>(context: context, builder: (c) => AlertDialog(
      title: const Text('Добавить контакт'),
      content: TextField(controller: controller, autofocus: true, autocorrect: false,
        decoration: const InputDecoration(labelText: 'Имя пользователя', prefixText: '@')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, controller.text.trim().replaceFirst(RegExp(r'^@'), '')),
          child: const Text('Добавить')),
      ],
    ));
    controller.dispose();
    if (username == null || username.isEmpty) return;
    try {
      await PlyrgramApi.request('/contacts', method: 'POST', body: {'username': username});
      await _loadContacts();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Контакт добавлен')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _openContact(Map<String, dynamic> contact) async {
    try {
      final chat = await PlyrgramApi.request('/chats/direct', method: 'POST', body: {
        'username': contact['username'].toString(),
      });
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => OnlineChatPage(
        chatId: chat['id'] as int,
        title: contact['display_name']?.toString() ?? contact['username'].toString(),
        peerUsername: contact['username'].toString(),
        onWalletChanged: _loadContacts,
      )));
      _loadContacts();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _removeContact(Map<String, dynamic> contact) async {
    final username = contact['username'].toString();
    final confirmed = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Удалить контакт?'),
      content: Text('Убрать @$username из контактов? Переписка останется.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Удалить')),
      ],
    ));
    if (confirmed != true) return;
    try {
      await PlyrgramApi.request('/contacts/${Uri.encodeComponent(username)}', method: 'DELETE');
      await _loadContacts();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = search.text.trim().toLowerCase();
    final filtered = contacts.where((contact) {
      final name = contact['display_name']?.toString().toLowerCase() ?? '';
      final username = contact['username']?.toString().toLowerCase() ?? '';
      return query.isEmpty || name.contains(query) || username.contains(query);
    }).toList();
    return Column(children: [
      Row(children: [
        const Expanded(child: _PageHeader(title: 'Контакты', action: Icons.people_alt_outlined)),
        IconButton(tooltip: 'Добавить контакт', onPressed: _addContact,
          icon: const Icon(Icons.person_add_alt_1, color: violet)),
        IconButton(tooltip: 'Обновить', onPressed: _loadContacts,
          icon: const Icon(Icons.refresh_rounded, color: violet)),
        const SizedBox(width: 8),
      ]),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: TextField(
          controller: search,
          onChanged: (_) => setState(() {}),
          decoration: _searchDecoration('Поиск контактов'),
        ),
      ),
      Expanded(child: loading
        ? const Center(child: CircularProgressIndicator(color: violet))
        : error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(
              mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.cloud_off_outlined, size: 38, color: muted),
                const SizedBox(height: 10),
                Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: muted)),
                const SizedBox(height: 10),
                OutlinedButton(onPressed: _loadContacts, child: const Text('Повторить')),
              ],
            )))
          : filtered.isEmpty
            ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(
                mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.people_outline_rounded, size: 46, color: muted),
                  const SizedBox(height: 10),
                  Text(contacts.isEmpty ? 'Контактов пока нет' : 'Ничего не найдено',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  const Text('Добавь человека по имени пользователя.',
                    style: TextStyle(color: muted), textAlign: TextAlign.center),
                  const SizedBox(height: 10),
                  FilledButton.icon(onPressed: _addContact,
                    icon: const Icon(Icons.person_add_alt_1), label: const Text('Добавить контакт')),
                ],
              )))
            : ListView.builder(
                itemCount: filtered.length,
                itemBuilder: (_, index) {
                  final contact = filtered[index];
                  return ListTile(
                    leading: ProfileAvatar(
                      username: contact['username'].toString(),
                      avatarUrl: contact['avatar_url']?.toString(),
                      avatarId: contact['avatar_id']?.toString(),
                      fallbackText: contact['display_name']?.toString() ?? '?',
                      radius: 24,
                      backgroundColor: violet.withValues(alpha: .16),
                    ),
                    title: Text(contact['display_name']?.toString() ?? contact['username'].toString(),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('@${contact['username']}', style: const TextStyle(color: muted, fontSize: 12)),
                    trailing: PopupMenuButton<String>(
                      onSelected: (value) {
                        if (value == 'chat') _openContact(contact);
                        if (value == 'remove') _removeContact(contact);
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'chat', child: Text('Написать')),
                        PopupMenuItem(value: 'remove', child: Text('Удалить контакт')),
                      ],
                    ),
                    onTap: () => _openContact(contact),
                  );
                },
              )),
    ]);
  }
}
