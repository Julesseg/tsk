# Planner animation timing on iPhone

## Reproduce

Use the [planner benchmark](ci-test-tiers.md#measuring-planner-interactions)
with `TEST_RUNNER_TSK_PLANNER_ROW_BENCHMARK=1` and `ARCHS=arm64`. For the baseline
at `763e2543`, apply just the benchmark changes from this PR. Use separate
build directories, the same simulator and fresh result bundles.

On 2026-12-19, both builds used Xcode 27.3 (27C47), an iPhone 15 Pro simulator
on iOS 27.2, standard text size, portrait, Debug with Swift `-O`, debug dylib
off, release simulator bridge and animations on. After functional tests warmed
the simulator, the run order was original, revised, revised, original. Each
launch used a fresh replica, the same fixed clock, 27 tasks and an empty
calendar. No builds ran alongside the comparison.

Each of the three passes per launch scrolls 240 points up and back, swipes
to tomorrow and back, opens the first row and saves by tapping outside,
completes one timed task, then drags another below the same neighbor. The
completed and dragged tasks advance each pass. The test checks movement,
the destination day, opening and closing, the completed control and reversed
row order. A stationary swipe failed the initial setup check and was replaced
with a controlled drag. The comparison includes all six samples per build.

## Main-thread callback gaps

The revised build in this table corresponds to `78182cf7`. The row closing
change described below came after these measurements.

Each cell gives original → revised in milliseconds. Peak is the longest
late callback interval overlapping the interaction as defined in the
[benchmark](ci-test-tiers.md#measuring-planner-interactions). Range is the
smallest and largest of the six peaks. Excess sums time beyond 17 ms for
gaps longer than 25 ms inside the measurement window. Drag uses the entire
action window, including XCTest overhead.

| Interaction | Median peak | Peak range | Median excess |
| --- | ---: | ---: | ---: |
| Scroll up and back | 126.5 → 109 | 100–168 → 99–132 | 309.5 → 166.5 |
| Expand | 538.5 → 299.5 | 149–766 → 148–370 | 355.5 → 319 |
| Collapse | 115.5 → 99.5 | 96–382 → 84–152 | 253 → 210 |
| Complete | 178 → 121.5 | 75–573 → 61–491 | 355.5 → 253.5 |
| Day round trip | 282.5 → 161 | 111–553 → 109–213 | 710 → 437.5 |
| Drag reorder | 239.5 → 147 | 90–1392 → 90–320 | 1267 → 912 |

The baseline recording showed the clearest stops and jumps on day changes
and during the row reveal and collapse. Scrolling and neighbor movement
during drag were uneven. Completion showed a delayed checkmark. The probe
also captures time spent responding to XCTest accessibility queries.
Simulator load varied, particularly in the first original run. The two
original runs had median day peaks of 459 and 127 ms. The two revised runs
had 207 and 148 ms. Individual runs can reverse the result.

## What changed

Temporary body counters on the original build showed a median of 81 row
content evaluations for one completion, 162 for reordering, and 109 gesture
view evaluations on a scroll round trip. A diagnostic version passed only
each row's own state into its content, kept dates with their page and sent
geometry directly to the gesture handlers. Those counts fell to 5, 12 and 0,
but callback timing was inconsistent. The measured version also keeps the
original list identities and replaces a second SwiftUI hierarchy for each
accessibility label with text carrying the same task information. The table
uses builds without the counters. It measures the combined change.

The reveal, dimming, checkmark, reorder, refresh and page animations keep
their existing timing and Reduce Motion branches. The 491 ms completion
outlier and the remaining pauses warrant physical iPhone profiling.
These 60 Hz display-link samples cannot establish presented frames or
ProMotion pacing. System Reduce Motion and spoken VoiceOver were not tested.

## Row closing follow-up

In `testRemovingScheduledKeepsEditorOpenUntilTaskLeavesToday`, the first
close leaves the task unchanged. The second follows removal of its scheduled
date. Recordings on the same simulator with animations enabled showed the
time, tags, priority and project controls turning grey before the row shrank.
With the fix, they kept their color until collapse began in both cases.
The recordings show visual order only. Tap latency was not measured.

An unchanged row now skips the save and list refresh. After a successful
write, the row collapses while the list refreshes. The list keeps the row
in place until both finish. A failed write leaves the draft open.
