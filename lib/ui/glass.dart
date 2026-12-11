import 'dart:math' as math;
import 'dart:ui';

import 'package:material_ui/material_ui.dart';

/// Rose glass design system (Update 10).
///
/// Deep midnight/indigo base, rose + cyan aurora glow, translucent glass
/// surfaces with hairline light borders. Blur is used only on key floating
/// surfaces (header pill, composer, bottom nav, dialogs); list cards use a
/// fake-glass gradient so scrolling stays at 60fps on low-end phones.
abstract final class RoseColors {
  static const midnight = Color(0xFF070B18);
  static const indigoDeep = Color(0xFF101736);
  static const indigo = Color(0xFF6366F1);
  static const violet = Color(0xFFA78BFA);
  static const rose = Color(0xFFF472B6);
  static const roseDeep = Color(0xFFE11D63);
  static const cyan = Color(0xFF38BDF8);
  static const mint = Color(0xFF34D399);
  static const amber = Color(0xFFFBBF24);
  static const textPrimary = Color(0xFFF1F5F9);
  static const textSecondary = Color(0xFFA5B4CF);
  static const textMuted = Color(0xFF7C8DB0);
}

ThemeData roseGlassTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: RoseColors.indigo,
        brightness: Brightness.dark,
        surface: const Color(0xFF121A33),
      ).copyWith(
        primary: RoseColors.violet,
        secondary: RoseColors.cyan,
        tertiary: RoseColors.rose,
        onSurface: RoseColors.textPrimary,
      );

  OutlineInputBorder inputBorder(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(18),
    borderSide: BorderSide(color: color),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: RoseColors.midnight,
    canvasColor: RoseColors.midnight,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      foregroundColor: RoseColors.textPrimary,
      titleTextStyle: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w700,
        color: RoseColors.textPrimary,
        letterSpacing: 0.2,
      ),
    ),
    cardTheme: CardThemeData(
      color: Colors.white.withValues(alpha: 0.05),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: const Color(0xFF141C38),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white.withValues(alpha: 0.05),
      hintStyle: const TextStyle(color: RoseColors.textMuted),
      border: inputBorder(Colors.white.withValues(alpha: 0.10)),
      enabledBorder: inputBorder(Colors.white.withValues(alpha: 0.10)),
      focusedBorder: inputBorder(RoseColors.violet.withValues(alpha: 0.7)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: RoseColors.indigo,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.white.withValues(alpha: 0.06),
      selectedColor: RoseColors.indigo.withValues(alpha: 0.45),
      side: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      labelStyle: const TextStyle(color: RoseColors.textPrimary),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        backgroundColor: Colors.white.withValues(alpha: 0.04),
        selectedBackgroundColor: RoseColors.indigo.withValues(alpha: 0.45),
        foregroundColor: RoseColors.textSecondary,
        selectedForegroundColor: Colors.white,
        side: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: RoseColors.textSecondary,
      textColor: RoseColors.textPrimary,
    ),
    dividerTheme: DividerThemeData(color: Colors.white.withValues(alpha: 0.08)),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: const Color(0xFF1B2547),
      contentTextStyle: const TextStyle(color: RoseColors.textPrimary),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? Colors.white : null,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? RoseColors.indigo
            : Colors.white.withValues(alpha: 0.12),
      ),
    ),
    textTheme: const TextTheme(
      titleLarge: TextStyle(
        color: RoseColors.textPrimary,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.2,
      ),
      titleMedium: TextStyle(
        color: RoseColors.textPrimary,
        fontWeight: FontWeight.w700,
      ),
      bodyMedium: TextStyle(color: RoseColors.textPrimary, height: 1.4),
      bodySmall: TextStyle(color: RoseColors.textSecondary, height: 1.4),
    ),
  );
}

/// Ambient aurora backdrop: midnight gradient + slowly drifting rose,
/// indigo and cyan glow blobs. Cheap: three radial gradients, one slow
/// controller, isolated in a [RepaintBoundary].
class GlassBackground extends StatefulWidget {
  final Widget child;
  const GlassBackground({super.key, required this.child});

  @override
  State<GlassBackground> createState() => _GlassBackgroundState();
}

class _GlassBackgroundState extends State<GlassBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drift;

  @override
  void initState() {
    super.initState();
    _drift = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 14),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  Widget _blob(Color color, double size, double alpha) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            color.withValues(alpha: alpha),
            color.withValues(alpha: 0),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xFF0D1230),
                  RoseColors.midnight,
                  Color(0xFF05070F),
                ],
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: RepaintBoundary(
            child: AnimatedBuilder(
              animation: _drift,
              builder: (context, _) {
                final t = Curves.easeInOut.transform(_drift.value);
                final sway = math.sin(t * math.pi) * 26;
                return Stack(
                  children: [
                    Positioned(
                      top: -110 + sway * 0.4,
                      left: -70 + sway,
                      child: _blob(RoseColors.roseDeep, 300, 0.20),
                    ),
                    Positioned(
                      top: 150 - sway * 0.5,
                      right: -110 - sway * 0.6,
                      child: _blob(RoseColors.indigo, 340, 0.24),
                    ),
                    Positioned(
                      bottom: -130 + sway * 0.3,
                      left: 40 - sway * 0.5,
                      child: _blob(RoseColors.cyan, 280, 0.12),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}

/// Translucent glass surface. Set [blur] only for floating surfaces;
/// scrolling cards keep the gradient-only fake glass for performance.
class GlassSurface extends StatelessWidget {
  final Widget child;
  final double radius;
  final bool blur;
  final Color? tint;
  final Color? borderColor;
  final EdgeInsetsGeometry? padding;

  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 20,
    this.blur = false,
    this.tint,
    this.borderColor,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final base = tint ?? Colors.white;
    Widget content = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [base.withValues(alpha: 0.10), base.withValues(alpha: 0.04)],
        ),
        border: Border.all(
          color: borderColor ?? Colors.white.withValues(alpha: 0.11),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: padding == null ? child : Padding(padding: padding!, child: child),
    );
    if (blur) {
      content = BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: content,
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: content,
    );
  }
}

/// Gradient icon tile used on feature cards.
class GlassIconTile extends StatelessWidget {
  final IconData icon;
  final List<Color> gradient;
  final double size;

  const GlassIconTile({
    super.key,
    required this.icon,
    required this.gradient,
    this.size = 46,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.34),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradient,
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
        boxShadow: [
          BoxShadow(
            color: gradient.last.withValues(alpha: 0.35),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Icon(icon, color: Colors.white, size: size * 0.52),
    );
  }
}

/// Small status badge (OFFLINE, SERVER ON, LOCKED, ...).
class GlassBadge extends StatelessWidget {
  final String label;
  final Color color;
  final Color? foreground;

  const GlassBadge({
    super.key,
    required this.label,
    required this.color,
    this.foreground,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
          color: foreground ?? const Color(0xFF0B1020),
        ),
      ),
    );
  }
}
