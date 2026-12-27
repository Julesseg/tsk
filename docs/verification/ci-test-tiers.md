# CI test coverage

Every PR, including documentation-only changes, runs Core, Linux Native, Apple
Native, controller tests and the consolidated iPhone suite. Manual dispatch
and code pushes to `main` run the same coverage, including merges and direct
commits. Documentation-only pushes to `main` use lightweight checks.
The required iPhone check is `App · XCUITest (macOS)`.

The [manifest](../../scripts/ui-test-selection.py) assigns each PR journey to one
worker. The planner frame benchmark, picker-motion check and Sync Settings
failure journey run on demand.
CI covers native menu focus and scroll retention with the two targeted
Project-menu tests.

| Worker | Methods | Coverage |
| --- | ---: | --- |
| Planner | 10 | Workspace project tree and Inbox navigation, project rename, archive, restore and deletion, installed Add URL callback, calendar visibility, native dragging, timed midnight, sweep selection and scheduling, bulk Scheduled and Deadline times, failed and successful bulk edits |
| Row editing | 12 | Capture, notes, pickers, menu focus and scrolling, draft retention, day membership, recurring templates, series metadata, occurrence edit scope and frequency, and planner ghost edits |

The iPhone journeys exercise installed URL delivery, native controls, and visible
changes to the workspace. The following cases have cheaper owners.

| Behavior | Where it is checked |
| --- | --- |
| URL parsing, command validation, filtering, navigation destinations and callback payloads | Core action and navigation tests cover all seven commands. The iPhone round trip checks that an installed caller receives the new task’s UUID. |
| Draft retention, return navigation, Find results after deletion and failed callback delivery | Host tests exercise the app’s URL controller and task store with an in-memory replica. |
| Occurrence completion, missing targets and repeated deletion | Core action tests cover validation and idempotence. Native tests cover masks and persistence. Controller tests check the failed occurrence stays unchecked, and iPhone exercises the shared completion control. |
| Completed planner order across launch | Native planning tests reload the replica and verify day order. iPhone covers checked state and manual ordering in the editor and drag journeys. |
| Calendar read failure and retry | Controller tests keep the failure visible until an explicit retry and verify recovery. The iPhone test changes calendar visibility while a task stays usable. |
| Opening a Calendar event | Apple Native tests check the URL generated for both event identifier formats. iPhone covers how events appear alongside tasks. |
| Recurrence validation, series propagation and offline persistence | Core and Native cover stored values, series position, cross-replica sync and continued Taskwarrior generation. On iPhone, every PR runs template creation, series metadata preview and save, and the expanded occurrence's scope and frequency controls. A controller test rejects a missing sync client ID. The Sync Settings failure journey runs on demand. |

The suite retires the standalone annotation round trip, recorded occurrence edit,
spinner placement, fixed spacing, light/dark matrices and two largest-text
reachability tours. Native tests retain timestamp identity, persistence and actual
Taskwarrior generation. The row Notes journey still edits an existing note and
saves a second one. A crowded-list test checks keyboard avoidance and scrolling
at accessibility text size. Earlier decisions are in the
[consolidation record](test-suite-consolidation.md).

### Measuring planner interactions

To check the bulk picker’s quick actions during a date change, select
`TskUITests/TaskBulkSelectionUITests/testSelectionPickerValueChangesKeepQuickActionsStationary`
with the iPhone runner.

Use the same simulator, runtime, build settings and test source in both checkouts.
Build the simulator bridge once per revision and supply the reserved simulator's
UDID through `SIMULATOR_UDID`. Use a fresh result bundle path for each run.

```sh
bash scripts/build-native.sh simulator
bash scripts/run-ui-tests.sh "$SIMULATOR_UDID" -project App/Tsk.xcodeproj -scheme Tsk \
  -derivedDataPath .build/planner-profile -resultBundlePath .build/planner-profile.xcresult \
  -only-testing:TskUITests/TaskBulkSelectionUITests/testPlannerInteractionFrameIntervals \
  TSK_APP_DEBUG_DYLIB=NO SWIFT_OPTIMIZATION_LEVEL=-O
```

The test seeds 27 tasks and enables animations. It measures scrolling, paging,
expanding and collapsing the date pill, sweep selection, and opening and closing
the Scheduled picker three times each. Set `TEST_RUNNER_TSK_PLANNER_NAVIGATION_BENCHMARK=1` to measure only
page swipes and the date pill, with five repetitions each. For the
[planner animation comparison](issue-137-planner-animations.md), set
`TEST_RUNNER_TSK_PLANNER_ROW_BENCHMARK=1` instead. This runs scrolling, paging,
row expansion, outside-tap collapse, completion and native drag three times each.
The Debug-only display link requests 60 Hz on the app's main thread.
For each interaction, `PLANNER-FRAMES` prints the elapsed time, count of
intervals longer than 25 ms, sum of their time beyond 17 ms (`excessMs`), and
longest such interval. The full windows include XCTest input, accessibility
queries and settling. `touchExcessMs` counts the same excess time within UIKit
touch intervals and the 350 ms following each release. Overlapping windows
count once. `touchMaxMs` is the longest complete interval whose excess overlaps
one of those windows. Completion uses 2100 ms to include delayed feedback.
Native drag takes over the touch at lift, so only full-window values are
reported for drag. Compare medians per interaction. Use a physical-device
Animation Hitches trace to evaluate frames presented on a ProMotion display.

Hardware keyboard commands, their dedicated UI suite and native HID tooling,
and all widgets were removed by the user on 2026-11-17. The remaining annotation
journey uses outside-tap saving and native touch text selection. The user
also retired the combined real-Calendar permission/revocation/Settings-handoff
journey after checking that scenario on a physical device. Calendar remains in
the product, with its controller, Native EventKit and PR display tests.
The user also retired the automatic-sync failure/offline-save/relaunch UI
scenario. Automatic sync remains supported and covered in Core/Native tests.
The user also removed incoming Share end to end and retired the held-selection
refresh/durable-completion and series-transition UI journeys. Bulk selection and
series transitions remain in the product, with their Core/Native checks and
other retained UI coverage. Their removed UI scenarios are no longer acceptance
gates. The owned URL/callback host remains as TskActionFixture.
Notifications and Spotlight indexing, including their dedicated UI/Core/Native
tests, settings, services, fixtures and entitlement, were also removed explicitly.
Timed task notifications now use Core date-eligibility tests and Apple Native
request tests. The isolated XCUITest replicas never prompt for notification access.
The upgrade cleanup removes retired alerts and Spotlight items by ownership.
Apple Reminders import was removed on 2026-11-18: one-time copy, continuous
move, recurring conversion, settings, permission requests, background import,
Core/Native APIs and dedicated fixtures/tests are retired. Calendar and tasks
already saved in tsk remain.
The user also retired the successful manual synchronization UI journey and its
focused Sync dispatch/replay lane on 2026-11-20. Native tests cover configuration persistence and real connection failure in PR CI.
The full Sync Settings interaction runs on demand. Synchronization
product behavior and Core/Native real-server coverage remain.
These removals do not establish fixes for historical failed runs.

Saved-value assertions read the existing Native replica. The organization journey
keeps the app in the foreground; explicit relaunch scenarios retain their lifecycle steps.
A worker resolves the runner's current platform container after launch and reads
its session-bound request. A separate registered App Group lookup locates the
existing replica. File-change notifications resume the test when actual records
arrive. Container lookup, query execution and response delivery have no separate
short deadlines. The relay remains responsive during these operations. The
existing whole-test and CI job watchdogs stop hung runs; cleanup reaps unfinished
owned reader processes. UI readiness waits and tests of explicit timing behavior
retain their condition checks and bounds.

The retained UI suites need no synchronization server or independent peer.
Core and Native retain real-server synchronization verification.

Green smoke does not certify permissions or system delivery. Historical reports before ADR 0007 include retired iPad cases and do not
establish current iPhone acceptance. Neither simulator UI nor direct intent
`perform()` tests prove external Shortcuts/Siri or physical-device invocation.

## Build once, execute selected coverage

The Linux Native job runs `TskNativeTests` with a pinned Taskwarrior 3.5.0 client,
the real synchronization server and the native probe. The Mac producer runs
`TskNativeAppleTests`, including App Intents and EventKit, using the same fixture
versions. Apple tests have their own SwiftPM target so Linux compilation cannot
silently stand in for their execution. Both jobs use
`scripts/build-taskwarrior-fixture.sh` to verify the official release archive's
SHA-256, build its executable target and install the CLI with its runtime data
under `.build/taskwarrior-install`. Release sources retain the exact `3.5.0`
version contract used by conformance tests. Each discovered sync test runs with a
fresh server/client/secret/database; other tests run together. The test runner
records selections, logs and outcomes, requires an exact completed-method receipt
without skips, rejects missing/ambiguous sync selectors,
and preserves a failing batch while continuing independent cases.

The owned Python proxy and multiprocess fixture unblock inherited `SIGTERM`
before publishing readiness or spawning helpers;
Swift 6.0.3's Linux test runner can otherwise leave it blocked in children and
hang synchronous cleanup after synchronization has finished. A focused regression
requires the actual proxy to terminate after readiness. UTF-8 export assertions
project raw JSON through Python into an array of fields before decoding in Swift,
preserving both canonically equivalent key spellings that the Linux Foundation
JSON-to-dictionary observation path collapses. The byte-exact field, tag and
project assertions remain on actual Taskwarrior exports.

The common UI launcher suppresses animations for functional checks. The row-editor
launcher and explicit animated workspace cases restore them. Results from
suppressed-animation journeys do not certify transition timing or performance.
Direct intent fixtures call the actual `perform()` implementation; their app
readback does not certify external Shortcuts/Siri discovery or invocation.

CI leaves participant traces off. Individual investigations can set
`TEST_RUNNER_TSK_UI_DIAGNOSTICS=1` for their invocation. Receipts coalesce by file on a utility queue, outside input dispatch.
Diagnostic snapshots remain best-effort if a process is killed before the next
flush. Transport acknowledgements and UI outcome assertions are independent of
these optional traces.

The producer and every UI worker explicitly select Xcode 27.2. Simulator
selection requires an available iPhone runtime matching the selected simulator
SDK major/minor, so this toolchain runs iOS 27.2 rather than whichever runtime
happens to be newest on the hosted image. Product and consumer identity checks
remain mandatory.

One Mac producer builds the simulator bridge, controller tests and signed arm64
UI products. It validates intent metadata and App Group entitlements before any
simulator is created. Ordinary builds retain the real synchronization server and
host probe for the unchanged Native tests. Rust caches already exist;
Core/Native Linux Swift builds have separate toolchain-specific caches.

A compressed artifact preserves executable permissions and bundle symlinks.
Workers verify its checksum, Git commit/tree, Xcode version, SDK version/build,
architecture, installed matching runtime versions/builds, and app signature
before installing anything. The producer's immutable artifact ID selects the
products, including on partial reruns. A worker cannot silently consume products
from another source or toolchain.

Full coverage uses two workers after a single shared build. The planner
worker installs the action callback host. The results step compares each
worker's xcresult with its selected methods and fails on missing, unexpected,
repeated or nonpassing tests.

For the PR coverage trial, measure elapsed time from workflow creation through
the final job, including runner queue, build, setup, execution and cleanup.
Compare it with recent smoke PR runs and report each worker's runner time
separately because the two shards can run in parallel.

Every execution worker owns one disposable simulator. Existing isolated
ownership, cleanup traps and `always()` deletion remain. During UI
execution, an asynchronous monitor checks only the owned device. A positively
observed `Shutdown` stops the owned process group and reports infrastructure
exit 74. Missing/slow/invalid queries do not assert device loss. Monitor queries
are bounded and killed/reaped without blocking test execution.
Ordinary test assertions still allow independent methods to finish. The first
failure is annotated immediately, rather than waiting for the suite's last case.

Every UI worker also wraps its unchanged command with
`scripts/capture-ui-host-diagnostics.py`. Before that command starts, the wrapper
starts a host unified-log reader for CoreSimulator, simdiskimaged, related launchd
events and kernel memory-pressure events. It samples load, virtual memory,
memory pressure, swap, disk space and relevant process IDs every 30 seconds,
with initial/final snapshots and runner image/source identity in `capture.json`.
Selected process/termination metadata and faulting frames from up to eight new
simulator/test-process crash reports are retained; full process environments and
raw crash reports are not uploaded. Inherited secret values and common credential
forms are redacted before writing.

The reader stops after 180 minutes without interrupting the worker. Event files
rotate within 8 MiB and resource files within 1 MiB; each selected crash report is
capped at 64 KiB. The wrapper stops/reaps only its own log reader and preserves
the worker's exit status and signal delivery. Collection failures are best-effort
diagnostic gaps, never test acceptance. `capture.json` records logger status,
errors, duration caps and ordered retained files so missing logs remain visible.
Existing diagnostic output is preserved instead of being overwritten. The normal
`always()` result upload includes `.build/ui-host-diagnostics`, even when an
interrupted xcresult cannot be finalized. This capture changes no test selection,
native ownership or assertion deadline and does not dispatch or retry tests.

## Results and gates

Each worker uploads its original xcresult bundles and runtime/transport receipts,
plus `.build/ui-execution.json` with source, attempt, device family, suite,
completed method durations and failures. Job summaries show XCTest duration and
slow methods. Family gate summaries separately show runner queue and occupied
time; unassigned cancellations contribute zero occupied time.

Gates read only the current run attempt. GitHub materializes retained successful
jobs in later attempts; repeated timestamps do not represent new execution.
Missing or nonterminal API results refresh with backoff under a 90-second
monotonic deadline. Actual failed/cancelled/skipped workers and duplicate results
fail immediately. Failure to converge remains red. A stale gate can be rerun
alone; rerunning all UI workers to refresh API state is unnecessary.

Build limit is 35 minutes, including a 20-minute UI build step. Full coverage
has a 150-minute execution limit and a 165-minute worker limit. Each XCTest method retains its 600-second
allowance. These are ceilings, not performance targets. A polling deadline does
not interrupt a blocking XCTest accessibility call.

On-screen keyboard dismissal still requires visible geometry and two stable
samples within 20 seconds. It prefers keyboard frames from the same app snapshot. If that hierarchy omits
the keyboard, the original query against the same owning application supplies
the geometry; absence still fails rather than inventing a keyboard frame. Text replacement focuses the field, sends Command-A, types the replacement,
and checks the resulting value.

Keyboard geometry comes from one snapshot traversal without visiting individual key
contents. Geometry diagnostics print after admission and input, so log output
cannot consume the readiness deadline. Password prompts require valid geometry
from their owning application before querying a native hit point.
Capture typing resumes after a confirmed password interruption only when the
entered text remains an exact prefix; complete readback and durable save are
still required.

Transient GitHub jobs-API HTTP 429/500/502/503/504 responses and request timeouts
retain upstream retries, up to three attempts. Requests and backoff consume the
same 90-second run-ID convergence budget. Authorization errors, malformed responses
and terminal test failures fail immediately; API retries never replay tests.

## Dispatch and retries

Use the helper after publishing a frozen branch:

```sh
python3 scripts/dispatch-ui-tests.py --ref <branch> --suite full \
  --reason 'Verify the full selection at this source revision'
```

It reuses queued/running manual work only for matching source, branch and suite.
To reuse completed successful evidence, supply `--identity <manifest.json>` with
the expected exact source/toolchain/runtime identity from the
`ui-execution-identity` artifact. Without it, success on a matching SHA alone is
insufficient. Failed matching coverage requires diagnosis and a targeted job
rerun; `--force` is reserved for an explicitly reasoned new experiment. Verify the
resulting run SHA. A branch move during admission fails rather than dispatching
an unintended source.

PRs, main pushes and manual dispatches use separate concurrency groups. Repeated manual requests queue instead of cancelling in-flight evidence;
the helper avoids sequential duplicates. Direct Actions-form requests and
simultaneous clients still need inspection: concurrency is not a global cache
or a guarantee against all duplicate dispatch races.

Classify failures before retrying. Refresh a stale gate alone. Fix compilation,
metadata, repeat assertions and changed-code defects. For infrastructure
failures, retry only the affected jobs on the same source revision, preserve
the original verdict, and investigate if the failure recurs.

The **Retry interrupted iPhone CI** workflow checks completed PR runs. GitHub’s
explicit hosted-runner assignment failure can trigger a retry when the job
never acquired a runner or started a step. An iPhone test shard can also retry
on a fresh runner when its xcresult accounts for every selected method and
every failure reports one of three XCTest errors: the app has no process ID,
XCTest could not terminate the previous app, or input event synthesis timed out.

The first run and its artifacts stay in Actions. The retry runs the whole
affected shard and its dependent gate. A sibling assertion failure stays red.
GitHub can retry the failed jobs together when every failure qualifies or is
the iPhone rollup. An unassigned job and an interrupted XCTest session are
separate recovery cases. A repeated confirmed interruption of the same kind
in the same job and workflow run requires investigation. The workflow checks
the current PR head and attempt before requesting a retry and runs its code
from the default branch.

Documentation-only pushes to `main` run routing and named UI workers on Linux
without Xcode or simulators. Unknown, mixed, empty or invalid push diffs run
normal tests. PRs and manual dispatch always request test coverage. The
installable Release workflow runs automatically for every PR and supports
[manual rebuilds](../../ci/README.md).

Inspect selections without booting a simulator:

```sh
python3 scripts/plan-ui-tests.py full
python3 scripts/ui-test-selection.py select full iPhone --partition row-editing
python3 scripts/test-ui-test-selection.py
```

Dependency management and its dedicated navigation journey were retired by the
user on 2026-11-17. Retained row notes, waiting dates, activity and external
task-navigation assertions keep their existing deadlines. Imported Taskwarrior
fields and read-only filter compatibility remain preserved.

## Durable data readback

Capture, bulk project changes, corrected tags, edited notes and completion, and
timed midnight use direct Native readback.
The UI still performs the real edit, validation and save/Apply actions. The runner
opens that UUID-named fixture replica with TaskChampion's
read-only, existing-storage mode and returns actual records to the XCTest assertions.
It obtains the app's registered App Group path through simctl, preserves native
admission locks, and never substitutes an in-app action or changes task data.
Readback does not require app termination: the organization scenario keeps the
app in the foreground for its persisted project check. Scenarios that verify
relaunch behavior retain their explicit lifecycle steps.

Requests and responses bind the run session, nonce, replica, method and checkpoint.
The selected methods declare required checkpoints; missing, duplicate, expired or
failed queries cannot produce green coverage. Artifacts retain the Native responses
and checkpoint summary. Use scripts/run-ui-tests.sh on its owned isolated simulator
with the built host probe/library; a bare Xcode test run lacks this host readback.
Every UI producer packages the host probe.
UI-specific presentation, validation, navigation, keyboard and system-delivery
assertions remain. The editor-handoff bulk-selection method was explicitly retired
by the user; bulk selection itself remains supported. The bulk-date apply/cancel/
mixed-fields/relaunch UI journey was also retired by explicit user decision.
Bulk-date product behavior, Core/Native checks, failed-Apply UI and the on-demand
picker-motion check remain.
