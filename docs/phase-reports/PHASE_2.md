# Phase 2 Report: Permission Control, Caregiver Links and Caregiver-Created Profiles (UC-02, UC-04, UC-05)

**Branch:** `feature/phase-0-1`  
**Date:** 2026-12-03

## Done

1. **Design Document & Permission Core Audit:**
   - Verified `app/services/permission.py`, `app/services/audit.py`, `app/routers/caregiver.py` (`_TRANSITIONS`, link lifecycle, permissions, caregiver-created profiles, pairing codes), `app/models.py`, and `app/worker.py` (`expire_links_job`) against Table 4.19, Figure 4.20, UC-02, UC-04, UC-05, Figures 4.24/4.26/4.27 in `docs/DESIGN_DOCUMENT.txt`, `docs/DECISIONS.md` (D-06, D-07, D-26, D-27), and `docs/API_CONTRACT.md`. Found zero blocking mismatches.
   - Audited all routers (`account.py`, `caregiver.py`, `wallet.py`, `medicine.py`, `ocr.py`, `face.py`) for permission checks outside `app/services/permission.py` (findings listed below; out-of-scope routers were not modified).
2. **New Tests Added (`tests/test_links_extra.py`):**
   - Added 6 comprehensive test functions covering every allowed/forbidden link transition, unknown/wrong-role invitation (`404 caregiver_not_found`), duplicate open invitations (`409 link_exists`), 7-day expiry on touch and via `worker.expire_links_job`, `Active`-link requirement for `PUT /links/{id}/permissions`, audit logging (`permission.update` only on real change, `link.revoke` on revocation), immediate post-revoke denial (`403`), `GET /patients` output across both `PatientManaged` and `CaregiverCreated` arrangements, and pairing code replacement, expiry (`10` min), single use, and wrong-code errors (`400 invalid_code`).
3. **Verification on SQLite and PostgreSQL:**
   - Verified `ruff check app tests` passes cleanly (`All checks passed!`).
   - Verified all Phase 2 tests (`tests/test_permissions.py`, `tests/test_caregiver_created.py`, `tests/test_links_extra.py`, and `tests/test_fixes.py -k "fix02_paired or fix04 or fix06"`) pass on both SQLite and PostgreSQL (`medivision_dev_test`).

## Table 4.19 Verification Matrix

| Table 4.19 Rule (Persistence & Integrity) | Owner | Test(s) Proving It |
|---|---|---|
| Unique `account_id`; role is `Patient` or `Caregiver` (`DIR-01`, `ACD-05`) | Phase 1 / 2 | `tests/test_auth.py::test_register_and_sign_in`, `tests/test_accounts_extra.py::test_multiple_null_email_users_coexist`, `tests/test_links_extra.py::test_invitation_unknown_email_and_duplicate_open_invitation` |
| Patient-managed access requires `Active` link + Wallet section View/Edit permission; `Revoked` gives no access (`FR-11`, `FR-12`, `DIR-02`) | Phase 2 | `tests/test_permissions.py::test_caregiver_has_no_access_before_permissions`, `test_view_and_edit_are_separate_and_revoke_is_immediate`, `test_other_patients_cannot_read_each_other`, `test_invitation_only_becomes_active_after_acceptance`; `tests/test_links_extra.py::test_allowed_and_forbidden_link_transitions`, `test_permissions_require_active_link_and_audit_only_real_changes` |
| Caregiver-created profile: creator has full access; patient limited to selected features (`FR-07`, `FR-12`, `FR-30`, `PR-05`) | Phase 2 | `tests/test_caregiver_created.py::test_creator_manages_profile_and_phone_pairs_once`, `test_wallet_feature_off_blocks_the_patient_phone`, `test_another_caregiver_cannot_pair_or_read`; `tests/test_fixes.py::test_fix02_paired_phone_gets_a_long_refreshable_session`, `test_fix04_phone_sees_feature_changes_in_profile`, `test_fix06_timezone_update_and_delete_one_created_profile`; `tests/test_links_extra.py::test_get_patients_lists_permissions_for_both_arrangements`, `test_pairing_code_expiry_replacement_and_wrong_code` |
| Audit entry keeps acting user, action, affected item, time (`FR-42`, `DIR-07`) | Phase 2 (for link/permission/profile) | `tests/test_links_extra.py::test_permissions_require_active_link_and_audit_only_real_changes`; `tests/test_fixes.py::test_fix06_timezone_update_and_delete_one_created_profile` |
| Medicine confirmation & schedules; dose responses; prescription images; face enrolments; deletion grace period | Phases 3–8 | Out of Phase 2 scope (verified in Phases 3–8; existing tests in `tests/test_medicines.py`, `tests/test_faces_and_deletion.py`, `tests/test_fixes.py`) |

## Task 4 Permission Check Audit (Outside `app/services/permission.py`)

- **`app/routers/caregiver.py` (in scope):**
  - Caregiver-created profile routes (`update_features`, `update_created_profile`, `delete_created_profile`, `create_pairing_code`) delegate authorization to `permission.can_manage_patient` via `_creator_link` plus `require_caregiver`.
  - `invite_caregiver` and `set_permissions` use `require_own_patient_account` plus `CaregiverLink` ownership lookup (`link.patient_id != patient.account_id`).
  - `change_link` checks caller membership on the link (`user.account_id not in (link.patient_id, link.caregiver_id)`) and `_TRANSITIONS`.
  - `list_links` selects `CaregiverLink.patient_id` vs `CaregiverLink.caregiver_id` based on `user.role == Role.Patient` to filter only the caller's own links.
- **Other routers (out of scope — reported only, not edited):**
  - `app/routers/wallet.py` & `app/routers/face.py`: all access checks go through `app/services/permission.py` (`require_access`, `can_manage_faces`, `can_read_faces`).
  - `app/routers/ocr.py` (`line 27`) & `app/routers/medicine.py` (`line 42`): default omitted `patient_id` to `actor.account_id` when `actor.role == Role.Patient` before calling `require_access`.
  - `app/routers/medicine.py` (`lines 155-158`, `177-180`, Phase 5): `list_doses` (`if actor.role != Role.Patient`) and `record_dose_status` (`if med is None or med.patient_id != actor.account_id or actor.role != Role.Patient`) perform inline role/ownership checks alongside `patient_may_use_feature`.
  - `app/routers/account.py` (`lines 222-248`, Phase 8): `request_deletion` checks `user.password_hash is None` and `update_deletion_request` checks `req.account_id != user.account_id`.

## Files Changed

- **Added (Phase 2 IN SCOPE):**
  - `tests/test_links_extra.py`
  - `docs/phase-reports/PHASE_2.md`
- **Modified:** None (existing Phase 2 code already matched Table 4.19, Figure 4.20, and `docs/API_CONTRACT.md`).

## Commands Run and Real Results

### 1. Lint (`ruff`)
- `.\.venv\Scripts\ruff.exe check app tests` -> `All checks passed!`

### 2. Tests on SQLite (`sqlite:///./test_elderly.db`)
- `.\.venv\Scripts\pytest.exe -q tests/test_permissions.py tests/test_caregiver_created.py tests/test_links_extra.py`
  - `14 passed, 1 warning in 19.58s`
- `.\.venv\Scripts\pytest.exe -q tests/test_fixes.py -k "fix02_paired or fix04 or fix06"`
  - `3 passed, 8 deselected, 1 warning in 4.26s`

### 3. Tests on PostgreSQL (`postgresql+psycopg://medivision:medivision_dev_pass@localhost:5432/medivision_dev_test`)
- `$env:TEST_DATABASE_URL="postgresql+psycopg://medivision:medivision_dev_pass@localhost:5432/medivision_dev_test"; .\.venv\Scripts\pytest.exe -q tests/test_permissions.py tests/test_caregiver_created.py tests/test_links_extra.py`
  - `14 passed, 1 warning in 22.14s`
- `.\.venv\Scripts\pytest.exe -q tests/test_fixes.py -k "fix02_paired or fix04 or fix06"`
  - `3 passed, 8 deselected, 1 warning in 4.52s`

### 4. Scope Check (`git status --short`)
- `?? docs/phase-reports/PHASE_2.md`
- `?? tests/test_links_extra.py`

## Tests Added

In `tests/test_links_extra.py` (6 tests):
1. `test_allowed_and_forbidden_link_transitions`: tests all allowed transitions (`Pending -> Active`, `Pending -> Declined`, `Pending -> Cancelled`, `Active -> Revoked`), wrong-actor `403`, invalid/terminal transitions `409`, and outsider `404`.
2. `test_invitation_unknown_email_and_duplicate_open_invitation`: tests `404 caregiver_not_found` for unknown and Patient-role emails, and `409 link_exists` for duplicate `Pending` and `Active` invitations.
3. `test_pending_link_expires_when_touched_and_in_worker`: verifies 7-day expiry transitions `Pending -> Expired` on `GET /links`, `PUT /links/{id}`, `POST /links`, and `worker.expire_links_job(db)`.
4. `test_permissions_require_active_link_and_audit_only_real_changes`: verifies `409 link_not_active` on `Pending`/`Revoked` links, zero audit rows on unchanged permissions, `permission.update` on real changes, `link.revoke` on revocation, and immediate `403` denial afterwards.
5. `test_get_patients_lists_permissions_for_both_arrangements`: verifies `GET /patients` returns explicit `SectionPermission`s (`features=None`) for `PatientManaged` and all 6 `WalletSection`s (`can_view=True, can_edit=True`) + `features` for `CaregiverCreated`.
6. `test_pairing_code_expiry_replacement_and_wrong_code`: verifies `400 invalid_code` for wrong codes, invalidated older codes when a new code is generated, expired codes (> 10 min), and single-use consumption.

## Manual Checks (for the human — Swagger UI)

Start the API with `.\.venv\Scripts\uvicorn.exe app.main:app --reload` and open `http://127.0.0.1:8000/docs`:
1. **Patient-Managed Link & Immediate Revocation (two tokens):**
   - Register/sign in a `Patient` and a `Caregiver`.
   - As `Patient`, `POST /links` with the caregiver's email (`Pending`).
   - As `Caregiver`, `PUT /links/{link_id}` with `{"status": "Active"}`.
   - As `Patient`, `PUT /links/{link_id}/permissions` granting `Allergies` (`can_view: true, can_edit: false`).
   - As `Caregiver`, verify `GET /patients/{patient_id}/wallet/Allergies` returns `200`, while `PUT /patients/{patient_id}/wallet/Allergies` returns `403`.
   - As `Patient`, `PUT /links/{link_id}` with `{"status": "Revoked"}`; as `Caregiver`, verify `GET /patients/{patient_id}/wallet/Allergies` immediately returns `403`.
2. **Caregiver-Created Profile & Pairing:**
   - As `Caregiver`, `POST /patient-profiles` with `features: ["MedicineReminders"]`, then `POST /pairing-codes` for that `patient_id`.
   - Without an `Authorization` header (representing the second phone), call `POST /pairings` with the returned `code` and verify it returns `access_token`, `refresh_token`, and `features` (`MedicineReminders: true`, others `false`).

## Open Questions

- None for Phase 2. (Note: `list_doses` and `record_dose_status` in `app/routers/medicine.py` still have inline `actor.role != Role.Patient` / `med.patient_id != actor.account_id` checks noted in Task 4; moving or keeping them belongs to Phase 5.)

## Risks

- None introduced in Phase 2 (`app/` source files did not need modification; all checks pass identically on SQLite and PostgreSQL).
