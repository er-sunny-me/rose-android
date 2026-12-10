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
                        'Rose ko poora mobile control karne ke liye ye permissions chahiye.',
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
                        ? 'Wi-Fi, Mobile Data, Bluetooth, Dark Mode, Force-Stop & Hardware Input active bina Root/Shizuku ke!'
                        : (controller.adbPortOpen
                            ? 'Port 5555 ON hai! Neeche "Connect & Authorize" dabakar phone ke "Allow USB debugging?" popup mein Always allow OK karein.${controller.adbStatusNote != null ? "\nStatus: ${controller.adbStatusNote}" : ""}'
                            : 'PC se USB wire lagakar "enable_adb_deep_access.bat" chalayein, phir yahan Connect dabake "Always allow" accept karein.'),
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
                            final res =
                                await controller.grantSelfDeepPermissions();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(res['ok'] == true
                                      ? 'Deep permissions granted!'
                                      : 'Grant error: ${res['error']}'),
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
              label: const Text('Grant Mic, Contacts, Call & Notification Popups'),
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
              subtitle: 'Real-time voice-to-voice conversation ke liye.',
              granted: p.microphone,
              icon: Icons.mic_rounded,
              actionLabel: 'Grant',
              onAction: controller.requestRuntimePermissions,
            ),
            _permTile(
              title: 'Camera (Live Vision)',
              subtitle:
                  'Live camera stream se cheezein, documents aur QR dekhne ke liye.',
              granted: p.camera,
              icon: Icons.videocam_rounded,
              actionLabel: 'Grant',
              onAction: controller.requestRuntimePermissions,
            ),
            _permTile(
              title: 'Accessibility Service (Screen & Touch)',
              subtitle:
                  'Screen dekhne, tap, swipe, scroll aur type karne ke liye required.',
              granted: p.accessibility,
              icon: Icons.accessibility_new_rounded,
              actionLabel: 'Open Settings',
              onAction: () => controller.openPermissionSettings('accessibility'),
            ),
            _permTile(
              title: 'Power Button Hold (Default Assistant)',
              subtitle:
                  'Power button 1s hold (ya earbuds/corner swipe) se Rose auto-wake & voice start karne ke liye.',
              granted: p.defaultAssistant,
              icon: Icons.power_settings_new_rounded,
              actionLabel: 'Set Default',
              onAction: controller.requestDefaultAssistantRole,
            ),
            _permTile(
              title: 'Exact Alarms & Reminders',
              subtitle:
                  'Scheduled 1m/2m reminders aur cron jobs exact time par chalane ke liye.',
              granted: p.exactAlarm,
              icon: Icons.alarm_on_rounded,
              actionLabel: 'Allow',
              onAction: () => controller.openPermissionSettings('exact_alarm'),
            ),
            _permTile(
              title: 'Write Secure Settings (ADB Grant)',
              subtitle:
                  'Location, Accessibility, aur system toggles direct manage karne ke liye.',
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
              subtitle:
                  'Vivo/Android background mein Rose ko kill na kare iske liye Battery Unrestricted allow karein.',
              granted: p.batteryUnrestricted,
              icon: Icons.battery_saver_rounded,
              actionLabel: 'Unrestrict',
              onAction: () =>
                  controller.openPermissionSettings('battery_optimization'),
            ),
            _permTile(
              title: 'Autostart & High Background Power (Vivo)',
              subtitle:
                  'Screen off ke baad bhi wake word & mic chalu rakhne ke liye High Background Power Allow ON karein.',
              granted: p.batteryUnrestricted,
              icon: Icons.bolt_rounded,
              actionLabel: 'Allow ON',
              onAction: () => controller.openPermissionSettings('high_power'),
            ),
            _permTile(
              title: 'Display Over Other Apps',
              subtitle:
                  'Doosre apps use karte waqt floating Agent HUD + Stop button dikhane ke liye.',
              granted: p.overlay,
              icon: Icons.picture_in_picture_alt_rounded,
              actionLabel: 'Allow',
              onAction: () => controller.openPermissionSettings('overlay'),
            ),
            _permTile(
              title: 'Notification Access',
              subtitle:
                  'Incoming messages/notifications padhne aur voice se reply karne ke liye.',
              granted: p.notificationListener,
              icon: Icons.notifications_active_rounded,
              actionLabel: 'Allow',
              onAction: () =>
                  controller.openPermissionSettings('notification_listener'),
            ),
            _permTile(
              title: 'Contacts & Phone Calls',
              subtitle: 'Naam bolkar call ya WhatsApp/SMS karne ke liye.',
              granted: p.contacts && p.callPhone,
              icon: Icons.call_rounded,
              actionLabel: 'Grant',
              onAction: controller.requestRuntimePermissions,
            ),
            _permTile(
              title: 'Modify System Settings',
              subtitle: 'Screen brightness control karne ke liye.',
              granted: p.writeSettings,
              icon: Icons.brightness_6_rounded,
              actionLabel: 'Allow',
              onAction: () =>
                  controller.openPermissionSettings('write_settings'),
            ),
            _permTile(
              title: 'Do Not Disturb Access',
              subtitle: 'Phone ko Silent / Vibrate / Normal karne ke liye.',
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
              color: (granted
                      ? const Color(0xFF10B981)
                      : const Color(0xFF64748B))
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
