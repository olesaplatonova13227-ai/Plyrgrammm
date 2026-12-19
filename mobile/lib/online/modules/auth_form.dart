part of '../online_hub_page.dart';

class _AuthForm extends StatefulWidget {
  final ValueChanged<Map<String, dynamic>> onSuccess;
  const _AuthForm({required this.onSuccess});

  @override
  State<_AuthForm> createState() => _AuthFormState();
}

class _AuthFormState extends State<_AuthForm> {
  final internalId = TextEditingController();
  final code = TextEditingController();
  final username = TextEditingController();
  final displayName = TextEditingController();
  final lastName = TextEditingController();
  bool register = true;
  bool busy = false;
  bool codeRequested = false;
  String? error;

  @override
  void dispose() {
    internalId.dispose();
    code.dispose();
    username.dispose();
    displayName.dispose();
    lastName.dispose();
    super.dispose();
  }

  String get _normalizedId => internalId.text.trim().replaceAll(RegExp(r'\s+'), ' ');

  Future<void> _requestCode() async {
    FocusScope.of(context).unfocus();
    if (_normalizedId.isEmpty) {
      setState(() => error = 'Введи PlyrGram ID, который выдал бот.');
      return;
    }
    setState(() { busy = true; error = null; });
    try {
      await PlyrgramApi.request(
        '/auth/code/request',
        method: 'POST',
        auth: false,
        body: {'internal_id': _normalizedId},
      );
      if (!mounted) return;
      setState(() {
        codeRequested = true;
        code.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Код отправлен ботом PlyrGram. Он действует 5 минут.')),
      );
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (!codeRequested) {
      await _requestCode();
      return;
    }
    if (!RegExp(r'^\d{5}$').hasMatch(code.text.trim())) {
      setState(() => error = 'Введи пятизначный код из сообщения бота.');
      return;
    }
    if (register) {
      final name = username.text.trim().toLowerCase();
      if (!RegExp(r'^[a-zA-Z0-9_]{3,32}$').hasMatch(name)) {
        setState(() => error = 'Имя пользователя: 3–32 символа, латинские буквы, цифры или _.');
        return;
      }
      if (displayName.text.trim().isEmpty) {
        setState(() => error = 'Введи имя для профиля.');
        return;
      }
    }

    setState(() { busy = true; error = null; });
    try {
      final data = await PlyrgramApi.request(
        register ? '/auth/register/complete' : '/auth/code/verify',
        method: 'POST',
        auth: false,
        body: {
          'internal_id': _normalizedId,
          'code': code.text.trim(),
          if (register) 'username': username.text.trim(),
          if (register) 'display_name': [displayName.text.trim(), lastName.text.trim()]
              .where((part) => part.isNotEmpty).join(' '),
        },
      );
      widget.onSuccess(data);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _switchMode() {
    setState(() {
      register = !register;
      codeRequested = false;
      code.clear();
      error = null;
    });
  }

  @override
  Widget build(BuildContext context) => Card(
    color: _onlinePanel,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(register ? 'Создать аккаунт' : 'Войти в PlyrGram',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 19)),
        const SizedBox(height: 6),
        Text(register
          ? 'Получи личный PlyrGram ID у бота. Затем подтверди его кодом и создай профиль.'
          : 'Введи свой PlyrGram ID. Бот отправит одноразовый код для входа.',
          style: const TextStyle(color: _onlineMuted, fontSize: 13)),
        const SizedBox(height: 10),
        TextField(
          controller: internalId,
          enabled: !codeRequested && !busy,
          keyboardType: TextInputType.text,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'PlyrGram ID',
            hintText: '+7 000 123456',
            prefixIcon: Icon(Icons.badge_outlined),
          ),
        ),
        if (register) ...[
          const SizedBox(height: 8),
          TextField(
            controller: displayName,
            enabled: !busy,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Имя'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: lastName,
            enabled: !busy,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Фамилия (необязательно)'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: username,
            enabled: !busy,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Имя пользователя', prefixText: '@'),
          ),
        ],
        if (codeRequested) ...[
          const SizedBox(height: 8),
          TextField(
            controller: code,
            enabled: !busy,
            keyboardType: TextInputType.number,
            maxLength: 5,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Код из бота',
              hintText: '12345',
              prefixIcon: Icon(Icons.lock_outline_rounded),
              counterText: '',
            ),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: busy ? null : () => setState(() { codeRequested = false; code.clear(); error = null; }),
            child: const Text('Изменить PlyrGram ID'),
          ),
        ],
        if (error != null) Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(error!, style: const TextStyle(color: Colors.orangeAccent)),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: busy ? null : (codeRequested ? _submit : _requestCode),
          style: FilledButton.styleFrom(backgroundColor: _onlineViolet),
          child: busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : Text(codeRequested ? (register ? 'Создать аккаунт' : 'Войти') : 'Получить код'),
        ),
        TextButton(
          onPressed: busy ? null : _switchMode,
          child: Text(register ? 'Уже есть аккаунт? Войти' : 'Создать новый аккаунт'),
        ),
        const SizedBox(height: 4),
        const Text(
          'Код действует 5 минут. Не сообщай его другим людям. PlyrGram ID — внутренний идентификатор приложения, а не номер телефона.',
          style: TextStyle(color: _onlineMuted, fontSize: 11),
          textAlign: TextAlign.center,
        ),
      ]),
    ),
  );
}
