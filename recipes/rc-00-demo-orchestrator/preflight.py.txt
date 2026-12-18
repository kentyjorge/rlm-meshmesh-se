"""
RC-00 presenter preflight. READ-ONLY: runs queries and one GET callout test, changes nothing in the org.
Rename to preflight.py. Run in the presenter folder:  python3 -I preflight.py  [--config presenter-config.json]
Prints one line per check: PASS / WARN / FAIL <check> - detail. Exit code 1 if any FAIL.

presenter-config.json (written by A0 in Wave 4):
{
  "org": "<literal org alias>",
  "apiVersion": "66.0",
  "checks": {"callout": true, "guidedQuote": true, "approvalFlow": "RLM_Quote_Smart_Approval", "pricingProcedure": "RLM_DefaultPricingProcedure", "searchIndex": true},
  "accounts": {"fresh": {"live": "...", "rehearsal": "...", "capture": "..."}, "established": {...}},
  "expected": {"fresh": {"openOpps": 1, "quotes": 0, "orders": 0, "assets": 0}, "established": {"quotes": 1, "orders": 1, "assets": 6}}
}
"""
import argparse, json, os, subprocess, sys, tempfile
from datetime import datetime

RESULTS = []

def out(level, check, detail=''):
    RESULTS.append(level)
    print(f'{level} {check}' + (f' - {detail}' if detail else ''))

def sf_json(args):
    r = subprocess.run(['sf'] + args + ['--json'], capture_output=True, text=True)
    s = r.stdout[r.stdout.find('{'):] if '{' in r.stdout else ''
    try:
        return json.loads(s)
    except Exception:
        return {'status': 1, 'message': (r.stderr or r.stdout)[-300:]}

def query(org, soql, tooling=False):
    d = sf_json(['data', 'query', '-o', org, '-q', soql] + (['--use-tooling-api'] if tooling else []))
    if d.get('status') != 0:
        raise RuntimeError(d.get('message', 'query failed')[:200])
    return d['result']['records']

def ts(v):
    return datetime.strptime(v[:19], '%Y-%m-%dT%H:%M:%S') if v else None

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--config', default=os.path.join(os.path.dirname(os.path.abspath(__file__)), 'presenter-config.json'))
    cfg = json.load(open(ap.parse_args().config, encoding='utf-8'))
    org, api, chk = cfg['org'], cfg.get('apiVersion', '66.0'), cfg.get('checks', {})

    d = sf_json(['org', 'display', '-o', org])
    if d.get('status') != 0:
        out('FAIL', 'org connection', d.get('message', '')[:150]); sys.exit(1)
    out('PASS', 'org connection', d['result'].get('username', ''))

    # last catalog / price change, used for freshness checks
    try:
        last = max(filter(None, [ts(query(org, 'SELECT MAX(LastModifiedDate) m FROM Product2')[0]['m']),
                                 ts(query(org, 'SELECT MAX(LastModifiedDate) m FROM PricebookEntry')[0]['m'])]))
    except Exception as e:
        last = None; out('WARN', 'last catalog change', str(e))

    if chk.get('callout'):
        try:
            if not query(org, "SELECT DeveloperName FROM NamedCredential WHERE DeveloperName = 'SelfOrgNC'"):
                out('FAIL', 'callout SelfOrgNC', 'Named Credential missing (RC-10)')
            else:
                apex = ("HttpRequest r = new HttpRequest(); r.setEndpoint('callout:SelfOrgNC/services/data/v%s/limits'); r.setMethod('GET');"
                        "System.debug('PREFLIGHT_STATUS=' + new Http().send(r).getStatusCode());" % api)
                with tempfile.NamedTemporaryFile('w', suffix='.apex', delete=False) as f:
                    f.write(apex); path = f.name
                r = subprocess.run(['sf', 'apex', 'run', '-o', org, '-f', path], capture_output=True, text=True)
                os.unlink(path)
                code = r.stdout.split('PREFLIGHT_STATUS=')[1][:3] if 'PREFLIGHT_STATUS=' in r.stdout else '?'
                out('PASS' if code == '200' else 'FAIL', 'callout SelfOrgNC', f'HTTP {code}' + ('' if code == '200' else ': re-authenticate the RevCloud principal (RC-10 step 8)'))
        except Exception as e:
            out('FAIL', 'callout SelfOrgNC', str(e))

    if chk.get('guidedQuote'):
        try:
            f = query(org, "SELECT Definition.DeveloperName FROM Flow WHERE Definition.DeveloperName = 'QB_Guided_Quote' AND Status = 'Active'", True)
            out('PASS' if f else 'FAIL', 'Guided Quote flow active', '' if f else 'QB_Guided_Quote has no active version (RC-30)')
            qa = query(org, "SELECT ApiName FROM FlowDefinitionView WHERE NamespacePrefix = 'quotingAI' AND IsActive = true AND ApiName IN ('createInitialQuoteOnOpp','addQuoteLineItemToQuote','applyDiscountToQuoteLine')")
            out('PASS' if len(qa) == 3 else 'FAIL', 'quoting subflows active', f'{len(qa)} of 3')
        except Exception as e:
            out('FAIL', 'Guided Quote', str(e))

    if chk.get('approvalFlow'):
        try:
            f = query(org, f"SELECT VersionNumber FROM Flow WHERE Definition.DeveloperName = '{chk['approvalFlow']}' AND Status = 'Active'", True)
            out('PASS' if f else 'FAIL', f"approval flow {chk['approvalFlow']} active", f"version {f[0]['VersionNumber']}" if f else 'no active version')
        except Exception as e:
            out('FAIL', 'approval flow', str(e))

    if chk.get('pricingProcedure'):
        try:
            v = query(org, f"SELECT ApiName FROM ExpressionSetVersion WHERE ExpressionSet.ApiName = '{chk['pricingProcedure']}' AND IsActive = true")
            out('PASS' if v else 'FAIL', f"pricing procedure {chk['pricingProcedure']}", v[0]['ApiName'] + ' active' if v else 'no active version: quotes price at list or fail')
        except Exception as e:
            out('FAIL', 'pricing procedure', str(e))

    try:
        dts = query(org, "SELECT DeveloperName, LastSyncDate FROM DecisionTable WHERE Status = 'Active'")
        stale = [t['DeveloperName'] for t in dts if last and (not t['LastSyncDate'] or ts(t['LastSyncDate']) < last)]
        out('PASS' if not stale else 'FAIL', 'decision tables fresh', f'{len(dts)} active' + (f'; older than the last catalog change: {", ".join(stale[:6])}' + (' …' if len(stale) > 6 else '') + ' -> run refresh_pricing.py' if stale else ''))
    except Exception as e:
        out('WARN', 'decision tables', str(e))

    if chk.get('searchIndex'):
        r = subprocess.run(['sf', 'api', 'request', 'rest', f'/services/data/v{api}/connect/pcm/index/snapshots?numberOfIndexLogs=1', '-o', org, '--method', 'GET'], capture_output=True, text=True)
        try:
            body = json.loads(r.stdout[r.stdout.find('{'):])
            snap = body['snapshots'][0]
            fresh = (not last) or ts(snap.get('activationDate', '').replace('Z', '')) >= last
            ok = snap.get('activationStatus') == 'ACTIVE' and fresh
            out('PASS' if ok else 'FAIL', 'search index', f"{snap.get('activationStatus')} since {snap.get('activationDate', '')[:16]}" + ('' if fresh else ' (older than the last catalog change) -> run rebuild_index.py'))
        except Exception as e:
            out('WARN', 'search index', 'could not read snapshots: ' + str(e)[:120])

    exp = cfg.get('expected', {})
    for kind, sets in cfg.get('accounts', {}).items():
        want = exp.get(kind, {})
        counts = {}
        for role in ('live', 'rehearsal'):
            name = sets.get(role)
            if not name: continue
            safe = name.replace("'", "\\'")
            try:
                acc = query(org, f"SELECT Id FROM Account WHERE Name = '{safe}' LIMIT 1")
                if not acc:
                    out('FAIL' if role == 'live' else 'WARN', f'{role} account {name}', 'not found'); continue
                aid = acc[0]['Id']
                c = {'openOpps': len(query(org, f"SELECT Id FROM Opportunity WHERE AccountId = '{aid}' AND IsClosed = false")),
                     'quotes': len(query(org, f"SELECT Id FROM Quote WHERE AccountId = '{aid}'")),
                     'orders': len(query(org, f"SELECT Id FROM Order WHERE AccountId = '{aid}'")),
                     'assets': len(query(org, f"SELECT Id FROM Asset WHERE AccountId = '{aid}'"))}
                counts[role] = c
                bad = {k: v for k, v in c.items() if k in want and v != want[k]}
                out('PASS' if not bad else 'FAIL', f'{role} account {name} clean',
                    ', '.join(f'{k} {v}' for k, v in c.items()) + (f' (expected {", ".join(f"{k} {want[k]}" for k in bad)})' if bad else ''))
            except Exception as e:
                out('WARN', f'{role} account {name}', str(e))
        if 'live' in counts and 'rehearsal' in counts and counts['live'] != counts['rehearsal']:
            out('WARN', f'{kind} rehearsal twin matches live', f"live {counts['live']} vs rehearsal {counts['rehearsal']}")

    n_fail = RESULTS.count('FAIL')
    print(f'SUMMARY {RESULTS.count("PASS")} PASS, {RESULTS.count("WARN")} WARN, {n_fail} FAIL')
    sys.exit(1 if n_fail else 0)

if __name__ == '__main__':
    main()
