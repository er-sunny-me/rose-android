import 'package:material_ui/material_ui.dart';

import '../../services/action_safety.dart';
import '../glass.dart';

/// Confirm card shown before a confirm-tier action runs. It states exactly
/// what Rose is about to do and why approval is needed. Resolves true only
/// when the user taps Allow; Deny and dismissal resolve false.
class ConfirmActionDialog extends StatelessWidget {
  final SafetyDecision decision;

  const ConfirmActionDialog({super.key, required this.decision});

  static Future<bool> show(
    BuildContext context,
    SafetyDecision decision,
  ) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ConfirmActionDialog(decision: decision),
    );
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF161E3D),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(26),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
      ),
      title: const Row(
        children: [
          Icon(Icons.shield_rounded, color: RoseColors.amber, size: 22),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Rose needs your permission',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            decision.summary,
            style: const TextStyle(
              fontSize: 15,
              height: 1.4,
              color: Color(0xFFE2E8F0),
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            decision.reason,
            style: const TextStyle(
              fontSize: 13,
              height: 1.4,
              color: Color(0xFF94A3B8),
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Tap, or say "yes" / "no" out loud. '
            'If you do not respond within 60 seconds, Rose will deny it automatically.',
            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text(
            'Deny',
            style: TextStyle(
              color: Color(0xFFEF4444),
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Allow'),
        ),
      ],
    );
  }
}
