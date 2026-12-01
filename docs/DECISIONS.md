# Open decisions and agreed defaults

Status "default" means: use the default now, confirm with the supervisor later. Do not change a default without the human's approval.
"Blocker" means the work cannot be finished without an answer from outside the code.

| ID | Topic | Default used now | Status |
|---|---|---|---|
| D-01 | Library versions | Version ranges now; pin exact versions with `pip freeze` at MS-05 | default |
| D-02 | DB library | SQLAlchemy 2.0, psycopg 3, Alembic; UUID ids | default |
| D-03 | Sessions | 60-minute JWT access token with `sid`, rotating random refresh token in `user_sessions` (30 days; 365 sliding for paired phones); DELETE /sessions revokes | default |
| D-04 | Password rule | 8 to 128 characters | default |
| D-05 | One-time codes | Reset: 6 digits. Pairing: 8 characters (no 0/O/1/I). Keyed hashes. 10 minutes. Single use. | default |
| D-06 | Feature keys | PersonalHealthWallet, MedicineReminders, FaceRecognition | default |
| D-07 | Caregiver-created patient | email and password_hash NULL; role only Patient/Caregiver (no nurse/doctor type) | confirm |
| D-08 | text_size | Integer percent 100 to 200 | default |
| D-09 | Extra user columns | date_of_birth, timezone (default Asia/Karachi) | default |
| D-10 | File storage | Local private folder, Fernet-encrypted, never served by URL; replaceable by a private S3-compatible bucket | blocker for hosting |
| D-11 | Reminder format | times = ["HH:MM"], repeat = "daily" or "days:1,3,5" | default |
| D-12 | Dose rows | Backend creates doses 7 days ahead; GET /doses for the phone; silent push on schedule change | default |
| D-13 | Offline sync | A real answer beats NotConfirmed; `responded_at` decides lateness; answers >15 min before due time are refused (too_early) | confirm |
| D-14 | Notification defaults | Enabled by default; text "New dose update for <patient name>" | default |
| D-15 | No FK on audit_entries.acting_user_id and deletion_requests.account_id | Records outlive the account; link status Removed is not stored (rows are deleted) | confirm |
| D-16 | Push tokens | Table device_tokens + PUT /device-tokens | default |
| D-17 | Face rights | Patient (own account) or creator caregiver enrols/removes; linked caregivers cannot; paired phone may read signatures; encrypted backup kept (Design Document DIR-06, DD-07) | confirm |
| D-18 | Uploads | JPEG/PNG checked by content, max 10 MB | default |
| D-19 | OCR | Engine interface + `stub` engine now; TrOCR + PaddleOCR proposed, confirmed at MS-05; field parsing is a placeholder | blocker for real OCR |
| D-20 | Wallet fields | Required: Allergies.description, Appointments.date_time, HealthHistory.details, EmergencyProfile.emergency_contact | default |
| D-21 | Routes not drawn in the diagrams | PUT /medicines/{id}, GET /doses, GET /patients/{id}/doses, GET /profile, POST /sessions/refresh, DELETE /patient-profiles/{id}, image file routes, GET /enrolments, GET /deletion-requests, /health | default |
| D-22 | Time limits, face threshold, target phones | Not hard-coded; defined in the Software Testing Document | blocker for perf tests |
| D-23 | Hosting, domain, SMTP, Firebase, backups | Ubuntu server + Docker + Caddy; any SMTP; backups undecided | blocker for deploy |
| D-24 | OCR permission | Edit on My Medicines; image kept only with Edit on Prescription images | default |
| D-26 | Delete one created profile | DELETE /patient-profiles/{id} (creator only) | confirm |
| D-27 | Profile editing and dose history | PUT /profile patient-only (FR-05); caregivers read doses with View on My Medicines | confirm |
| D-25 | Who marks NotConfirmed | Both the worker job and the phone; a real answer always wins | default |

## Known deviations found in the Gemini review schema (do NOT adopt)
text_size as words; notify_low_stock / notify_appointments and quantity fields (not in the Design Document);
scheduled_doses default 'not_confirmed'; one reminder row per time; no user_sessions, device_tokens, feature_settings;
nullable caregiver_id + invited_email (UC-04 needs a registered account); section list without PrescriptionImages;
deletion_requests ON DELETE CASCADE (loses the Completed record); lowercase enum values that the code does not use.
