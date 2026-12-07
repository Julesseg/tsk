import importlib.util
from pathlib import Path
import unittest
from unittest.mock import Mock, call, patch


spec = importlib.util.spec_from_file_location('retry', Path(__file__).with_name('retry-ci-runner.py'))
retry = importlib.util.module_from_spec(spec)
spec.loader.exec_module(retry)

REPO = 'repos/example/tsk'
RUN = f'{REPO}/actions/runs/50'
PR = f'{REPO}/pulls?state=open&head=example%3Aagent%2Fchange'
BUILD = 'App · Shared UI products'
PLANNER = 'App · UI shard (iPhone, planner)'
ROW = 'App · UI shard (iPhone, row-editing)'
SHA = 'a' * 40


def worker(name, job_id, **changes):
    return dict(dict(name=name, id=job_id, status='completed', conclusion='cancelled',
                     labels=['xcode-27'], runner_id=0, steps=[]), **changes)


class RunnerRetryTests(unittest.TestCase):
    def setUp(self):
        self.run = dict(path='.github/workflows/ci.yml', event='pull_request', status='completed',
                        conclusion='failure', run_attempt=1, head_sha=SHA, head_branch='agent/change',
                        head_repository={'owner': {'login': 'example'}}, pull_requests=[{'number': 42}])
        self.gate = dict(name=retry.UI_GATE, status='completed', conclusion='failure')
        self.annotation = [[dict(annotation_level='failure', message=retry.NOT_ACQUIRED)]]
        self.responses = {
            RUN: self.run,
            f'{RUN}/attempts/1/jobs': [dict(jobs=[worker(BUILD, 1), self.gate])],
            f'{REPO}/check-runs/1/annotations': self.annotation,
            PR: [[{'number': 42, 'head': {'sha': SHA}}]],
            f'{RUN}/rerun-failed-jobs': None,
        }

    def check(self, expected, side_effect=None, attempt=1, target=None):
        api = Mock(side_effect=side_effect or (lambda path, **_: self.responses[path]))
        with patch.object(retry, 'api', api):
            self.assertEqual(retry.retry('example/tsk', 50, attempt), expected)
        posts = [request for request in api.call_args_list if request.kwargs.get('post')]
        self.assertEqual(posts, [call(target or f'{RUN}/rerun-failed-jobs', post=True)] if expected else [])
        return api

    def test_build_assignment_failure_and_dependent_gate_retry_once(self):
        self.check(True)

    def test_both_shards_can_be_retried_together_across_pages(self):
        self.responses[f'{RUN}/attempts/1/jobs'] = [dict(jobs=[worker(PLANNER, 1)]),
                                                    dict(jobs=[worker(ROW, 2), self.gate])]
        self.responses[f'{REPO}/check-runs/2/annotations'] = self.annotation
        self.check(True)

    def test_unknown_cancellation_is_not_retried(self):
        self.responses[f'{REPO}/check-runs/1/annotations'] = [[]]
        self.check(False)

    def test_started_jobs_and_mixed_failures_are_not_retried(self):
        for job in (worker(PLANNER, 2, runner_id=100, steps=[{'name': 'Set up job'}]),
                    worker(PLANNER, 2, conclusion='failure'),
                    dict(name='Core', status='completed', conclusion='failure')):
            with self.subTest(job=job['name'], conclusion=job['conclusion']):
                self.responses[f'{RUN}/attempts/1/jobs'] = [dict(jobs=[worker(BUILD, 1), self.gate, job])]
                self.check(False)

    def test_driver_interruption_retries_just_its_shard_alongside_an_assertion(self):
        def started(name, identifier):
            return worker(name, identifier, conclusion='failure', runner_id=9,
                          steps=[dict(name=step, conclusion='failure') for step in ('Run prebuilt UI tests', 'Summarize UI execution')])
        self.responses[f'{RUN}/attempts/1/jobs'] = [dict(jobs=[started(ROW, 2), started(PLANNER, 3), self.gate])]
        self.responses[f'{REPO}/check-runs/2/annotations'] = [[dict(annotation_level='notice', message='All failed cases reported an XCTest driver interruption.')]]
        self.responses[f'{REPO}/check-runs/3/annotations'] = [[]]
        target = f'{REPO}/actions/jobs/2/rerun'
        self.responses[target] = None
        self.check(True, target=target)
        notices = self.responses[f'{REPO}/check-runs/2/annotations'][0]
        notices.append(dict(annotation_level='failure', title='Native readback incomplete', message='Missing checkpoint'))
        self.check(False)
        notices.pop()
        self.responses[RUN] = dict(self.run, run_attempt=2)
        self.responses[f'{RUN}/attempts/2/jobs'] = self.responses[f'{RUN}/attempts/1/jobs']
        self.responses[f'{RUN}/jobs?filter=all&per_page=100'] = [dict(jobs=[dict(started(ROW, 8), run_attempt=1)])]
        self.responses[f'{REPO}/check-runs/8/annotations'] = [notices.copy()]
        self.check(False, attempt=2)
        self.responses[f'{REPO}/check-runs/8/annotations'] = [[]]
        self.check(True, attempt=2, target=target)
        self.responses[RUN] = self.run
        self.responses[f'{RUN}/attempts/1/jobs'][0]['jobs'][0]['steps'].append(dict(name='Upload test results', conclusion='failure'))
        self.check(False)

    def test_assignment_after_started_work_gets_one_fresh_runner(self):
        self.responses[RUN] = dict(self.run, run_attempt=2)
        self.responses[f'{RUN}/attempts/2/jobs'] = [dict(jobs=[worker(ROW, 1), self.gate])]
        history = f'{RUN}/jobs?filter=all&per_page=100'
        self.responses[history] = [dict(jobs=[worker(ROW, 9, run_attempt=1, conclusion='failure', runner_id=99)])]
        self.check(True, attempt=2)
        self.responses[f'{REPO}/check-runs/9/annotations'] = self.annotation
        self.responses[history] = [dict(jobs=[worker(ROW, 9, run_attempt=1)])]
        self.check(False, attempt=2)

    def test_rollup_failure_alone_does_not_retry(self):
        self.responses[f'{RUN}/attempts/1/jobs'] = [dict(jobs=[self.gate])]
        self.check(False)

    def test_does_not_retry_cancelled_non_pr_or_superseded_attempt(self):
        original = self.run.copy()
        for field, value in (('conclusion', 'cancelled'), ('event', 'push'), ('run_attempt', 2),
                             ('path', '.github/workflows/release.yml')):
            with self.subTest(field=field):
                self.responses[RUN] = dict(original, **{field: value})
                self.assertEqual(self.check(False).call_args_list, [call(RUN)])

    def test_closed_and_superseded_pull_requests_do_not_retry(self):
        for pulls in ([[]], [[{'number': 42, 'head': {'sha': 'b' * 40}}]],
                      [[{'number': 43, 'head': {'sha': SHA}}]]):
            with self.subTest(pulls=pulls):
                self.responses[PR] = pulls
                self.check(False)

    def test_run_restarted_during_check_does_not_retry(self):
        reads = iter([self.run, dict(self.run, status='in_progress', run_attempt=2)])
        self.check(False, lambda path, **_: next(reads) if path == RUN else self.responses[path])


if __name__ == '__main__':
    unittest.main()
