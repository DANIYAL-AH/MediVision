# How to run each phase with Antigravity or Cursor

## One-time setup
1. Put this kit's `AGENTS.md`, `docs/` and `reference/` folders in the repo root (next to `app/`, `alembic/`). Commit them.
2. Put the original Design Document PDF in `docs/` as well (the agent reads `docs/DESIGN_DOCUMENT.txt`, which is its text).
3. Open the repo folder in Antigravity or Cursor. Both load the root `AGENTS.md` automatically; check once in the tool's rules screen that it is listed.
4. Add `.env` (never committed) from `.env.example`.

## The loop for every phase
1. `git checkout main; git pull; git checkout -b phase-N-short-name`
2. New agent conversation (do not reuse an old one; old context costs tokens and confuses).
3. Planning mode ON. Paste the whole prompt from `docs/prompts/PHASE_N.md`.
4. Read the plan. Reject anything outside the scope list or against AGENTS.md. Approve only a plan you understand.
5. Let it work. When it asks to run a destructive command, read it before you say yes.
6. Review the diff: tests first (were any weakened?), then models/migrations, then routers.
7. Run the gate commands yourself in the terminal (lint, tests on SQLite and PostgreSQL, manual Swagger checks).
8. If something fails, paste the REAL error into the same conversation and say "fix only this".
9. Commit, push, open a pull request, a teammate reviews, merge.
10. Update `docs/DECISIONS.md` if the agent proposed anything.

## Prompting rules that raise the success rate
- One phase, one scope. Never say "build the whole backend".
- Always say what NOT to do. The out-of-scope list matters as much as the goal.
- Ask for the plan first, then code.
- Give the agent the answer key: `reference/` and the Design Document text. Tell it to adapt, not invent.
- Demand real command output, never "it should work".
- If the agent disagrees with the Design Document, the Design Document wins; ask your supervisor.

## Keeping cost under control
- Use a stronger model for Phase 0, 5 and 8 (the hard ones) and a cheaper or faster mode for boilerplate such as docs and simple tests.
- Keep `AGENTS.md` short (it is read every time).
- Do not paste whole files into the chat; refer to paths.
- Start a new conversation per phase; stop the agent when it loops on the same error twice and ask a human.
