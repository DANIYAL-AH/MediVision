# Elderly Flutter Frontend (`medi_vision`)

Flutter mobile client for **Elderly** (Personal Health Wallet, medicine reminders & offline dose tracking, caregiver permissions, notifications, on-device face recognition, and account deletion).

## Requirements & Setup

- **Flutter version:** `Flutter 3.50.2` (channel `stable`, Dart `3.14.2`; `pubspec.yaml` SDK constraint `^3.5.0`)
- Install dependencies from `frontend/`:

```sh
flutter pub get
```

## Running the App

### Android Emulator (`http://10.0.2.2:8000`)

Make sure the FastAPI backend is running locally on port `8000`, then launch the app on a booted Android emulator:

```sh
flutter run
```

On Android, `AppConfig.resolveApiBaseUrl` defaults to `http://10.0.2.2:8000` (loopback to the host machine from the Android emulator). You can also pass it explicitly:

```sh
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000
```

On iOS simulator and desktop targets, `API_BASE_URL` defaults to `http://127.0.0.1:8000`.

### Physical Device on LAN (`API_BASE_URL`)

When running on a physical phone on the same local network as your development machine, start the backend bound to `0.0.0.0:8000` and pass your machine's LAN IP via `--dart-define=API_BASE_URL=...`:

```sh
flutter run --dart-define=API_BASE_URL=http://192.168.1.50:8000
```

Replace `192.168.1.50` with your computer's actual LAN IPv4 address.

## Firebase Cloud Messaging (FCM) Setup

FCM push notifications require local Firebase client configuration files described in [`../docs/FCM_SETUP.md`](../docs/FCM_SETUP.md):

- Android: `frontend/android/app/google-services.json`
- iOS: `frontend/ios/Runner/GoogleService-Info.plist`

**`google-services.json` stays uncommitted.** Both `google-services.json` and `GoogleService-Info.plist` (as well as `*firebase*.json`) are ignored in `frontend/.gitignore`. Never commit Firebase client configs or service account keys.

### Behavior When Firebase Config Files Are Missing

- The app initializes gracefully without crashing when local Firebase config files are absent (`FirebasePushMessagingClient` treats FCM as unavailable).
- Caregiver in-app notifications (`GET /notifications`) and per-patient notification settings (`PUT /notification-settings`) remain fully functional over HTTPS.
- Local scheduled medicine reminder alarms (`flutter_local_notifications`) continue working on the patient phone without creating any second notification channel.

## Checks

Run static analysis and unit/widget tests from `frontend/`:

```sh
flutter analyze
flutter test
```
