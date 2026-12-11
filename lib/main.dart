import 'package:material_ui/material_ui.dart';

import 'state/agent_controller.dart';
import 'ui/glass.dart';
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
      theme: roseGlassTheme(),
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
      final allowed = await ConfirmActionDialog.show(context, pending.decision);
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
            onOpenMemory: () => setState(() => _tabIndex = 1),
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
            body: IndexedStack(index: _tabIndex, children: screens),
            bottomNavigationBar: _tabIndex == 0
                ? null
                : _GlassBottomNav(
                    selectedIndex: _tabIndex,
                    permissionsReady: _controller.permissions.coreReady,
                    hasApiKey: _controller.settings.apiKey.trim().isNotEmpty,
                    onSelected: (idx) {
                      setState(() => _tabIndex = idx);
                      if (idx == 1) _controller.refreshMemoryData();
                      if (idx == 2) _controller.refreshPermissions();
                    },
                  ),
          ),
        );
      },
    );
  }
}

/// Floating glass bottom navigation (Update 10): blurred pill with a
/// gradient selected indicator. Labels/icons match the previous bar.
class _GlassBottomNav extends StatelessWidget {
  final int selectedIndex;
  final bool permissionsReady;
  final bool hasApiKey;
  final ValueChanged<int> onSelected;

  const _GlassBottomNav({
    required this.selectedIndex,
    required this.permissionsReady,
    required this.hasApiKey,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final items =
        <({IconData icon, IconData selectedIcon, String label, bool badge})>[
          (
            icon: Icons.graphic_eq_rounded,
            selectedIcon: Icons.graphic_eq_rounded,
            label: 'Voice Agent',
            badge: false,
          ),
          (
            icon: Icons.psychology_rounded,
            selectedIcon: Icons.psychology_rounded,
            label: 'Memory',
            badge: false,
          ),
          (
            icon: Icons.shield_outlined,
            selectedIcon: Icons.shield_rounded,
            label: 'Permissions',
            badge: !permissionsReady,
          ),
          (
            icon: Icons.tune_rounded,
            selectedIcon: Icons.tune_rounded,
            label: 'Settings',
            badge: !hasApiKey,
          ),
        ];

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: GlassSurface(
          radius: 999,
          blur: true,
          padding: const EdgeInsets.all(6),
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: _navItem(
                    items[i],
                    i == selectedIndex,
                    () => onSelected(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _navItem(
    ({IconData icon, IconData selectedIcon, String label, bool badge}) item,
    bool selected,
    VoidCallback onTap,
  ) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            gradient: selected
                ? const LinearGradient(
                    colors: [RoseColors.violet, RoseColors.indigo],
                  )
                : null,
            boxShadow: selected
                ? const [
                    BoxShadow(
                      color: Color(0x556366F1),
                      blurRadius: 14,
                      offset: Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Badge(
                isLabelVisible: item.badge,
                child: Icon(
                  selected ? item.selectedIcon : item.icon,
                  size: 22,
                  color: selected ? Colors.white : RoseColors.textSecondary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? Colors.white : RoseColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
