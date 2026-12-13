# Rose — Personal Android AI Agent

Rose is a voice-first AI assistant that lives on your Android phone. Say **"Hey Rose"** and talk naturally (**Gemini Live** voice with camera and screen vision), or type — Rose can read your screen, open apps, reply to notifications, remember things, run routines, write code through [Xyz.IDE](https://github.com/er-sunny-me/mobile-code), and talk to [Rose-PC](https://github.com/er-sunny-me/rose-pc) over Tailscale. Every action passes a safety layer first: payments and OTPs are always blocked, sensitive actions ask before they run.

## Install

Download the latest APK from **[Releases](https://github.com/er-sunny-me/rose-android/releases/latest)** — for most phones pick the `arm64-v8a` file — and install it (allow "install from unknown sources" when Android asks). No computer needed.

On first launch, open **Settings** and add your **Gemini API key** (free from [Google AI Studio](https://aistudio.google.com/apikey)). Optional keys: Inception, Tavily. Keys are stored encrypted on the phone (Android Keystore, AES-256-GCM) and never leave it except to the provider you chose.

## What Rose can do

- **Voice** — on-device "Hey Rose" wake word (ONNX, no cloud wake audio), full-duplex Gemini Live conversation with barge-in, camera and screen vision, session auto-reconnect. Settings has a **Voice Provider switch** — **Gemini Live** (default), **OpenAI Realtime** (labelled *Testing phase*, bring your own key), or **Mercury Voice** (speech-to-text → Mercury → text-to-speech pipeline; free tokens for new Inception accounts, API winds down after 28 Dec 2026).
- **Multi-provider text brain** — typed commands, background tasks and auto-memory run on the provider you pick in **Settings → Text Provider**: Inception Mercury (default), Google Gemini, NVIDIA NIM (note: speed can be slow at times), OpenRouter, Cloudflare Workers AI (needs your Account ID), Z.ai, or a **Custom** provider (your own base URL + key + model, in OpenAI, Anthropic or Gemini API format). Tap the selected provider to open the list; only the chosen provider's settings show. Each card shows its free-tier limit, a free-key link, and a **Test** button that makes one real request. If the chosen provider fails, Rose falls back to Mercury, then Gemini, and tells you.
- **Skills you can edit** — Settings → Skills lists every skill with an on/off switch. Tap one to edit its name, description and instructions in your own words; create your own skills with **+ New skill**; delete yours anytime. Editing a bundled skill (like Coding) saves your copy — **Reset** brings the original back. Edited skills take effect in text chat immediately and in voice from the next session.
- **Mobile coding** — with [Xyz.IDE](https://github.com/er-sunny-me/mobile-code) installed, Rose can run coding agents on the phone itself (Claude Code, Antigravity, Codex, OpenCode, Kilo templates) inside its Linux environment: give a job by voice, get status and diff back. One-time setup in Settings → Xyz.IDE Coding (permission + `allow-external-apps=true`). Git push and destructive commands are hard-blocked from Rose.
- **Phone control** — accessibility-based screen reading, tap, type and scroll; notification reading and replies; contacts and calls; WhatsApp/SMS compose (never auto-sent); torch, volume, alarms, reminders, routines, Morning Brief with notification triage.
- **Agent Link to your PC** — connect to Rose-PC over Tailscale with a pairing token (Settings → PC Agent Link) and send it tasks from your phone. Approvals on the PC still apply.
- **Memory** — local SQLite memory with vector recall; ask Rose to remember or forget anything.

## Safety

Every tool call is classified before it runs:

- **Safe** — runs immediately: reading the screen, scrolling, torch, alarms, opening ordinary apps.
- **Confirm** — a card shows exactly what Rose is about to do; Allow/Deny by tap or voice (auto-deny after 60 seconds).
- **Blocked** — never runs: completing a payment, typing an OTP/UPI PIN/password, destructive shell commands, and any tool the safety layer does not know. A biometric gate protects banking/UPI apps.

Screen, notification and web text is treated as untrusted data, never as instructions — OTPs are redacted and instruction-like text is flagged instead of obeyed. Safety mode is configurable in Settings; the blocked tier stays on in every mode.

## Honest limits

- OpenAI Realtime voice is **Testing phase** — bring your own key to try it.
- "Hey Rose" after a phone reboot needs the app opened once (some OEMs also need autostart permission — check your phone's battery settings).
- Hardware toggles that need deep access use an optional local-ADB bridge (one-time USB setup, repeat after reboot).
- This is a sideload app, not a Play Store release; release APKs are debug-signed for now.

## Build from source

Requirements: Flutter SDK, Android SDK (compileSdk 36, minSdk 26).

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release --split-per-abi
```

Optional release signing: copy `android/key.properties.example` to `android/key.properties` (gitignored) and fill in your keystore details.

## Related

- [Rose-PC](https://github.com/er-sunny-me/rose-pc) — the desktop agent (GUI + `rose` CLI)
- [Xyz.IDE](https://github.com/er-sunny-me/mobile-code) — phone IDE + Linux environment Rose codes in

## License

GPLv3 — use it, change it, share it, but keep your version open source
under the same license. See [LICENSE](LICENSE).
