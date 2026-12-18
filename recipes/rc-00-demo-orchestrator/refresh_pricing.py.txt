"""
RC-00 presenter: refresh pricing data. WRITES (refresh only): runs the pricing data sync, then queues one full
refreshDecisionTable per active decision table, then polls LastSyncDate.
Rename to refresh_pricing.py. Run in the presenter folder:  python3 -I refresh_pricing.py [--config presenter-config.json] [--only Name1,Name2]

Limits: 40 standard and 60 advanced full refreshes per org per hour. Each table is refreshed once; never loop this script.
Refresh after any catalog, price book or rate change, and after contracts are Activated (RC-K2 timing rule).
"""
import argparse, json, os, subprocess, sys, time
from datetime import datetime, timezone

def sf_json(args):
    r = subprocess.run(['sf'] + args + ['--json'], capture_output=True, text=True)
    s = r.stdout[r.stdout.find('{'):] if '{' in r.stdout else ''
    try: return json.loads(s)
    except Exception: return {'status': 1, 'message': (r.stderr or r.stdout)[-300:]}

def query(org, soql):
    d = sf_json(['data', 'query', '-o', org, '-q', soql])
    if d.get('status') != 0: raise RuntimeError(d.get('message', '')[:200])
    return d['result']['records']

def rest(org, path, method='GET', body=None):
    args = ['api', 'request', 'rest', path, '-o', org, '--method', method]
    if body is not None: args += ['--body', json.dumps(body)]
    r = subprocess.run(['sf'] + args, capture_output=True, text=True)
    return r.returncode, (r.stdout or r.stderr)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--config', default=os.path.join(os.path.dirname(os.path.abspath(__file__)), 'presenter-config.json'))
    ap.add_argument('--only', default='')
    a = ap.parse_args()
    cfg = json.load(open(a.config, encoding='utf-8'))
    org, api = cfg['org'], cfg.get('apiVersion', '66.0')
    started = datetime.now(timezone.utc)

    code, body = rest(org, f'/services/data/v{api}/connect/core-pricing/sync/syncData')
    print('pricing sync', 'OK' if code == 0 else 'FAILED', body.strip()[:200].replace('\n', ' '))
    print('waiting 70 seconds: the sync is asynchronous')
    time.sleep(70)

    tables = [t['DeveloperName'] for t in query(org, "SELECT DeveloperName FROM DecisionTable WHERE Status = 'Active' ORDER BY DeveloperName")]
    if a.only: tables = [t for t in tables if t in a.only.split(',')]
    print(f'refreshing {len(tables)} active decision tables (one full refresh each)')
    for t in tables:
        code, body = rest(org, f'/services/data/v{api}/actions/standard/refreshDecisionTable', 'POST',
                          {'inputs': [{'DecisionTableApiName': t}]})
        ok = code == 0 and '"isSuccess" : false' not in body and '"isSuccess":false' not in body
        print(f'  {t}: ' + ('queued' if ok else 'FAILED ' + body.strip()[:160].replace('\n', ' ')))
        time.sleep(1)

    print('waiting for sync times (up to 5 minutes)')
    deadline = time.time() + 300
    pending = set(tables)
    while pending and time.time() < deadline:
        time.sleep(15)
        for t in query(org, "SELECT DeveloperName, LastSyncDate FROM DecisionTable WHERE Status = 'Active'"):
            if t['DeveloperName'] in pending and t['LastSyncDate']:
                when = datetime.strptime(t['LastSyncDate'][:19], '%Y-%m-%dT%H:%M:%S').replace(tzinfo=timezone.utc)
                if when >= started:
                    pending.discard(t['DeveloperName']); print(f'  {t["DeveloperName"]}: synced {t["LastSyncDate"][:19]}')
    print('DONE' if not pending else f'STILL PENDING after 5 minutes: {", ".join(sorted(pending))} (check again later; refreshes are queued)')
    sys.exit(0 if not pending else 2)

if __name__ == '__main__':
    main()
