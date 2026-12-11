import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../models/agent_models.dart';
import '../glass.dart';

/// Premium glowing orb (Update 10): thin outer ring, breathing gradient
/// core, soft halo. Colour follows session state; amber when offline.
/// Tap starts/stops the voice session.
class VoiceOrb extends StatefulWidget {
  final AgentSessionState state;
  final double micAmplitude;
  final double speakerAmplitude;
  final VoidCallback onTap;
  final bool offline;
  final double size;

  const VoiceOrb({
    super.key,
    required this.state,
    required this.micAmplitude,
    required this.speakerAmplitude,
    required this.onTap,
    this.offline = false,
    this.size = 210,
  });

  @override
  State<VoiceOrb> createState() => _VoiceOrbState();
}

class _VoiceOrbState extends State<VoiceOrb>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breath;

  @override
  void initState() {
    super.initState();
    _breath = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  List<Color> _gradient() {
    if (widget.offline) {
      return const [Color(0xFFFBBF24), Color(0xFFF97316), Color(0xFFB45309)];
    }
    switch (widget.state) {
      case AgentSessionState.listening:
        return const [Color(0xFF34D399), Color(0xFF38BDF8), RoseColors.indigo];
      case AgentSessionState.speaking:
        return const [Color(0xFF7DD3FC), Color(0xFFC4B5FD), Color(0xFFF9A8D4)];
      case AgentSessionState.acting:
        return const [Color(0xFFFBBF24), RoseColors.rose, RoseColors.violet];
      case AgentSessionState.connecting:
        return const [RoseColors.violet, RoseColors.indigo, RoseColors.cyan];
      case AgentSessionState.error:
        return const [Color(0xFFEF4444), Color(0xFF991B1B), Color(0xFF450A0A)];
      case AgentSessionState.idle:
        return const [Color(0xFF67E8F9), Color(0xFFA5B4FC), Color(0xFFF9A8D4)];
    }
  }

  IconData _centerIcon() {
    if (widget.offline) return Icons.airplanemode_active_rounded;
    switch (widget.state) {
      case AgentSessionState.listening:
        return Icons.mic_rounded;
      case AgentSessionState.speaking:
        return Icons.graphic_eq_rounded;
      case AgentSessionState.acting:
        return Icons.bolt_rounded;
      case AgentSessionState.connecting:
        return Icons.sync_rounded;
      case AgentSessionState.error:
        return Icons.error_outline_rounded;
      case AgentSessionState.idle:
        return Icons.power_settings_new_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = _gradient();
    final glow = colors[1];
    final activeAmp = widget.state == AgentSessionState.speaking
        ? widget.speakerAmplitude
        : widget.micAmplitude;
    final isActive =
        widget.state != AgentSessionState.idle &&
        widget.state != AgentSessionState.error;

    return Semantics(
      button: true,
      label: isActive ? 'Stop voice session' : 'Start voice session',
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedBuilder(
          animation: _breath,
          builder: (context, _) {
            final t = Curves.easeInOut.transform(_breath.value);
            // Gentle breathing always; amplitude adds live energy.
            final breath = 1.0 + (t - 0.5) * (isActive ? 0.07 : 0.045);
            final scale = breath + activeAmp.clamp(0.0, 1.0) * 0.16;
            final haloAlpha =
                (isActive ? 0.30 : 0.18) + t * 0.08 + activeAmp * 0.15;

            return SizedBox(
              width: widget.size,
              height: widget.size,
              child: Transform.scale(
                scale: widget.size / 210,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // Ambient halo.
                    Container(
                      width: 196 * scale,
                      height: 196 * scale,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            glow.withValues(alpha: haloAlpha.clamp(0.0, 0.6)),
                            glow.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                    // Thin outer ring.
                    Container(
                      width: 168 * scale,
                      height: 168 * scale,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.16),
                        ),
                      ),
                    ),
                    // Second faint ring, counter-breathing.
                    Container(
                      width: 148 * (2 - scale) * 0.99,
                      height: 148 * (2 - scale) * 0.99,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: glow.withValues(alpha: 0.28)),
                      ),
                    ),
                    // Gradient core.
                    Container(
                      width: 118 * scale,
                      height: 118 * scale,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: colors,
                        ),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.35),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: glow.withValues(
                              alpha: isActive ? 0.55 : 0.38,
                            ),
                            blurRadius: 36,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          // Glass highlight.
                          Positioned(
                            top: 14,
                            left: 22,
                            child: Container(
                              width: 44,
                              height: 26,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(999),
                                gradient: RadialGradient(
                                  colors: [
                                    Colors.white.withValues(alpha: 0.45),
                                    Colors.white.withValues(alpha: 0),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (widget.state != AgentSessionState.idle ||
                              widget.offline)
                            Icon(
                              _centerIcon(),
                              color: Colors.white,
                              size: 42,
                              shadows: const [
                                Shadow(color: Colors.black26, blurRadius: 8),
                              ],
                            ),
                        ],
                      ),
                    ),
                    // Orbiting spark while active.
                    if (isActive)
                      Transform.translate(
                        offset: Offset(
                          math.cos(_breath.value * math.pi * 2) * 84,
                          math.sin(_breath.value * math.pi * 2) * 84,
                        ),
                        child: Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white,
                            boxShadow: [
                              BoxShadow(
                                color: glow.withValues(alpha: 0.9),
                                blurRadius: 10,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
