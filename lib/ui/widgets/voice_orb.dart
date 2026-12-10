import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../../models/agent_models.dart';

class VoiceOrb extends StatefulWidget {
  final AgentSessionState state;
  final double micAmplitude;
  final double speakerAmplitude;
  final VoidCallback onTap;

  const VoiceOrb({
    super.key,
    required this.state,
    required this.micAmplitude,
    required this.speakerAmplitude,
    required this.onTap,
  });

  @override
  State<VoiceOrb> createState() => _VoiceOrbState();
}

class _VoiceOrbState extends State<VoiceOrb>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  Color _primaryColor() {
    switch (widget.state) {
      case AgentSessionState.listening:
        return const Color(0xFF10B981);
      case AgentSessionState.speaking:
        return const Color(0xFF38BDF8);
      case AgentSessionState.acting:
        return const Color(0xFFF59E0B);
      case AgentSessionState.connecting:
        return const Color(0xFFA78BFA);
      case AgentSessionState.error:
        return const Color(0xFFEF4444);
      case AgentSessionState.idle:
        return const Color(0xFF64748B);
    }
  }

  IconData _centerIcon() {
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
    final color = _primaryColor();
    final activeAmp = widget.state == AgentSessionState.speaking
        ? widget.speakerAmplitude
        : widget.micAmplitude;
    final isActive = widget.state != AgentSessionState.idle &&
        widget.state != AgentSessionState.error;

    return GestureDetector(
      onTap: widget.onTap,
      child: AnimatedBuilder(
        animation: _pulseController,
        builder: (context, _) {
          final wave = isActive
              ? math.sin(_pulseController.value * math.pi * 2) * 0.04
              : 0.0;
          final scale = 1.0 + (activeAmp * 0.22) + wave;
          final outerSize = 152.0 * scale;

          return SizedBox(
            width: 196,
            height: 196,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (isActive)
                  Container(
                    width: outerSize + 24,
                    height: outerSize + 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color.withValues(alpha: 0.09 + activeAmp * 0.14),
                    ),
                  ),
                Container(
                  width: outerSize,
                  height: outerSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        color.withValues(alpha: 0.35),
                        color.withValues(alpha: 0.08),
                      ],
                    ),
                    border: Border.all(
                      color: color.withValues(alpha: 0.65),
                      width: 1.8,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: color.withValues(alpha: isActive ? 0.38 : 0.14),
                        blurRadius: isActive ? 28 : 12,
                        spreadRadius: isActive ? 4 : 0,
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        color,
                        color.withValues(alpha: 0.72),
                      ],
                    ),
                  ),
                  child: Icon(
                    _centerIcon(),
                    color: Colors.white,
                    size: 40,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
