import 'package:material_ui/material_ui.dart';
import 'state/agent_controller.dart';
import 'ui/screens/agent_home_screen.dart';
import 'ui/screens/memory_screen.dart';
import 'ui/screens/permissions_screen.dart';
import 'ui/screens/settings_screen.dart';
import 'ui/widgets/confirm_action_dialog.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const RoseAgentApp());
}

class RoseAgentApp extends StatelessWidget {
  const RoseAgentApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Rose Agent',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0B0F19),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF38BDF8),
          brightness: Brightness.dark,
          surface: const Color(0xFF131A2B),
        ),
        navigationBarTheme: const NavigationBarThemeData(
          backgroundColor: Color(0xFF0F1524),
          indicatorColor: Color(0xFF1E3A5F),
        ),
      ),
      home: const MainShell(),
    );
  }
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  late final AgentController _controller;
  int _tabIndex = 0;
  bool _confirmDialogOpen = false;

  @override
  void initState() {
    super.initState();
    _controller = AgentController();
    _controller.addListener(_maybeShowConfirmCard);
    WidgetsBinding.instance.addObserver(this);
  }

  void _maybeShowConfirmCard() {
    final pending = _controller.pendingConfirmation;
    if (pending == null || _confirmDialogOpen || !mounted) return;
    _confirmDialogOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _confirmDialogOpen = false;
        return;
      }
      final allowed =
          await ConfirmActionDialog.show(context, pending.decision);
      _confirmDialogOpen = false;
      // The controller may have already timed out and moved on; resolving
      // a completed pending confirmation is a no-op.
      pending.resolve(allowed);
      _maybeShowConfirmCard();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _controller.refreshPermissions();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_maybeShowConfirmCard);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final screens = [
          AgentHomeScreen(
            controller: _controller,
            onOpenPermissions: () => setState(() => _tabIndex = 2),
            onOpenSettings: () => setState(() => _tabIndex = 3),
          ),
          MemoryScreen(controller: _controller),
          PermissionsScreen(controller: _controller),
          SettingsScreen(controller: _controller),
        ];

        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              _controller.moveToBackground();
            }
          },
          child: Scaffold(
            body: IndexedStack(
              index: _tabIndex,
              children: screens,
            ),
            bottomNavigationBar: NavigationBar(
              selectedIndex: _tabIndex,
              onDestinationSelected: (idx) {
                setState(() => _tabIndex = idx);
                if (idx == 1) _controller.refreshMemoryData();
                if (idx == 2) _controller.refreshPermissions();
              },
              destinations: [
                const NavigationDestination(
                  icon: Icon(Icons.graphic_eq_rounded),
                  label: 'Voice Agent',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.psychology_rounded),
                  label: 'Memory',
                ),
                NavigationDestination(
                  icon: Badge(
                    isLabelVisible: !_controller.permissions.coreReady,
                    child: const Icon(Icons.shield_outlined),
                  ),
                  selectedIcon: const Icon(Icons.shield_rounded),
                  label: 'Permissions',
                ),
                NavigationDestination(
                  icon: Badge(
                    isLabelVisible: _controller.settings.apiKey.trim().isEmpty,
                    child: const Icon(Icons.tune_rounded),
                  ),
                  label: 'Settings',
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
