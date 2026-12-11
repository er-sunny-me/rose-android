import 'package:material_ui/material_ui.dart';

import '../../state/agent_controller.dart';

class PermissionsScreen extends StatelessWidget {
  final AgentController controller;

  const PermissionsScreen({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final p = controller.permissions;

    return SafeArea(
      child: RefreshIndicator(
        onRefresh: controller.refreshPermissions,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Device Control Setup',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Rose needs these permissions to fully control your phone.',
                        style: TextStyle(
                          fontSize: 13,
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: controller.refreshPermissions,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // Local ADB Deep Access Card (Zero Extra App)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: controller.adbAuthorized
                    ? const Color(0xFF0A2620)
                    : const Color(0xFF0F1C2E),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: controller.adbAuthorized
                      ? const Color(0xFF10B981).withValues(alpha: 0.75)
                      : const Color(0xFF38BDF8).withValues(alpha: 0.45),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        controller.adbAuthorized
                            ? Icons.verified_rounded
                            : Icons.terminal_rounded,
                        color: controller.adbAuthorized
                            ? const Color(0xFF34D399)
                            : const Color(0xFF38BDF8),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          controller.adbAuthorized
                              ? 'Local ADB Deep Access: ACTIVE'
                              : (controller.adbPortOpen
                                    ? 'Local ADB Port 5555 Open (Authorize Needed)'
                                    : 'Local ADB Deep Access (127.0.0.1:5555)'),
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color: controller.adbAuthorized
                                ? const Color(0xFF6EE7B7)
                                : Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    controller.adbAuthorized
                        ? 'Wi-Fi, Mobile Data, Bluetooth, Dark Mode, Force-Stop & Hardware Input are active — no Root/Shizuku needed!'
                        : (controller.adbPortOpen
                              ? 'Port 5555 is ON! Tap "Connect & Authorize" below, then choose Always allow in the phone "Allow USB debugging?" popup.${controller.adbStatusNote != null ? "\nStatus: ${controller.adbStatusNote}" : ""}'
                              : 'Connect a USB cable from your PC, run "enable_adb_deep_access.bat", then tap Connect here and accept "Always allow".'),
                    style: TextStyle(
                      fontSize: 12,
                      color: controller.adbAuthorized
                          ? const Color(0xFFA7F3D0)
                          : const Color(0xFF94A3B8),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: controller.adbAuthorized
                              ? FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF059669),
                                  foregroundColor: Colors.white,
                                )
                              : null,
                          onPressed: () async {
                            final res = await controller.connectLocalAdb();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    res['ok'] == true
                                        ? 'Local ADB Connected & Authorized!'
                                        : 'Connect failed: ${res['error'] ?? 'Run adb tcpip 5555 via USB first'}',
                                  ),
                                ),
                              );
                            }
                          },
                          icon: Icon(
                            controller.adbAuthorized
                                ? Icons.check_circle_rounded
                                : Icons.usb_rounded,
                            size: 17,
                          ),
                          label: Text(
                            controller.adbAuthorized
                                ? 'ADB Connected'
                                : 'Connect & Authorize',
                          ),
                        ),
                      ),
                      if (controller.adbAuthorized) ...[
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: () async {
                            final res = await controller
                                .grantSelfDeepPermissions();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    res['ok'] == true
                                        ? 'Deep permissions granted!'
                                        : 'Grant error: ${res['error']}',
                                  ),
                                ),
                              );
                            }
                          },
                          child: const Text('Grant Self'),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: controller.requestRuntimePermissions,
              icon: const Icon(Icons.verified_user_rounded),
              label: const Text(
                'Grant Mic, Contacts, Call & Notification Popups',
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'CORE PERMISSIONS',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.0,
                color: Color(0xFF64748B),
              ),
            ),
            const SizedBox(height: 8),
            _permTile(
              title: 'Microphone',
              subtitle: 'For real-time voice-to-voice conversation.',
              granted: p.microphone,
              icon: Icons.mic_rounded,
              actionLabel: 'Grant',
              onAction: controller.requestRuntimePermissions,
            ),
            _permTile(
              title: 'Camera (Live Vision)',
              subtitle: 'To see objects, documents and QR codes via the live camera stream.',
              granted: p.camera,
              icon: Icons.videocam_rounded,
              actionLabel: 'Grant',
              onAction: controller.requestRuntimePermissions,
            ),
            _permTile(
              title: 'Accessibility Service (Screen & Touch)',
              subtitle: 'Required to see the screen and to tap, swipe, scroll and type.',
              granted: p.accessibility,
              icon: Icons.accessibility_new_rounded,
              actionLabel: 'Open Settings',
              onAction: () =>
                  controller.openPermissionSettings('accessibility'),
            ),
            _permTile(
              title: 'Power Button Hold (Default Assistant)',
              subtitle: 'To auto-wake Rose and start voice by holding the power button for 1s (or via earbuds/corner swipe).',
              granted: p.defaultAssistant,
              icon: Icons.power_settings_new_rounded,
              actionLabel: 'Set Default',
              onAction: controller.requestDefaultAssistantRole,
            ),
            _permTile(
              title: 'Exact Alarms & Reminders',
              subtitle: 'To run scheduled 1m/2m reminders and cron jobs at the exact time.',
              granted: p.exactAlarm,
              icon: Icons.alarm_on_rounded,
              actionLabel: 'Allow',
              onAction: () => controller.openPermissionSettings('exact_alarm'),
            ),
            _permTile(
              title: 'Write Secure Settings (ADB Grant)',
              subtitle: 'To directly manage Location, Accessibility and system toggles.',
              granted: p.writeSecureSettings,
              icon: Icons.security_rounded,
              actionLabel: 'Grant via ADB',
              onAction: controller.grantSelfDeepPermissions,
            ),
            const SizedBox(height: 16),
            const Text(
              'FULL CONTROL & BACKGROUND HUD',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.0,
                color: Color(0xFF64748B),
              ),
            ),
            const SizedBox(height: 8),
            _permTile(
              title: 'Battery Unrestricted (No Background Kill)',
              subtitle: 'Allow Battery Unrestricted so Vivo/Android does not kill Rose in the background.',
              granted: p.batteryUnrestricted,
              icon: Icons.battery_saver_rounded,
              actionLabel: 'Unrestrict',
              onAction: () =>
                  controller.openPermissionSettings('battery_optimization'),
            ),
            _permTile(
              title: 'Autostart & High Background Power (Vivo)',
              subtitle: 'Turn High Background Power Allow ON to keep the wake word & mic running even after the screen turns off.',
              granted: p.batteryUnrestricted,
              icon: Icons.bolt_rounded,
              actionLabel: 'Allow ON',
              onAction: () => controller.openPermissionSettings('high_power'),
            ),
            _permTile(
              title: 'Display Over Other Apps',
              subtitle: 'To show the floating Agent HUD + Stop button while you use other apps.',
              granted: p.overlay,
              icon: Icons.picture_in_picture_alt_rounded,
              actionLabel: 'Allow',
              onAction: () => controller.openPermissionSettings('overlay'),
            ),
            _permTile(
              title: 'Notification Access',
              subtitle:
                  'To read incoming messages/notifications and reply by voice.',
              granted: p.notificationListener,
              icon: Icons.notifications_active_rounded,
              actionLabel: 'Allow',
              onAction: () =>
                  controller.openPermissionSettings('notification_listener'),
            ),
            _permTile(
              title: 'Contacts & Phone Calls',
              subtitle: 'To call or send WhatsApp/SMS by saying a name.',
              granted: p.contacts && p.callPhone,
              icon: Icons.call_rounded,
              actionLabel: 'Grant',
              onAction: controller.requestRuntimePermissions,
            ),
            _permTile(
              title: 'Modify System Settings',
              subtitle: 'To control screen brightness.',
              granted: p.writeSettings,
              icon: Icons.brightness_6_rounded,
              actionLabel: 'Allow',
              onAction: () =>
                  controller.openPermissionSettings('write_settings'),
            ),
            _permTile(
              title: 'Do Not Disturb Access',
              subtitle: 'To set the phone to Silent / Vibrate / Normal.',
              granted: p.dndPolicy,
              icon: Icons.do_not_disturb_on_rounded,
              actionLabel: 'Allow',
              onAction: () => controller.openPermissionSettings('dnd'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _permTile({
    required String title,
    required String subtitle,
    required bool granted,
    required IconData icon,
    required String actionLabel,
    required VoidCallback onAction,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF131A2B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: granted
              ? const Color(0xFF10B981).withValues(alpha: 0.45)
              : const Color(0xFF283548),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color:
                  (granted ? const Color(0xFF10B981) : const Color(0xFF64748B))
                      .withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              icon,
              color: granted
                  ? const Color(0xFF34D399)
                  : const Color(0xFF94A3B8),
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF94A3B8),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (granted)
            const Chip(
              label: Text('Ready', style: TextStyle(fontSize: 11.5)),
              backgroundColor: Color(0xFF064E3B),
              side: BorderSide.none,
            )
          else
            OutlinedButton(
              onPressed: onAction,
              child: Text(actionLabel, style: const TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }
}
