# Build plan: Elderly backend

## Goal (never drift from this)
A backend that implements the approved Design Document for the Elderly app, safely and completely enough for the Flutter app
to be built against it. Success = the Design Document's Must requirements work, every security rule (SEC-01 to SEC-13) is proven by a
test, and nothing outside the Design Document was added.

## Key facts that shape the plan
1. The backend code already exists in `reference/elderly-backend/` (compiled and linted, with 34 tests), but it has never run
   against PostgreSQL or FastAPI in a real environment. So the AI's job is to INTEGRATE, VERIFY, EXTEND AND DOCUMENT, not to invent.
2. The schema in `reference/` (17 tables) is the approved one. A different schema (Gemini's) may exist in the repo: Phase 0 settles that.
3. Decisions D-01 to D-27 are open in the Design Document. Defaults are used; never change them silently.
4. Must requirements first, Should last (risk RSK-08): notifications (FR-28, FR-29), offline sync (FR-31) and deletion (FR-43) come late.

## Phases
| Phase | Name | Use cases | Gate to pass before the next phase |
|---|---|---|---|
| 0 | Foundation and schema reconciliation | none | 17 tables via Alembic; `alembic check` clean; check_schema.sql matches; full suite green on SQLite and PostgreSQL; CI file |
| 1 | Accounts, sessions, profile | UC-01, UC-03 | selected tests + tests/test_accounts_extra.py; Swagger checks |
| 2 | Permission core, links, created profiles, pairing | UC-02, UC-04, UC-05 | test_permissions, test_caregiver_created, tests/test_links_extra.py; rule table Table 4.19 -> tests |
| 3 | Wallet and medicines | UC-06, UC-08 | tests/test_wallet_extra.py; no public file path anywhere |
| 4 | Medicine OCR (stub engine) | UC-07 | tests/test_ocr_extra.py; docs/OCR_ENGINE.md |
| 5 | Reminders, doses, worker | UC-09, UC-10 | tests/test_doses_extra.py; worker log |
| 6 | Notifications and dose history | UC-11, UC-12 | tests/test_notifications.py; docs/FCM_SETUP.md |
| 7 | Face enrolment | UC-13 | tests/test_face_extra.py; docs/FACE_ENGINE.md |
| 8 | Deletion, audit, security review | UC-15 | full suite green; docs/SECURITY_CHECKLIST.md |
| 9 | Contract freeze, Flutter hand-off, deployment | - | docs/openapi.json; hand-off + deploy + release docs |

Each phase has one prompt file in `docs/prompts/` and ends with a report in `docs/phase-reports/`.

## Parallel tracks (do not block the phases)
- **OCR study (MS-04, MS-05):** datasets, baselines, TrOCR fine-tuning; plugs in behind `OcrEngine` after the phases. Backend keeps `OCR_ENGINE=stub` until then.
- **Face model (MS-05):** MobileFaceNet and the detection method; plugs in behind `FaceEngine`.
- **Flutter app:** screens, SQLite, offline dose queue, local reminders, on-phone face recognition. Uses docs/FLUTTER_HANDOFF.md (Phase 9) and docs/API_CONTRACT.md from the start.
- **Software Testing Document:** time limits, face threshold, target phones (D-22).
- **Ethics and legal review (LR-02, ER-01, ER-02):** before real users.

## Definition of done (every phase)
Lint clean; the phase's tests green on SQLite and PostgreSQL; files changed only inside the phase scope; report written; human ran the manual Swagger checks; work committed on its own branch and merged by pull request.

## Risk register
| Risk | What goes wrong | Prevention |
|---|---|---|
| Wrong schema in the repo | Code from `reference/` does not match the DB | Phase 0 STEP A reports the difference; human decides |
| AI "improves" the design | bcrypt, low-stock alerts, extra fields appear | AGENTS.md non-negotiables; scope list per prompt; review every diff against Design Document |
| Code never ran on PostgreSQL | Hidden type/timezone bugs | Phase 0 runs the full suite on PostgreSQL and CI keeps doing it |
| Tests edited to pass | False confidence | AGENTS.md forbids it; reviewer reads test diffs first |
| Scope creep inside a phase | Phases never finish | One prompt = one scope; out-of-scope list; ideas go to DECISIONS.md |
| Open decisions block work | Hosting, models, limits | Defaults now; blockers listed; ask the supervisor early (D-10, D-19, D-22, D-23) |
| Token cost grows | Budget runs out | Small prompts, one phase per conversation, plan first, reuse reference code, cheaper model for boilerplate |
| Team collisions | Merge conflicts | One branch per phase, pull before work, pull request after |
| Real data privacy | Health data leaks in logs or repo | No secrets in Git; logs reviewed in Phase 8; ethics review before real users |
