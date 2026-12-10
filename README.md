# Rose Android (`rose_agent`)

Rose Android is a voice-first, on-device Android AI assistant built with **Flutter** and **native Kotlin**, featuring hands-free `"Hey Rose"` wake word detection, real-time Gemini Live voice/camera streaming, Accessibility UI automation, local SQLite vector memory, routines, and an optional LAN bridge to [rose-pc](https://github.com/er-sunny-me/rose-pc).

---

## Key Capabilities

- **Real-Time Voice & Wake Word**
  - On-device `"Hey Rose"` ONNX wake-word detection (`HeyRoseWakeWordEngine.kt` + `onnxruntime-android`)
  - Full-duplex live audio capture & playback (`LiveAudioEngine.kt` + `GeminiLiveClient`)
  - Text/tool fallback via `InceptionClient` (`mercury-3`) and web research (`ResearchService`)
- **Android System Integration**
  - Default Digital Assistant (`GemaVoiceInteractionService` / `GemaVoiceInteractionSessionService`)
  - Always-on-top Floating HUD pill with quick prompt (`OverlayHudController.kt`)
  - Quick Settings Tile (`GemaQuickTileService.kt`), Home Widget (`GemaWidgetProvider.kt`), and Share Sheet (`ACTION_SEND` for text, images, PDFs)
- **Device Automation & Safety**
  - Accessibility Service (`AgentAccessibilityService.kt`) for UI tree inspection, tap, type, scroll, and navigation
  - Notification Listener (`AgentNotificationService.kt`) for reading and replying to notifications
  - Live Camera2 vision streaming (`LiveCameraStreamer.kt`) + screen vision fallback (`VisionHelper`)
  - Biometric gate for sensitive banking/UPI apps (`MainActivity.kt` + `ToolExecutor`)
  - Optional Local ADB TCP (`127.0.0.1:5555`) privileged bridge (`LocalAdbClient.kt`)
- **Memory, Routines & Security**
  - Local SQLite memory & 256-dim vector recall, cron reminders, macros, and smart routines (`GemaMemoryDb.kt`, `ReminderReceiver.kt`, `SmartRoutineMonitor.kt`)
  - Hardware-backed **Android Keystore (AES-256-GCM)** encrypted storage for API keys and bridge tokens (`SecurePrefsStore.kt`), with automatic migration from legacy `SharedPreferences`
  - LAN-only cleartext restriction in `PcBridgeClient` (remote endpoints require `https://`)

---

## Project Structure

```text
lib/
  main.dart                 # App shell & 4-tab navigation (Voice, Memory, Permissions, Settings)
  models/agent_models.dart  # Settings, permissions, transcripts, action logs
  services/                 # Gemini Live, Inception, Research, Vision/PC bridge, ToolExecutor
  state/agent_controller.dart
  ui/                       # Screens & VoiceOrb widget
android/
  app/src/main/kotlin/com/gema/gema_agent/
    MainActivity.kt         # Flutter Method/EventChannels & Android Keystore bridge
    SecurePrefsStore.kt     # AES-256-GCM Keystore encryption for API keys & tokens
    AgentForegroundService.kt
    AgentAccessibilityService.kt
    AgentNotificationService.kt
    HeyRoseWakeWordEngine.kt
    LiveAudioEngine.kt
    LiveCameraStreamer.kt
    GemaMemoryDb.kt
    LocalAdbClient.kt
    OverlayHudController.kt
    ...
tools/
  adb/                      # USB ADB deep-access & local TCP 5555 setup scripts
  wakeword/                 # Python ONNX live mic test scripts for Hey Rose
test/
  widget_test.dart
```

---

## Getting Started

### Prerequisites

- Flutter SDK (matching `pubspec.yaml`) + Android SDK (compileSdk 36, minSdk 26)
- Gemini API key (and optional Inception / Tavily keys configured in the in-app **Settings** tab)

### Build & Run

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

### Release Signing (Optional)

1. Copy `android/key.properties.example` to `android/key.properties` (gitignored).
2. Fill in your `storeFile`, `storePassword`, `keyAlias`, and `keyPassword`.
3. Run `flutter build apk --release` or `flutter build appbundle --release`.

### Optional: Deep Permissions & Local ADB Setup

Connect your phone via USB with **USB Debugging** enabled and run:

```powershell
.\tools\adb\enable_adb_deep_access.ps1
```

Then unplug USB and tap **Connect & Authorize** in the in-app **Permissions** tab.
