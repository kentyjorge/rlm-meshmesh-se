"""
RC-00 presenter: rebuild the Product Discovery search index. WRITES (index only).
Rename to rebuild_index.py. Run in the presenter folder:  python3 -I rebuild_index.py [--config presenter-config.json] [--incremental]
Deploys a FULL (or INCREMENTAL) index build, activates it immediately, and polls the snapshots until ACTIVE (RC-K11).
Run it after refresh_pricing.py, and after any product or catalog change.
"""
import argparse, json, os, subprocess, sys, time

def rest(org, path, method='GET', body=None):
    args = ['sf', 'api', 'request', 'rest', path, '-o', org, '--method', method]
    if body is not None: args += ['--body', json.dumps(body)]
    r = subprocess.run(args, capture_output=True, text=True)
    txt = r.stdout or r.stderr
    try: return r.returncode, json.loads(txt[txt.find('{'):])
    except Exception: return r.returncode, {'raw': txt[:300]}

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--config', default=os.path.join(os.path.dirname(os.path.abspath(__file__)), 'presenter-config.json'))
    ap.add_argument('--incremental', action='store_true')
    a = ap.parse_args()
    cfg = json.load(open(a.config, encoding='utf-8'))
    org, api = cfg['org'], cfg.get('apiVersion', '66.0')
    base = f'/services/data/v{api}/connect/pcm/index'

    _, before = rest(org, f'{base}/snapshots?numberOfIndexLogs=1')
    prev = (before.get('snapshots') or [{}])[0].get('activationDate')
    build = 'INCREMENTAL' if a.incremental else 'FULL'
    code, resp = rest(org, f'{base}/deploy', 'POST', {'buildType': build, 'activationType': 'IMMEDIATE'})
    print('index deploy', build, 'requested' if code == 0 else 'FAILED', json.dumps(resp)[:200])
    if code != 0: sys.exit(1)

    deadline = time.time() + 900
    while time.time() < deadline:
        time.sleep(20)
        _, snaps = rest(org, f'{base}/snapshots?numberOfIndexLogs=1')
        s = (snaps.get('snapshots') or [{}])[0]
        status, when = s.get('activationStatus'), s.get('activationDate')
        print(f'  snapshot {status} {when}')
        if status == 'ACTIVE' and when and when != prev:
            print('ACTIVE'); sys.exit(0)
        if status in ('FAILED', 'ERROR'):
            for idx in s.get('snapshotIndexes', [])[:1]:
                _, err = rest(org, f"{base}/error?indexId={idx.get('id')}&snapshotIndexId={s.get('id')}")
                print('  errors:', json.dumps(err)[:400])
            sys.exit(1)
    print('NOT ACTIVE after 15 minutes; check Setup > Product Discovery Settings and run again later')
    sys.exit(2)

if __name__ == '__main__':
    main()
