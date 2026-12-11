import 'package:material_ui/material_ui.dart';

import '../../services/action_safety.dart';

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
      backgroundColor: const Color(0xFF131A2B),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Row(
        children: [
          Icon(Icons.shield_rounded, color: Color(0xFFF59E0B), size: 22),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Rose ko permission chahiye',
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
            'Tap karo ya bolkar "haan" / "nahi" kaho. '
            '60 second me jawab nahi diya to Rose khud mana kar degi.',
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
