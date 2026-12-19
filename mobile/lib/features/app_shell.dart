part of '../main.dart';

class PlyrGramApp extends StatelessWidget {
  const PlyrGramApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PlyrGram',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        scaffoldBackgroundColor: ink,
        colorScheme: ColorScheme.fromSeed(
          seedColor: violet,
          brightness: Brightness.light,
          surface: panel,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: ink,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
        ),
      ),
      home: const AuthGate(),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool checking = true;
  bool authenticated = false;

  @override
  void initState() {
    super.initState();
    PlyrgramApi.sessionActive.addListener(_onSessionChanged);
    _restoreSession();
  }

  @override
  void dispose() {
    PlyrgramApi.sessionActive.removeListener(_onSessionChanged);
    PlyrgramApi.sessionActive.removeListener(PushNotifications.onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    if (mounted && !checking) {
      setState(() => authenticated = PlyrgramApi.sessionActive.value);
    }
  }

  Future<void> _restoreSession() async {
    var valid = false;
    try {
      if (await PlyrgramApi.token != null) {
        await PlyrgramApi.request('/me');
        valid = true;
      }
    } catch (_) {
      // Keep local token for retry, but never show authenticated screens
      // until the backend confirms that the session is still valid.
    }
    if (valid) PlyrgramApi.sessionActive.value = true;
    if (mounted) setState(() { authenticated = valid; checking = false; });
  }

  void _authenticated() {
    if (mounted) setState(() => authenticated = true);
  }

  @override
  Widget build(BuildContext context) {
    if (checking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator(color: violet)));
    }
    if (!authenticated) {
      return OnlineHubPage(onAuthenticated: _authenticated);
    }
    return const MainShell();
  }
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int selected = 1;
  final pages = const [
    ContactsPage(),
    OnlineHubPage(),
    SettingsPage(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.025, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          child: KeyedSubtree(
            key: ValueKey(selected),
            child: pages[selected],
          ),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        height: 70,
        backgroundColor: const Color(0xFF171B25),
        indicatorColor: violet.withValues(alpha: .20),
        selectedIndex: selected,
        onDestinationSelected: (index) {
          if (index != selected) {
            setState(() => selected = index);
          }
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.people_alt_outlined),
            selectedIcon: Icon(Icons.people_alt_rounded),
            label: 'Контакты',
          ),
          NavigationDestination(
            icon: Icon(Icons.chat_bubble_outline_rounded),
            selectedIcon: Icon(Icons.chat_bubble_rounded),
            label: 'Чаты',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'Настройки',
          ),
        ],
      ),
    );
  }
}
