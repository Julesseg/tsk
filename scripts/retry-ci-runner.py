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


def unassigned_workers(jobs):
    workers = []
    for job in jobs:
        if job['status'] != 'completed':
            return []
        if job['conclusion'] in ('success', 'skipped', 'neutral'):
            continue
        if job['name'] == UI_GATE and job['conclusion'] == 'failure':
            continue
        if (job['name'] not in UI_WORKERS or job['conclusion'] != 'cancelled'
                or job['labels'] != ['xcode-27'] or job['runner_id'] != 0 or job['steps'] != []):
            return []
        workers.append(job)
    return workers


def retry(repository, run_id):
    repo = f'repos/{repository}'
    endpoint = f'{repo}/actions/runs/{int(run_id)}'
    run = api(endpoint)
    if (run['path'], run['event'], run['status'], run['conclusion'], run['run_attempt']) != (
            '.github/workflows/ci.yml', 'pull_request', 'completed', 'failure', 1):
        return False

    pages = api(f'{endpoint}/attempts/1/jobs', paginate=True)
    workers = unassigned_workers(job for page in pages for job in page['jobs'])
    if not workers:
        return False
    for worker in workers:
        annotations = api(f'{repo}/check-runs/{int(worker["id"])}/annotations', paginate=True)
        if not any(item['annotation_level'] == 'failure' and item['message'] == NOT_ACQUIRED
                   for page in annotations for item in page):
            return False

    head = quote(f'{run["head_repository"]["owner"]["login"]}:{run["head_branch"]}', safe='')
    pulls = api(f'{repo}/pulls?state=open&head={head}', paginate=True)
    associated = {pr['number'] for pr in run['pull_requests']}
    if not any(pr['head']['sha'] == run['head_sha'] and (not associated or pr['number'] in associated)
               for page in pulls for pr in page):
        return False
    current = api(endpoint)
    if (current['status'], current['conclusion'], current['run_attempt']) != ('completed', 'failure', 1):
        return False

    api(f'{endpoint}/rerun-failed-jobs', post=True)
    print(f'Retrying CI run {int(run_id)} once after hosted runner assignment failed.')
    return True


if __name__ == '__main__':
    event = json.loads(Path(os.environ['GITHUB_EVENT_PATH']).read_text())
    if not retry(os.environ['GITHUB_REPOSITORY'], event['workflow_run']['id']):
        print('No automatic retry for this CI run.')
