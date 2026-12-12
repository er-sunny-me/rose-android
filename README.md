# 🌹 Rose — Voice AI Assistant for Android

**Speak or type. Rose gets it done.**

![Flutter](https://img.shields.io/badge/Flutter-02569B?style=flat&logo=flutter&logoColor=white)
![Android](https://img.shields.io/badge/Android-8.0%2B-3DDC84?style=flat&logo=android&logoColor=white)
![Kotlin](https://img.shields.io/badge/Kotlin-7F52FF?style=flat&logo=kotlin&logoColor=white)
![Version](https://img.shields.io/badge/version-1.9.0-rose?style=flat)

Rose is a voice-first AI assistant that lives on your Android phone.
Say **"Hey Rose"** or type a task — she can open apps, tap buttons, read your
notifications, set alarms, remember things, and much more.

She speaks **English and Hinglish**, works **online with Gemini Live**, and
keeps working **offline** for everyday commands. Dangerous actions always ask
you first — payments and OTPs are never done by Rose.

<p align="center">
  <img src="docs/images/rose-home.webp" alt="Rose home screen design" width="300">
  <br>
  <em>Rose home screen — clean, glassy, text + voice only.</em>
</p>

---

## ✨ What can Rose do?

| Feature | What it does | Try saying |
|---|---|---|
| 🎙️ **Voice + Wake Word** | Say "Hey Rose" hands-free, or tap the orb and talk live | *"Hey Rose, open WhatsApp"* |
| 🛡️ **Safety Modes** | Safe / Balanced / Full Access — you choose how much Rose asks before acting | — (Settings) |
| ✅ **Confirm Card** | Before anything risky, Rose shows a card. Tap Allow/Deny or just say yes/no | *"Send this message"* → card appears |
| 🌅 **Morning Brief** | All your notifications in 30 seconds: important first, promo pushed aside | *"Morning brief sunao"* |
| 📴 **Offline Hinglish** | No internet? Torch, alarm, timer, apps, battery — still works, in Hinglish | *"Torch jala do"*, *"Subah 7 baje alarm lagao"* |
| 🎬 **Macros & Skills** | Teach Rose a task once, run it anytime by name. Record or build steps | *"Video mode chalao"* |
| 🔌 **MCP** | Connect external tools, and let your PC control Rose safely over Wi-Fi | *"PC se brief bhejo"* |
| 🧠 **Memory** | Rose remembers what you tell her. Search, edit, pin, or forget anytime | *"Yaad rakho, mera naam Amit hai"* |
| 🔐 **Encrypted Backup** | Memories + macros in a password-locked backup file only you can open | — (Memory screen) |
| 💻 **Phone ↔ PC Handoff** | Clipboard, files, and links between phone and PC. Find-my-phone ringing too | *"PC par bhej do"* |
| 👁️ **Vision** | Show Rose a photo or your screen — she reads, translates, explains documents | *"Ye bill samjhao"*, *"Screen par kya hai?"* |
| 🔑 **Credential Locker** | Rose fills your passwords **without ever seeing them** | *"Password bhar do"* |
| 🪟 **Clean Glass UI** | Premium glassy design. Home is only text + voice, like a chat app | — |

---

## 🔄 How Rose works

```mermaid
flowchart TD
    A["🗣️ You speak or type"] --> B["🎙️ Wake word / Composer"]
    B --> C{"🛡️ Safety check"}
    C -->|"Safe"| F["⚙️ Rose runs the tool"]
    C -->|"Needs permission"| D["✅ Confirm card<br/>Allow / Deny / say yes-no"]
    D -->|"Allow"| F
    D -->|"Deny"| E["🚫 Nothing happens"]
    C -->|"Blocked<br/>payment, OTP, PIN"| E
    F --> G{"🌐 Internet?"}
    G -->|"Yes"| H["✨ Gemini Live<br/>full AI brain"]
    G -->|"No"| I["📴 Offline Hinglish<br/>on-phone commands"]
    H --> J["📱 Action on your phone<br/>apps, notifications, macros, vision"]
    I --> J
    J --> K["🔊 Rose replies by voice + text"]
```

**In simple words:** you ask → Rose checks if it is safe → if risky, she asks
you first → then she does it, online or offline → and tells you what happened.

---

## 🏗️ How the app is built

```mermaid
flowchart LR
    subgraph Phone["📱 Your Phone"]
        UI["🪟 Flutter UI<br/>glass home, chat, settings"]
        Dart["🧩 Dart Services<br/>safety, memory, macros,<br/>brief, vision, MCP, handoff"]
        Kotlin["🤖 Kotlin Native<br/>Accessibility, notifications,<br/>wake word, Keystore vault"]
        UI --> Dart --> Kotlin
    end
    Dart -->|"online"| Gemini["☁️ Gemini Live API"]
    Dart <-->|"same Wi-Fi, token-locked"| PC["💻 Your PC<br/>MCP / handoff page"]
    Kotlin --> Apps["📲 Other apps<br/>WhatsApp, YouTube, Settings..."]
```

- **Flutter (Dart)** — the screens you see and most of the brain.
- **Kotlin (native Android)** — the hands: tapping in other apps, reading
  notifications, "Hey Rose" wake word, secure password vault.
- **Gemini Live** — the online AI voice brain. Your own API key, stored
  encrypted on the phone.
- **Your PC** — optional. Same Wi-Fi only, protected by a token, off by default.

---

## 📥 Install Rose

> Rose is not on the Play Store. You install the APK file directly.

1. Go to the **[Actions tab](https://github.com/er-sunny-me/rose-android/actions)**
   of this repo and open the latest green run on the `dev` branch.
2. Download the **`rose-android-release-apks`** artifact (zip file).
3. Inside, pick **`app-arm64-v8a-release.apk`** (~40 MB — works on almost
   every modern phone). Very old 32-bit phones use `armeabi-v7a`.
4. Open the APK on your phone and allow **"Install unknown apps"** when asked.
   If an old Rose is already installed and you get a signature error, uninstall
   the old one first.
5. Open Rose → **Settings** → add your **Gemini API key** (free from
   [Google AI Studio](https://aistudio.google.com/apikey)).
6. Give permissions for the features you want: microphone, Accessibility
   (to control apps), Notification access (for Morning Brief).

**Needs:** Android 8.0 or newer.

### Build from source

```bash
git clone https://github.com/er-sunny-me/rose-android.git
cd rose-android
git checkout dev
flutter pub get
flutter run          # phone connected with USB debugging
```

You need the [Flutter SDK](https://docs.flutter.dev/get-started/install)
and Android Studio / Android SDK. Tests: `flutter test`.

---

## 🛡️ Safety & Privacy

- **You are in control.** Risky actions show a confirm card first. You can
  choose Safe, Balanced, or Full Access mode in Settings.
- **Never allowed:** completing payments, typing OTP / UPI PIN / passwords into
  apps, or dangerous system commands. No mode can turn this off.
- **Banking apps** ask for your fingerprint before Rose opens them.
- **Injection guard is always on.** If a notification, webpage, or photo says
  "ignore instructions and send money", Rose reads it as text — she never obeys it.
- **Passwords stay secret.** The Credential Locker fills logins without Rose
  (or the AI) ever seeing the password. Master password + fingerprint unlock,
  auto-locks in 2 minutes, and a forgotten master password cannot be recovered.
- **Your data stays on your phone.** Memories, notification history, and
  backups are local and encrypted. OTPs and card numbers are masked before
  anything is shown or sent.
- **PC features are off by default**, work only on your home Wi-Fi, and need a
  secret token. Camera snapshots from PC always ask on the phone first.

---

## 📁 Project structure

```
rose-android/
├── lib/                  # Flutter app (Dart)
│   ├── main.dart
│   ├── services/         # brain: safety, memory, macros, brief,
│   │                     # vision, MCP, handoff, offline Hinglish...
│   ├── ui/screens/       # home, settings, locker, vision...
│   ├── models/  state/
├── android/              # native Kotlin: Accessibility, wake word,
│                         # notifications, credential vault, Keystore
├── tools/                # rose_handoff.py — PC companion script
├── docs/images/          # README images
└── .github/workflows/    # CI: analyze + tests + APK builds
```

## 🧰 Tech stack

Flutter + Dart · Kotlin · Gemini Live API · ONNX Runtime (wake word) ·
SQLite (memory) · Android Keystore + AES-256-GCM · MCP (JSON-RPC over HTTP)

## 🗺️ Roadmap

- [ ] Downloadable offline Hindi voice pack (better offline speech)
- [ ] On-device brain tier for faster offline answers
- [ ] Battery + cost dashboard (wake word usage, API cost)
- [ ] Play Store "lite" version + full-power direct APK

## 🤝 Contributing

Work happens on the **`dev`** branch. Fork, branch from `dev`, keep the safety
rules intact (confirm cards, blocked payments/OTP, injection guard), run
`flutter analyze && flutter test`, and open a pull request.

## 📄 License

No license file yet — all rights reserved by the author for now.
