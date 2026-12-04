# PHASE 9: Contract freeze, Flutter hand-off and deployment

> How to use: open a NEW agent conversation in Antigravity or Cursor, choose **Planning mode**, and paste everything below the line.
> When the agent shows its plan, read it, ask for changes, and only then approve. Run the gate commands yourself at the end.

---

You are working on the Elderly backend (repo folder MediVision). First read AGENTS.md, docs/DECISIONS.md and docs/API_CONTRACT.md, then the parts of docs/DESIGN_DOCUMENT.txt named below. Work in Planning mode: write an implementation plan and WAIT for my approval before changing any file.

PHASE 9: Contract freeze, Flutter hand-off and deployment
DESIGN DOCUMENT REFERENCES: Chapter 5 (deployment, Tables 5.7 and 5.8), EIR-06, ACD-04, LR-01, LR-02; decisions D-10, D-22, D-23.

GOAL
The API is frozen and documented for the Flutter team, the Docker production stack builds and runs behind HTTPS, backups are documented, and the release checklist is complete. The stub engines are clearly marked so they never reach real users by accident.

IN SCOPE (touch only these)
- docs/API_CONTRACT.md, docs/openapi.json, docs/FLUTTER_HANDOFF.md, docs/DEPLOY.md, docs/RELEASE_CHECKLIST.md (new)
- Dockerfile, docker-compose.yml, Caddyfile
- README.md

TASKS (in this order)
1. Regenerate docs/API_CONTRACT.md from the running app and export /openapi.json to docs/openapi.json.
2. Write docs/FLUTTER_HANDOFF.md for the Flutter developers: base URLs per environment; token storage; the refresh interceptor flow and the rule 'save the new refresh token first'; the error format and every error code; offline dose answers with responded_at and the 409 too_early / too_late rules; FCM message types; how a paired phone refreshes features (GET /profile) and signatures (GET /enrolments); which endpoints a caregiver app and a patient app use.
3. Build the production images (`docker compose build`) and start the stack locally with a self-signed or local Caddy setup; run alembic in the api container; check /health through Caddy; confirm /docs returns 404 when ENV=prod and that the app refuses to start with a weak SECRET_KEY.
4. Write docs/DEPLOY.md: server setup, .env.prod, backup and restore commands for the database AND the private storage volume, update procedure, monitoring of the single worker.
5. Write docs/RELEASE_CHECKLIST.md including: stub OCR/face engines replaced by the confirmed models (MS-05) or the release is marked 'demo only'; HTTPS; keys backed up outside the server; Firebase tested on target phones; legal and ethics review done (LR-02); time limits and face threshold written in the Software Testing Document (D-22).

TESTS
- Existing tests that must pass: `pytest -q` on both databases
- New tests to write: none

MANUAL CHECKS (I will do these in Swagger; give me the exact steps)
- The human tests deployment on a real server when D-23 is answered

OUT OF SCOPE (do not do these)
- new features
- choosing a hosting provider (D-23 is the supervisor's decision)

DONE MEANS (all must be true)
- `ruff check app tests` is clean
- the listed tests pass on SQLite (`pytest -q ...`) AND on PostgreSQL (`TEST_DATABASE_URL`)
- no file outside IN SCOPE was changed (show `git status`)
- docs/phase-reports/PHASE_9.md written

DELIVERABLES
- Frozen API contract + OpenAPI file
- Flutter hand-off document
- Deployment and release documents
- docs/phase-reports/PHASE_9.md

STOP AND ASK ME IF
- hosting, domain or SMTP are needed to continue: ask the human.

FINAL REPORT: save docs/phase-reports/PHASE_9.md with: Done / Files changed / Commands run and their real results / Tests added / Open questions / Risks. Do not say 'done' without having run the commands.
