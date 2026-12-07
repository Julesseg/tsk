import importlib.util
import contextlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parent.parent


def load(name):
    spec = importlib.util.spec_from_file_location(name.replace('-', '_'), ROOT / 'scripts' / (name + '.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


plan = load('plan-ui-tests')
products = load('ui-build-products')
dispatch = load('dispatch-ui-tests')
boundaries = load('relay-ui-test-boundaries')
summary = load('summarize-ui-execution')


class ExecutionTests(unittest.TestCase):
    def test_driver_retry_requires_complete_coverage_and_only_known_xctest_failures(self):
        names = ['Row/preview()', 'Row/ghost()']
        failures = [
            dict(testIdentifierString=names[0], failureText='Failed to synthesize event: Timed out while synthesizing event.'),
            dict(testIdentifierString=names[1], failureText='Failed to terminate com.julesseguin.tsk:7474: Failed to terminate com.julesseguin.tsk:0'),
        ]
        result = dict(result='Failed', totalTestCount=2, failedTests=2, testFailures=failures)
        bundle = dict(summary=result, tests=[dict(name=name, result='Failed') for name in names])
        record = dict(bundles=[bundle], errors=[], coverage_errors=['Did not pass: ' + ', '.join(sorted(names))])
        self.assertTrue(summary.only_driver_failures(record))
        for message in ("Application 'com.julesseguin.tsk' does not have a process ID", 'XCTAssertTrue failed', ''):
            failures[0]['failureText'] = message
            self.assertEqual(summary.only_driver_failures(record), message.startswith('Application'))
        failures[0]['failureText'] = "Application 'com.julesseguin.tsk' does not have a process ID"
        self.assertFalse(summary.only_driver_failures(dict(record, coverage_errors=record['coverage_errors'] + ['Missing: Row/edit'])))
        self.assertFalse(summary.only_driver_failures(dict(record, errors=['incomplete result'])))
        failures.pop()
        self.assertFalse(summary.only_driver_failures(record))

    def test_worker_launches_retained_selections_without_a_sync_fixture(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'App').mkdir()
            scripts = root / 'scripts'
            scripts.mkdir()
            shutil.copy(ROOT / 'scripts/run-ui-worker.sh', scripts)
            (scripts / 'ui-test-selection.py').symlink_to(ROOT / 'scripts/ui-test-selection.py')
            recorder = 'import json, os, sys; from pathlib import Path; Path(os.environ["WORKER_ARGUMENTS"]).write_text(json.dumps(sys.argv[1:]))\n'
            (scripts / 'record-arguments.py').write_text(recorder)
            (scripts / 'run-ui-tests.sh').write_text('exec python3 ../scripts/record-arguments.py "$@"\n')
            for suite, partition in [('full', 'planner'), ('smoke', 'all'), ('full', 'row-editing')]:
                with self.subTest(suite=suite, partition=partition):
                    receipt = root / 'arguments.json'
                    receipt.unlink(missing_ok=True)
                    environment = dict(os.environ, UI_SUITE=suite, UI_FAMILY='iPhone', UI_PARTITION=partition, APP_NAME='Tsk', WORKER_ARGUMENTS=str(receipt))
                    result = subprocess.run(['/bin/bash', str(scripts / 'run-ui-worker.sh'), 'owned'], cwd=root / 'App', env=environment, capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    arguments = json.loads(receipt.read_text())
                    self.assertEqual(arguments[:2], ['owned', '--skip-build'])
                    self.assertEqual([value for value in arguments if value.startswith('-only-testing:')], plan.selection.selection(suite, 'iPhone', partition))

    def test_plans_keep_two_iphone_full_workers_and_one_smoke_worker(self):
        full = plan.plan('full')
        self.assertEqual(full['families'], ['iPhone'])
        self.assertEqual(len(full['matrix']['include']), 2)
        self.assertEqual(full['matrix']['include'], [dict(family='iPhone', partition='planner'), dict(family='iPhone', partition='row-editing')])
        smoke = plan.plan('smoke')
        self.assertEqual(smoke['families'], ['iPhone'])
        self.assertEqual(len(smoke['matrix']['include']), 1)
        plan.validate_source('frozen', 'frozen')
        plan.validate_source(None, 'current')
        with self.assertRaisesRegex(ValueError, 'Branch moved'):
            plan.validate_source('frozen', 'different')

    def test_products_reject_source_toolchain_and_runtime_mismatches(self):
        identity = dict(source='sha', tree='tree', sdk='27.0', runtimes=['27.0-build'])
        products.verify_identity(identity, dict(identity))
        for key in identity:
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, key):
                products.verify_identity(identity, dict(identity, **{key: 'different'}))

    def test_replay_requires_an_ancestor_with_unchanged_product_sources(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            def git(*args):
                return subprocess.check_output(['git', *args], cwd=root, text=True, stderr=subprocess.PIPE).strip()
            git('init', '-q')
            git('config', 'user.name', 'CI replay tests')
            git('config', 'user.email', 'ci@example.invalid')
            (root / 'App').mkdir()
            source_file = root / 'App/Test.swift'
            source_file.write_text('original')
            git('add', 'App')
            git('commit', '-qm', 'original')
            source = git('rev-parse', 'HEAD')
            git('commit', '-qm', 'diagnostics', '--allow-empty')
            diagnostics = git('rev-parse', 'HEAD')
            self.assertEqual(products.replay_identity(dict(source=diagnostics), source, root),
                             dict(source=source, tree=git('rev-parse', source + '^{tree}')))
            with self.assertRaises(subprocess.CalledProcessError):
                products.replay_identity(dict(source=source), diagnostics, root)
            source_file.write_text('changed')
            git('commit', '-qam', 'changed')
            with self.assertRaises(subprocess.CalledProcessError):
                products.replay_identity(dict(source=git('rev-parse', 'HEAD')), source, root)

    def test_product_transfer_preserves_executables_links_and_detects_corruption(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            app = root / '.build/ui/Build/Products/Debug-iphonesimulator/Tsk.app'
            app.mkdir(parents=True)
            (app / 'Tsk').write_bytes(b'executable')
            (app / 'Tsk').chmod(0o755)
            (app / 'Current').symlink_to('Tsk')
            (root / '.build/ui-tools').mkdir()
            archive = root / 'transfer/ui-products.tar.gz'
            def run(command):
                with patch.object(sys, 'argv', ['products', command, '--root', str(root), '--archive', str(archive)]), patch.object(products, 'identity', return_value=dict(source='fixed')), patch.object(products.subprocess, 'run'):
                    products.main()
            run('pack')
            shutil.rmtree(root / '.build/ui')
            shutil.rmtree(root / '.build/ui-tools')
            run('unpack')
            self.assertEqual((app / 'Current').read_bytes(), b'executable')
            self.assertTrue((app / 'Tsk').stat().st_mode & 0o111)
            with archive.open('ab') as output:
                output.write(b'corrupt')
            with self.assertRaisesRegex(ValueError, 'checksum'):
                run('unpack')

    def test_dispatch_deduplicates_only_matching_source_branch_and_coverage(self):
        run = dict(id=1, head_sha='fixed', head_branch='branch', event='workflow_dispatch', display_title='CI · full · verification', status='in_progress', conclusion=None, html_url='https://example.test/run')
        self.assertEqual(dispatch.matching_run([run], 'fixed', 'branch', 'full'), run)
        for sha, branch, suite in [('other', 'branch', 'full'), ('fixed', 'other', 'full'), ('fixed', 'branch', 'smoke')]:
            self.assertIsNone(dispatch.matching_run([run], sha, branch, suite))
        complete = dict(run, status='completed', conclusion='success')
        self.assertIsNone(dispatch.matching_run([complete], 'fixed', 'branch', 'full'))
        self.assertIsNone(dispatch.matching_run([complete], 'fixed', 'branch', 'full', dict(runtime='target'), lambda run: dict(runtime='other')))
        self.assertEqual(dispatch.matching_run([complete], 'fixed', 'branch', 'full', dict(runtime='target'), lambda run: dict(runtime='target')), complete)
        self.assertIsNone(dispatch.matching_run([dict(complete, conclusion='failure')], 'fixed', 'branch', 'full', {}, lambda run: {}))
        with self.assertRaisesRegex(ValueError, 'awaiting'):
            dispatch.matching_run([run], 'fixed', 'branch', 'full', dict(runtime='target'), lambda run: None)
        with self.assertRaisesRegex(ValueError, 'different'):
            dispatch.matching_run([run], 'fixed', 'branch', 'full', dict(runtime='target'), lambda run: dict(runtime='other'))

    def test_device_monitor_stops_only_for_positive_owned_device_shutdown(self):
        for state, expected in [('Booted', False), ('Shutdown', True), ('missing', False)]:
            with self.subTest(state=state):
                now = [0]
                events = []
                data = dict(devices=dict(runtime=[] if state == 'missing' else [dict(udid='owned', state=state)]))
                command = [sys.executable, '-c', 'import sys;sys.stdout.write(' + repr(json.dumps(data)) + ')']
                monitor = boundaries.DeviceMonitor('owned', lambda *args, **kwargs: events.append((args, kwargs)), command, clock=lambda: now[0])
                try:
                    now[0] = 15
                    self.assertFalse(monitor.poll())
                    monitor.process.wait(timeout=3)
                    self.assertEqual(monitor.poll(), expected)
                    self.assertEqual(bool(events), expected)
                finally:
                    monitor.close()

    def test_stalled_monitor_is_killed_and_does_not_assert_device_loss(self):
        now = [0]
        monitor = boundaries.DeviceMonitor('owned', lambda *args, **kwargs: None, [sys.executable, '-c', 'import time;time.sleep(10)'], clock=lambda: now[0])
        try:
            now[0] = 15
            self.assertFalse(monitor.poll())
            child = monitor.process
            now[0] = 18
            self.assertFalse(monitor.poll())
            child.wait(timeout=3)
            self.assertIsNotNone(child.returncode)
        finally:
            monitor.close()

    def test_slow_query_reap_cannot_abort_ui_execution(self):
        now = [0]
        events = []
        child = subprocess.Popen([sys.executable, '-c', 'import time;time.sleep(10)'])
        original_wait = child.wait
        reaped = threading.Event()
        def delayed_wait(timeout=None):
            if timeout is not None:
                raise subprocess.TimeoutExpired(child.args, timeout)
            result = original_wait()
            reaped.set()
            return result
        monitor = boundaries.DeviceMonitor('owned', lambda *args, **kwargs: events.append((args, kwargs)), clock=lambda: now[0])
        try:
            with patch.object(boundaries.subprocess, 'Popen', return_value=child), patch.object(child, 'wait', side_effect=delayed_wait):
                now[0] = 15
                self.assertFalse(monitor.poll())
                now[0] = 18
                self.assertFalse(monitor.poll())
                self.assertTrue(reaped.wait(timeout=2))
                self.assertIsNone(monitor.process)
                self.assertFalse(any(event[0][0] == 'owned-device-unavailable' for event in events))
        finally:
            if child.poll() is None:
                child.kill()
            original_wait(timeout=3)
            monitor.close()

    def test_method_boundaries_retain_initial_failure_and_later_independent_results(self):
        with tempfile.TemporaryDirectory() as directory:
            capture = boundaries.BoundaryCapture('owned', directory)
            with contextlib.redirect_stdout(io.StringIO()):
                capture.line(b"Test Case '-[TskUITests.TaskRowEditingUITests testEdit]' failed (5.000 seconds).")
                capture.line(b"Test Case '-[TskUITests.TaskRowEditingUITests testOther]' passed (2.000 seconds).")
            self.assertEqual([event['outcome'] for event in capture.events if event['event'] == 'method-end'], ['failed', 'passed'])
            self.assertEqual(sum(event['event'] == 'first-test-failure' for event in capture.events), 1)

    def test_device_archive_builds_only_the_device_rust_architecture(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'scripts').mkdir()
            shutil.copy(ROOT / 'scripts/build-native.sh', root / 'scripts')
            target = root / 'target/aarch64-apple-ios/release'
            target.mkdir(parents=True)
            (target / 'libtsk_taskchampion.a').write_bytes(b'device')
            tool = root / 'tool'
            tool.write_text('#!/bin/sh\nprintf "%s %s\\n" "$0" "$*" >> "$BUILD_COMMANDS"\n')
            tool.chmod(0o755)
            for name in ('rustup', 'cargo', 'lipo'):
                (root / name).symlink_to(tool)
            log = root / 'calls'
            environment = dict(os.environ, PATH=str(root) + os.pathsep + os.environ['PATH'], CARGO_TARGET_DIR=str(root / 'target'), BUILD_COMMANDS=str(log))
            subprocess.run(['/bin/bash', str(root / 'scripts/build-native.sh'), 'device'], env=environment, check=True)
            calls = log.read_text()
            self.assertIn('--target aarch64-apple-ios', calls)
            self.assertNotIn('aarch64-apple-ios-sim', calls)
            self.assertNotIn('x86_64', calls)
            self.assertNotIn('/lipo', calls)
            self.assertEqual((root / 'Native/Artifacts/iphoneos/libtsk_taskchampion.a').read_bytes(), b'device')

    def test_result_summary_uses_completed_method_durations(self):
        methods = summary.test_methods([dict(name='suite', children=[dict(nodeType='Test Case', name='edit', nodeIdentifier='Row/edit', durationInSeconds=42, result='Failed')])])
        self.assertEqual(methods, [dict(name='Row/edit', seconds=42, result='Failed')])

    def test_exact_coverage_rejects_missing_extra_repeated_and_skipped_methods(self):
        passed = dict(name='Row/save()', result='Passed')
        expected = {'Row/save', 'Row/reopen'}
        self.assertEqual(summary.coverage_errors(expected, [passed, dict(name='Row/reopen()', result='Passed')]), [])
        self.assertEqual(summary.coverage_errors(expected, [passed, passed, dict(name='Other/read()', result='Skipped')]),
                         ['Missing: Row/reopen', 'Unexpected: Other/read', 'Repeated: Row/save', 'Did not pass: Other/read()'])

    def test_failure_timing_spans_share_and_main_without_hiding_the_first_failure(self):
        share = dict(finishedUTC='2026-10-31T00:02:00+00:00', events=[dict(event='xcodebuild-start', receivedUTC='2026-10-31T00:00:00+00:00'), dict(event='first-test-failure', receivedUTC='2026-10-31T00:01:00+00:00', method='Share/edit')])
        main = dict(finishedUTC='2026-10-31T00:10:00+00:00', events=[dict(event='xcodebuild-start', receivedUTC='2026-10-31T00:03:00+00:00'), dict(event='first-test-failure', receivedUTC='2026-10-31T00:05:00+00:00', method='Row/edit')])
        timing = summary.failure_timing([main, share])
        self.assertEqual(timing['method'], 'Share/edit')
        self.assertEqual(timing['seconds_to_failure'], 60)
        self.assertEqual(timing['seconds_after_failure'], 540)
        self.assertIsNone(summary.failure_timing([]))


if __name__ == '__main__':
    unittest.main()
