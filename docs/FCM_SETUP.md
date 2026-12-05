# Firebase Cloud Messaging (FCM) Setup

This document explains how to configure Firebase Cloud Messaging for the Elderly backend (`app/services/push.py`) and what push payload types the Flutter client must handle.

---

## 1. Create a Firebase Project & Service Account Key

1. Open the [Firebase Console](https://console.firebase.google.com/) and create a Firebase project (or select your existing Elderly project).
2. Register the Android (and/or iOS) Flutter app in **Project Settings** and configure the mobile client with its `google-services.json` / `GoogleService-Info.plist` (Flutter-side setup).
3. In **Project Settings → Service accounts**, choose **Python** and click **Generate new private key** to download the Firebase Admin SDK service account JSON file.

### Security Rule: NEVER Commit Credentials
- `.gitignore` already ignores `.env`, `secrets/`, and `*firebase*.json`.
- Store the downloaded JSON outside version control (for example, `secrets/firebase-adminsdk.json` locally or mounted read-only in production Docker).
- Never commit the JSON file or paste its contents into Git, logs, or issue trackers.

---

## 2. Configure `FCM_CREDENTIALS_PATH`

Set `FCM_CREDENTIALS_PATH` in your local `.env` (or production environment variables):

```env
FCM_CREDENTIALS_PATH=secrets/firebase-adminsdk.json
```

### Behavior When Unset or Invalid
- When `FCM_CREDENTIALS_PATH` is empty (`""`, the default in `.env.example` and tests), `app/services/push.py` skips Firebase initialization, logs an `INFO` message (`FCM is not configured; skipped ...`), and never crashes API or worker calls.
- When `FCM_CREDENTIALS_PATH` is configured, `_firebase_app()` initializes Firebase Admin lazily once per process. If initialization or sending fails, `push.py` logs the exception and does not fail or roll back already-committed API/worker database changes.
- Unregistered device tokens (`firebase_admin.messaging.UnregisteredError`) are automatically removed from `device_tokens`.
- The app registers and refreshes its FCM token after sign-in/pairing via `PUT /device-tokens` (`{"token": "...", "platform": "android"}`).

---

## 3. Message Types the Flutter Team Must Handle

The backend sends **three** FCM message types (`data["type"]`). Push payloads intentionally use general text and never include medicine names, doses, or statuses (`PR-02`, `SEC-11`).

| `data["type"]` | Delivery Mode | Payload (`notification` + `data`) | Triggered By | Expected Flutter App Action |
|---|---|---|---|---|
| `dose_update` | Visible notification + data | `title`: `"Elderly"`<br>`body`: `"You have a new dose update."`<br>`data`: `{"type": "dose_update"}` | Patient answers a dose (`POST /doses/{dose_id}/status`) or the worker marks a missed dose `NotConfirmed` (`app/worker.py`) | Show/open the caregiver Notifications view; fetch `GET /notifications` and `GET /patients/{patient_id}/doses` over HTTPS to display permitted details |
| `invitation` | Visible notification + data | `title`: `"Elderly"`<br>`body`: `"You have a new invitation."`<br>`data`: `{"type": "invitation"}` | Patient invites a caregiver (`POST /links`) | Open the caregiver's invitations/links screen and fetch `GET /links` |
| `schedule_sync` | Silent data-only push (no `notification` block) | `data`: `{"type": "schedule_sync", "medicine_id": "<uuid>"}` | Schedule created/updated (`POST /medicines/{id}/schedule`), medicine edited/paused (`PUT /medicines/{id}`), or re-confirmed/resumed (`PUT /medicines/{id}/confirm`) | Background/foreground silent sync: fetch `GET /doses` and reschedule the phone's local medicine reminders immediately |
