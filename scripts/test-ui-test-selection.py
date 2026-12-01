import importlib.util
import json
import os
import pathlib
import subprocess
import tempfile
import unittest
from unittest.mock import patch


ROOT = pathlib.Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("ui_selection", ROOT / "scripts/ui-test-selection.py")
selection = importlib.util.module_from_spec(spec)
spec.loader.exec_module(selection)
PHONE = "-only-testing:TskUITests/TskUITests/testCaptureReviewCancelSaveAndRelaunch"


class SelectionTests(unittest.TestCase):
    def test_smoke_is_the_two_reviewed_product_journeys(self):
        filters = selection.selection("smoke", "iPhone")
        self.assertEqual(selection.selected_methods(filters), {
            "TskUITests/TskUITests/testCaptureReviewCancelSaveAndRelaunch",
            "TskUITests/TaskRowEditingUITests/testOutsideSaveValidationPickersAndDurableCompletion",
        })
        self.assertTrue(all(item.count("/") == 2 for item in filters))

    def test_full_covers_every_journey_except_the_two_local_measurements(self):
        full = selection.selected_methods(selection.selection("full", "iPhone"))
        probes = {
            "TskUITests/TaskBulkSelectionUITests/testPlannerInteractionFrameIntervals",
            "TskUITests/TaskRowEditingUITests/testNativeProjectMenuActionsSurviveRepeatedPopoverDismissal",
        }
        self.assertEqual(full, selection.test_methods() - probes)
        self.assertEqual(len(full), 34)
        for suite in selection.SUITES:
            with self.assertRaisesRegex(ValueError, "Only iPhone"):
                selection.selection(suite, "iPad")
        with self.assertRaisesRegex(ValueError, "Unknown UI suite"):
            selection.selection("diagnostic", "iPhone")

    def test_unregistered_or_duplicate_methods_fail_selection(self):
        available = selection.test_methods()
        with patch.object(selection, "test_methods", return_value=available | {"TskUITests/NewTests/testNew"}):
            with self.assertRaisesRegex(ValueError, "explicit cadence.*NewTests/testNew"):
                selection.selection("full", "iPhone")
        with patch.object(selection, "LOCAL_PROBES", selection.LOCAL_PROBES + (selection.FULL[0],)):
            with self.assertRaisesRegex(ValueError, "exactly one cadence"):
                selection.selection("full", "iPhone")

    def test_discovery_includes_inline_actor_attributes(self):
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory)
            (path / "ActorTests.swift").write_text("""import XCTest
@MainActor final class ActorTests: XCTestCase {
    @MainActor func testInlineAttribute() {}
    @MainActor
    func testSeparateAttribute() {}
    func testPlain() {}
}
""")
            with patch.object(selection, "TEST_ROOT", path):
                self.assertEqual(selection.test_methods(), {
                    "TskUITests/ActorTests/testInlineAttribute",
                    "TskUITests/ActorTests/testSeparateAttribute",
                    "TskUITests/ActorTests/testPlain",
                })

    def test_shards_cover_full_once(self):
        full = selection.selected_methods(selection.selection("full", "iPhone"))
        seen = set()
        for partition, count in (("workspace", 12), ("planner", 11), ("row-editing", 11)):
            result = subprocess.run(["python3", str(ROOT / "scripts/ui-test-selection.py"), "select", "full", "iPhone", "--partition", partition], capture_output=True, text=True, check=True)
            selected = selection.selected_methods(result.stdout.splitlines())
            self.assertEqual(len(selected), count)
            self.assertTrue(seen.isdisjoint(selected))
            seen.update(selected)
        self.assertEqual(seen, full)

    def test_renamed_and_unknown_selectors_fail_instead_of_disappearing(self):
        with patch.object(selection, "test_methods", return_value=set()):
            with self.assertRaisesRegex(ValueError, "Unknown UI test selector"):
                selection.selection("smoke", "iPhone")
        for filters in (["-only-testing:TskUITests/MissingTests"], [PHONE, "-only-testing:TskUITests/MissingTests"],
                        [PHONE, "-skip-testing:TskUITests/MissingTests"]):
            with self.subTest(filters=filters), self.assertRaisesRegex(ValueError, "Unknown UI test selector"):
                selection.requires_action_fixture(filters)


    def test_filters_control_action_fixture_requirements(self):
        self.assertFalse(selection.requires_action_fixture([PHONE]))
        with self.assertRaisesRegex(ValueError, "contains no UI tests"):
            selection.requires_action_fixture([PHONE, PHONE.replace("-only-testing:", "-skip-testing:")])
        for cls in ("TaskActionURLUITests", "TaskNavigationUITests"):
            self.assertTrue(selection.requires_action_fixture(["-only-testing:TskUITests/" + cls]))


RUNNER_CASE = "-only-testing:TskUITests/TaskPresentationUITests/testOccurrenceCircleCompletionAndGenuineFailureKeepSeriesScope"


class RunnerTests(unittest.TestCase):
    def run_runner(self, filters=(), main_status=0, prebuilt=False, owned_ci=False):
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            test_home = root / "home"
            test_home.mkdir()
            if prebuilt:
                (root / "DerivedData/Build/Products/Debug-iphonesimulator/Tsk.app").mkdir(parents=True)
            (root / "probe").write_text("#!/bin/sh\nexit 1\n")
            (root / "probe").chmod(0o755)
            (root / "library.dylib").touch()
            log = root / "calls.jsonl"
            tool = root / "tool"
            tool.write_text("""#!/usr/bin/env python3
import json, os, pathlib, sys
name = pathlib.Path(sys.argv[0]).name
args = sys.argv[1:]
with open(os.environ['UI_TEST_COMMAND_LOG'], 'a') as output:
    output.write(json.dumps({'name': name, 'args': args}) + '\\n')
if name == 'xcrun' and args[:4] == ['simctl', 'list', 'devices', 'booted']:
    print(json.dumps({'devices': {}}))
if name == 'xcodebuild' and 'test-without-building' in args:
    sys.exit(int(os.environ['UI_TEST_MAIN_STATUS']))
""")
            tool.chmod(0o755)
            for name in ("xcrun", "xcodebuild", "osascript", "codesign"):
                (root / name).symlink_to(tool)
            environment = {key: value for key, value in os.environ.items() if not key.startswith(("TSK_", "TEST_RUNNER_"))}
            environment.update(HOME=str(test_home), PATH=str(root) + os.pathsep + os.environ["PATH"], UI_TEST_COMMAND_LOG=str(log), UI_TEST_MAIN_STATUS=str(main_status), CI="false")
            environment.update(TSK_NATIVE_PROBE_BINARY=str(root / "probe"), TSK_TASKCHAMPION_LIBRARY=str(root / "library.dylib"))
            if owned_ci:
                environment.update(CI="true", TEST_RUNNER_TSK_UI_ISOLATED_SIMULATOR="1", TSK_EVENTKIT_EVIDENCE_DIR=str(root / "evidence"))
            result = subprocess.run([
                "/bin/bash", str(ROOT / "scripts/run-ui-tests.sh"), "owned-test-device",
                "-project", "Tsk.xcodeproj", "-scheme", "Tsk", *filters,
                "-derivedDataPath", str(root / "DerivedData"), "-resultBundlePath", str(root / "Results.xcresult"),
            ], env=environment, capture_output=True, text=True, timeout=30)
            calls = [json.loads(line) for line in log.read_text().splitlines()]
            return result, calls

    def test_non_readback_selection_builds_once_without_action_fixture_install(self):
        result, calls = self.run_runner([RUNNER_CASE])
        self.assertEqual(result.returncode, 0, result.stderr)
        builds = [call["args"] for call in calls if call["name"] == "xcodebuild"]
        self.assertEqual(len(builds), 2)
        self.assertIn("build-for-testing", builds[0])
        self.assertIn("test-without-building", builds[1])
        self.assertFalse(any("TskActionFixture.app" in argument for call in calls for argument in call["args"]))
        self.assertTrue(any(call["args"] == ["simctl", "shutdown", "owned-test-device"] for call in calls))

    def test_full_executes_once_and_preserves_failure_and_cleanup(self):
        result, calls = self.run_runner(main_status=65, owned_ci=True)
        self.assertEqual(result.returncode, 65, result.stderr)
        executions = [call["args"] for call in calls if call["name"] == "xcodebuild" and "test-without-building" in call["args"]]
        self.assertEqual(len(executions), 1)
        self.assertTrue(any("TskActionFixture.app" in argument for call in calls for argument in call["args"]))
        self.assertTrue(any(call["args"] == ["simctl", "shutdown", "owned-test-device"] for call in calls))

    def test_url_navigation_installs_its_action_callback_host(self):
        result, calls = self.run_runner(["-only-testing:TskUITests/TaskNavigationUITests"])
        self.assertEqual(result.returncode, 0, result.stderr)
        installs = [call["args"] for call in calls if call["name"] == "xcrun" and call["args"][:2] == ["simctl", "install"]]
        self.assertTrue(any(call[-1].endswith("TskActionFixture.app") for call in installs))

    def test_non_readback_main_failure_is_preserved(self):
        result, calls = self.run_runner([RUNNER_CASE], main_status=65)
        self.assertEqual(result.returncode, 65, result.stderr)
        self.assertTrue(any(call["args"] == ["simctl", "shutdown", "owned-test-device"] for call in calls))

    def test_prebuilt_selection_executes_without_repeating_the_build(self):
        result, calls = self.run_runner(["--skip-build", RUNNER_CASE], prebuilt=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        builds = [call["args"] for call in calls if call["name"] == "xcodebuild"]
        self.assertEqual(len(builds), 1)
        self.assertIn("test-without-building", builds[0])
        self.assertNotIn("--skip-build", builds[0])

    def test_green_execution_without_native_checkpoints_fails_closed(self):
        result, _ = self.run_runner([PHONE], owned_ci=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Native readback incomplete", result.stdout)

    def test_prebuilt_mode_rejects_missing_products(self):
        result, calls = self.run_runner(["--skip-build", RUNNER_CASE])
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(any(call["name"] == "xcodebuild" for call in calls))


    def test_owned_selection_executes_through_the_boundary_wrapper(self):
        result, calls = self.run_runner([RUNNER_CASE], owned_ci=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        executions = [call for call in calls if call["name"] == "xcodebuild" and "test-without-building" in call["args"]]
        self.assertEqual(len(executions), 1)


if __name__ == "__main__":
    unittest.main()
