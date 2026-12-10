# Home Assist Mobile (Flutter)

Cross-platform Android & iOS smart home app for **Home Assist Hub**, built with Flutter, Riverpod, Dio, WebSockets, native Passkeys, Bluetooth LE, and LAN TV control.

## Features

- **Password & Native Passkey (WebAuthn) Auth:** Sign in with email/password or biometric Passkeys (Android Credential Manager / iOS ASAuthorization) and manage registered passkeys from the Dashboard.
- **Hybrid Philips Hue BLE Control:** Connects directly from your phone via `flutter_blue_plus` (works even while the backend runs in Docker) **and** supports hub-side BLE. Subscribes to live GATT notifications + fallback polling so changes from Alexa or the Hue app update the UI automatically.
- **Hybrid Samsung Smart TV Control (LAN + WoL):** Auto-discovers Samsung Tizen TVs/Smart Monitors on your Wi-Fi via SSDP, probes installed apps & live foreground source (`YouTube`, `Netflix`, `Prime Video`, `Spotify`, `HDMI`, `Home`), auto-wakes via Wake-on-LAN when off, and prevents double-tap power glitches with a 4-second transition cooldown.
- **Smart Mock Hiding & Real-time Hub Sync:** Automatically hides demo mock lights/TVs as soon as real BLE bulbs or Samsung TVs are paired, while staying synced to hub rooms, scenes, and WebSocket events (`/ws/v1/events`).

---

## Tested Toolchain & SDK Versions

| Tool / SDK | Verified Version | Notes |
|---|---|---|
| Flutter | `3.32.4` (`stable`) | Tested on Android & iOS toolchains |
| Dart SDK | `3.8.1` | `environment.sdk: ^3.8.1` |
| Java (JDK) | `Temurin OpenJDK 17.0.4.1` | Required for Gradle 8.12 / AGP 8.7.3 |
| Gradle | `8.12` | Configured in `android/gradle/wrapper/` |
| Android Gradle Plugin | `8.7.3` | Configured in `android/settings.gradle.kts` |
| Kotlin | `2.1.0` | Configured in `android/settings.gradle.kts` |
| Android NDK | `27.0.12077973` | Pinned in `android/app/build.gradle.kts` |
| Android `minSdk` | `23` (Android 6.0) | Native Passkeys require Android 9+ (API 28+) |
| `passkeys` | `2.21.1` | Native WebAuthn / FIDO2 |
| `flutter_blue_plus` | `2.3.16` | Direct phone BLE for Philips Hue |
| `permission_handler` | `11.4.0` | Android 12+ `BLUETOOTH_SCAN` / `CONNECT` |

---

## Configuration

Copy the sample config file to `config.local.json` (gitignored) and set your hub URL:

```bash
cp config.sample.json config.local.json
```

`config.sample.json`:

```json
{
  "HOME_ASSIST_HUB_URL": "http://127.0.0.1:8000"
}
```

- For **local Android dev** (USB or Wireless ADB), keep `http://127.0.0.1:8000` and forward port `8000`:
  ```bash
  adb reverse tcp:8000 tcp:8000
  ```
- For **LAN or production HTTPS** (Cloudflare Tunnel), set `HOME_ASSIST_HUB_URL` to `https://hub.example.com`.

---

## Running & Building

### 1. Install Dependencies (Hash-Verified)

`pubspec.yaml` pins exact package versions and `pubspec.lock` stores SHA-256 content hashes for every direct and transitive package. Always enforce lockfile hashes when installing:

```bash
flutter pub get --enforce-lockfile
```

### 2. Run on Android / iOS Device

```bash
# Ensure JDK 17 is active for Android builds
flutter run --dart-define-from-file=config.local.json
```

### 3. Build Release Artifacts

```bash
# Android APK / App Bundle
flutter build apk --release --dart-define-from-file=config.local.json
flutter build appbundle --release --dart-define-from-file=config.local.json

# iOS (on macOS with Xcode & CocoaPods)
cd ios && pod install && cd ..
flutter build ios --release --dart-define-from-file=config.local.json
```

### 4. Passkey Setup on Android (Debug & Release)

To allow your backend to verify native Android Passkeys, extract your keystore's SHA-256 fingerprint and add it to `HOME_ASSIST_ANDROID_SHA256_CERT_FINGERPRINTS` in `home-assist-backend/.env`:

```bash
keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android -keypass android | grep SHA256
```

---

## Development, Linting & Git Hooks

Install the versioned Git hooks once after cloning:

```bash
./scripts/install_hooks.sh
```

- **`pre-commit`:** Blocks accidental commits of `config.local.json`, `.env`, keystores, and `local.properties`, and verifies `dart format` on staged `.dart` files.
- **`pre-push`:** Runs `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze --fatal-infos`, and `flutter test test/unit test/widget` before allowing a push.

Manual commands:

```bash
# Format & static analysis
dart format lib test
flutter analyze --fatal-infos

# Unit, widget & OpenAPI contract tests
flutter test test/unit test/widget

# Live cross-repo integration tests (requires sibling ../home-assist-backend/.venv)
./scripts/run_cross_repo_tests.sh
```
