import json
import os
import subprocess
from pathlib import Path
from urllib.parse import quote


UI_WORKERS = {
    'App · Shared UI products',
    'App · UI shard (iPhone, planner)',
    'App · UI shard (iPhone, row-editing)',
}
UI_GATE = 'App · XCUITest (macOS) (iPhone)'
NOT_ACQUIRED = 'The job was not acquired by Runner of type hosted even after multiple attempts'


def api(endpoint, *, paginate=False, post=False):
    arguments = ['--paginate', '--slurp'] if paginate else ['--method', 'POST'] if post else []
    response = subprocess.check_output(['gh', 'api', *arguments, endpoint], timeout=30)
    if not post:
        return json.loads(response)


def retry_reason(job):
    if job['name'] not in UI_WORKERS or job['labels'] != ['xcode-27']:
        return None
    if job['conclusion'] == 'cancelled' and job['runner_id'] == 0 and not job['steps']:
        return 'assignment'
    failed_steps = {step.get('name') for step in job['steps'] if step.get('conclusion') == 'failure'}
    if (job['name'].startswith('App · UI shard') and job['conclusion'] == 'failure' and job['runner_id']
            and failed_steps == {'Run prebuilt UI tests', 'Summarize UI execution'}):
        return 'driver'
    return None


def confirmed_reason(repo, job):
    reason = retry_reason(job)
    if not reason:
        return None
    pages = api(f'{repo}/check-runs/{int(job["id"])}/annotations', paginate=True)
    annotations = [item for page in pages for item in page]
    if reason == 'assignment':
        if any(item['annotation_level'] == 'failure' and item['message'] == NOT_ACQUIRED for item in annotations):
            return reason
    else:
        for item in annotations:
            if (item['annotation_level'] == 'failure' and item.get('title') != 'First UI failure'
                    and item['message'] not in ('Process completed with exit code 1.', 'Process completed with exit code 65.')):
                return None
        if any(item['annotation_level'] == 'notice' and item['message'] == 'All failed cases reported an XCTest driver interruption.'
               for item in annotations):
            return reason
    return None


def retry(repository, run_id, event_attempt):
    repo = f'repos/{repository}'
    endpoint = f'{repo}/actions/runs/{int(run_id)}'
    run = api(endpoint)
    if (run['path'], run['event'], run['status'], run['conclusion'], run['run_attempt']) != (
            '.github/workflows/ci.yml', 'pull_request', 'completed', 'failure', event_attempt):
        return False

    pages = api(f'{endpoint}/attempts/{event_attempt}/jobs', paginate=True)
    jobs = [job for page in pages for job in page['jobs']]
    if any(job['status'] != 'completed' for job in jobs):
        return False
    failures = [job for job in jobs if job['conclusion'] not in ('success', 'skipped', 'neutral')
                and (job['name'], job['conclusion']) != (UI_GATE, 'failure')]
    history = []
    if event_attempt > 1:
        pages = api(f'{endpoint}/jobs?filter=all&per_page=100', paginate=True)
        history = [job for page in pages for job in page['jobs'] if job['run_attempt'] < event_attempt]
    eligible = []
    for job in failures:
        reason = confirmed_reason(repo, job)
        if reason and not any(old['name'] == job['name'] and retry_reason(old) == reason
                              and confirmed_reason(repo, old) == reason for old in history):
            eligible.append((job, reason))

    if not eligible:
        return False
    if len(eligible) == len(failures):
        rerun = f'{endpoint}/rerun-failed-jobs'
    elif len(eligible) == 1 and eligible[0][1] == 'driver':
        rerun = f'{repo}/actions/jobs/{int(eligible[0][0]["id"])}/rerun'
    else:
        return False

    head = quote(f'{run["head_repository"]["owner"]["login"]}:{run["head_branch"]}', safe='')
    pulls = api(f'{repo}/pulls?state=open&head={head}', paginate=True)
    associated = {pr['number'] for pr in run['pull_requests']}
    if not any(pr['head']['sha'] == run['head_sha'] and (not associated or pr['number'] in associated)
               for page in pulls for pr in page):
        return False
    current = api(endpoint)
    if (current['status'], current['conclusion'], current['run_attempt']) != ('completed', 'failure', event_attempt):
        return False

    api(rerun, post=True)
    print('Retrying ' + ', '.join(job['name'] for job, _ in eligible))
    return True


if __name__ == '__main__':
    event = json.loads(Path(os.environ['GITHUB_EVENT_PATH']).read_text())
    if not retry(os.environ['GITHUB_REPOSITORY'], event['workflow_run']['id'], event['workflow_run']['run_attempt']):
        print('No automatic retry for this CI run.')
