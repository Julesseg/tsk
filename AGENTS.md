# tsk

A native iPhone Taskwarrior client. `Core/` owns task behavior; `Native/`
connects TaskChampion and system services; `App/` contains the thin SwiftUI app.
Shared storage, encrypted sync and task workflows are implemented. Use canonical iPhone XCUITest for runtime verification;
source, host tests and generic builds do not establish system delivery,
physical input, account behavior or distribution provisioning.

## Agent skills

### Issue tracker

Track issues and specs in `Julesseg/tsk` GitHub Issues using `gh`. Read
`docs/agents/issue-tracker.md` before creating or managing tickets.

### Triage labels

Use the five default triage labels. Read `docs/agents/triage-labels.md` before
triaging or changing issue labels.

### Domain docs

Use a single-context layout: root `GLOSSARY.md` and `docs/adr/`. Read
`docs/agents/domain.md` before exploring domain concepts or architecture.

### Session orchestration

In T3 Code, read `docs/agents/t3-code.md` before delegating, handing off,
running a worker/verifier loop, watching a PR, or operating a simulator. Its T3 mechanics
take precedence over Paseo commands in shared instructions and skills.
Reuse this registered project and the thread's worktree for helpers.
Schedules and heartbeats remain in Paseo.

## Conventions

### Conventional Commits — commit subjects *and* PR titles

Commit subjects follow [Conventional Commits](https://www.conventionalcommits.org/),
enforced by a pre-command hook (`.agents/hooks/validate-commit-msg.py`). **PR
titles must match too.** Title PRs `<type>(<scope>)!: <description>` using the
same types: `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`,
`ci`, `chore`, `revert`.

### Logic lives in Core, UI stays thin

`TskCore` (in `Core/`) is a pure SwiftPM package: all business logic belongs
there, covered by `cd Core && swift test` — the fast loop that runs on any
platform. The `App/` target is a thin SwiftUI layer over it, verified by the
XCUITest suite. When implementing a feature, put the behavior in Core with unit
tests first, then wire the UI on top.

### UI test interactions

When an interaction only prepares state for an assertion, prefer an existing
fixture, public command, or accessibility action. For text replacement, focus
the field, send Command-A, type the replacement, and verify the resulting value.
Drive the actual gesture, menu, keyboard, or app-to-app handoff when that
interaction is the behavior the test needs to prove.

### Text-size verification priorities

Use standard Dynamic Type for UI work, screenshots and focused verification.
Add targeted runs or investigate enlarged/accessibility text variants only when
the user explicitly asks. Existing full CI coverage can run as configured;
treat failures isolated to those variants as non-blocking for other work,
report them briefly and continue with standard-size behavior.

### Always implement the UI part of an issue — never ask

**If an issue requires UI work, implement it. Do not ask whether you should,
and do not skip, defer, or stub it.** The fact that you may not be able to run
the UI tests on the box you are on (cloud/web sessions cannot — see below) is
**never** a reason to leave it out, hand it back to the user, or ask for
permission. The correct action is always: write the UI code, push it, and let
CI verify it.

#### CI is the canonical UI gate (background, not a decision to revisit)

The iPhone `App · XCUITest (macOS)` check runs the full UI suite
on every PR, alongside all Core and Native tests. Manual dispatch and
pushes to `main` run the same suite. Documentation-only pushes to `main`
use lightweight checks. Read
`docs/verification/ci-test-tiers.md`
when changing CI coverage or verifying a workflow outside the automatic selection.
You **never** need to run the UI suite locally as a precondition for implementing
an issue.

Whether the box you are on can run the UI suite at all is **environment-
specific**, so it is not stated here as a flat fact. A startup hook
(`.agents/hooks/platform-guidance.sh`) reports it per session: remote/web
sessions run on Linux with no iOS simulator and cannot build the `App/` target
or run XCUITest; a developer's Mac has Xcode and *can* run the suite locally,
though doing so is slow and optional. Follow whatever that hook tells you.
