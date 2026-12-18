"""RC-02 Demo Org Defaults: check (read-only) and apply (targeted patches).

Save as apply_defaults.py next to defaults.json and reference/. Run with python3 -I.
  python3 -I apply_defaults.py check --org <alias> [--only D-01,D-04]
  python3 -I apply_defaults.py apply --org <alias> --only D-01 [--dry-run]

check  : retrieves the items into a temp project and prints PASS / FAIL / SKIP per rule. Changes nothing.
apply  : retrieves fresh, backs up to backup/<timestamp>/, patches only what the rules list, deploys
         (FlexiPages and flows at API 68.0; --dry-run = validate only), then re-runs check.
Rules marked report-only (tabs, layout content, layout assignments) are never patched: the output says what to do.
D-06 (pricing procedure rank = version) is record-based: apply backs the ranks up to backup/<timestamp>/expression-set-ranks.json first.
Write the org alias literally; it is passed straight to the CLI.
"""
import argparse, json, os, re, shutil, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
API = '68.0'

def sf(args, json_out=True):
    r = subprocess.run(['sf'] + args + (['--json'] if json_out else []), capture_output=True, text=True)
    out = r.stdout
    if json_out:
        s = out[out.find('{'):] if '{' in out else '{}'
        try: return json.loads(s)
        except Exception: return {'status': 1, 'message': (r.stderr or out)[-400:]}
    return out

def query(org, soql, tooling=False):
    d = sf(['data', 'query', '-o', org, '-q', soql] + (['--use-tooling-api'] if tooling else []))
    if d.get('status') != 0: raise RuntimeError(str(d.get('message'))[:300])
    return d['result']['records']

def project(path):
    os.makedirs(os.path.join(path, 'force-app'), exist_ok=True)
    open(os.path.join(path, 'sfdx-project.json'), 'w').write(json.dumps({'packageDirectories': [{'path': 'force-app', 'default': True}], 'sourceApiVersion': API}))

def retrieve(org, proj, members):
    args = ['project', 'retrieve', 'start', '-o', org, '--api-version', API]
    for m in members: args += ['-m', m]
    cwd = os.getcwd(); os.chdir(proj)
    try: d = sf(args)
    finally: os.chdir(cwd)
    return d

def file_for(proj, member):
    t, n = member.split(':', 1)
    sub = {'Flow': ('flows', '.flow-meta.xml'), 'Layout': ('layouts', '.layout-meta.xml'), 'FlexiPage': ('flexipages', '.flexipage-meta.xml')}[t]
    return os.path.join(proj, 'force-app', 'main', 'default', sub[0], n + sub[1])

def ref_path(rel): return os.path.join(HERE, rel)

# ---------------------------------------------------------------- helpers on XML text
def highlight_items(s):
    """(start, end, list of (value, xml)) for the highlights panel actionNames list."""
    m = re.search(r'(<componentInstanceProperties>\s*<name>actionNames</name>\s*<valueList>)(.*?)(</valueList>)', s, re.S)
    if not m: return None
    items = [(re.search(r'<value>([^<]+)</value>', b).group(1), b) for b in re.findall(r'\s*<valueListItems>.*?</valueListItems>', m.group(2), re.S)]
    return m.start(2), m.end(2), items

def component_block(s, comp):
    m = re.search(r'<componentInstance>(?:(?!</componentInstance>).)*?<componentName>' + re.escape(comp) + r'</componentName>.*?</componentInstance>', s, re.S)
    return m

def props(block):
    return re.findall(r'<componentInstanceProperties>.*?</componentInstanceProperties>', block, re.S)

def norm(x): return re.sub(r'\s+', ' ', x).strip()

# ---------------------------------------------------------------- rules: check + patch
def r_flow(rule, s, apply):
    m = re.search(r'<recordCreates>(?:(?!</recordCreates>).)*?<name>' + rule['element'] + r'</name>.*?</recordCreates>', s, re.S)
    if not m: return 'FAIL', f"element {rule['element']} not found", s
    blk = m.group(0); missing = []
    for a in rule['assignments']:
        if not re.search(r'<field>' + a['field'] + r'</field>\s*<value>\s*<elementReference>' + re.escape(a['ref']) + '</elementReference>', blk):
            missing.append(a)
    if not missing: return 'PASS', 'all assignments present', s
    if not apply: return 'FAIL', 'missing: ' + ', '.join(a['field'] for a in missing), s
    new = blk
    for a in missing:
        new = re.sub(r'\s*<inputAssignments>\s*<field>' + a['field'] + r'</field>.*?</inputAssignments>', '', new, flags=re.S)  # drop a different value
        ins = f"""        <inputAssignments>
            <field>{a['field']}</field>
            <value>
                <elementReference>{a['ref']}</elementReference>
            </value>
        </inputAssignments>
"""
        i = new.find('        <inputAssignments>')
        new = new[:i] + ins + new[i:] if i >= 0 else new.replace('        <object>', ins + '        <object>', 1)
    s = s.replace(blk, new)
    s = re.sub(r'<status>\w+</status>', '<status>Active</status>', s, count=1)
    return 'PATCHED', 'added: ' + ', '.join(a['field'] for a in missing), s

def r_layout_action(rule, s, apply):
    has = re.search(r'<actionName>' + re.escape(rule['action']) + r'</actionName>\s*<actionType>' + rule['actionType'] + '</actionType>', s)
    old = re.search(r'<actionName>' + re.escape(rule['replaces']) + r'</actionName>\s*<actionType>\w+</actionType>', s)
    if has and not old: return 'PASS', f"{rule['action']} ({rule['actionType']}) present", s
    if not apply: return 'FAIL', f"{rule['action']} present={bool(has)}, {rule['replaces']} present={bool(old)}", s
    if old and not has:
        s = s.replace(old.group(0), f"<actionName>{rule['action']}</actionName>\n            <actionType>{rule['actionType']}</actionType>", 1)
    elif old and has:
        s = re.sub(r'\s*<platformActionListItems>\s*' + re.escape(old.group(0)) + r'.*?</platformActionListItems>', '', s, count=1, flags=re.S)
    else:
        return 'FAIL', 'no platform action list item to replace; add Create Contract in the layout editor', s
    return 'PATCHED', f"{rule['replaces']} -> {rule['action']}", s

def r_layout_assignment(rule, org):
    """assignments = {"master": {profile: layout}, "<RecordType DeveloperName>": {profile: layout}}"""
    rows = query(org, f"SELECT Layout.Name, Profile.Name, RecordTypeId FROM ProfileLayout WHERE TableEnumOrId = '{rule['object']}'", True)
    rts = {r['Id']: r['DeveloperName'] for r in query(org, f"SELECT Id, DeveloperName FROM RecordType WHERE SobjectType = '{rule['object']}'")}
    got = {}
    for r in rows:
        if not r.get('Profile'): continue
        got[(rts.get(r['RecordTypeId'], 'master') if r['RecordTypeId'] else 'master', r['Profile']['Name'])] = r['Layout']['Name']
    bad, absent = [], []
    for rt, m in rule['assignments'].items():
        for p, want in m.items():
            g = got.get((rt, p))
            if g is None: absent.append(f'{rt}/{p}')
            elif g != want: bad.append(f'{rt}/{p}: {g} -> {want}')
    if not bad: return 'PASS', 'assignments match' + (f' (not in org: {absent})' if absent else '')
    return 'FAIL', 'report-only: set in Setup > Object Manager > ' + rule['object'] + ' > Page Layouts > Page Layout Assignment: ' + '; '.join(bad)

def r_layout_ref(rule, s):
    ref = open(ref_path(rule['reference'])).read()
    f = lambda x: re.findall(r'<field>([^<]+)</field>', x)
    a, b = f(s), f(ref)
    extra, miss = [x for x in a if x not in b], [x for x in b if x not in a]
    if not extra and not miss: return 'PASS', 'fields match the reference'
    return 'FAIL', f'report-only: missing {miss[:15]}; extra {extra[:15]}'

def r_action_order(rule, s, apply, org_actions=None):
    hi = highlight_items(s)
    if not hi: return 'FAIL', 'no highlights action list', s
    a, b, items = hi
    have = [v for v, _ in items]
    want = [x for x in rule['order'] if x in have or x in rule.get('addIfMissing', [])]
    ref = open(ref_path(rule['reference'])).read(); rhi = highlight_items(ref)
    refxml = {v: x for v, x in (rhi[2] if rhi else [])}
    current_listed = [v for v in have if v in want]
    missing_add = [x for x in rule.get('addIfMissing', []) if x not in have]
    if current_listed == [x for x in want if x in have] and not missing_add: return 'PASS', 'order matches: ' + ' > '.join(want), s
    if not apply: return 'FAIL', f'current: {have}; wanted order: {want}', s
    byv = dict(items)
    for x in missing_add: byv[x] = refxml.get(x) or f"\n                        <valueListItems>\n                            <value>{x}</value>\n                        </valueListItems>"
    for x in want:   # visibility rules as captured for listed actions
        if x in refxml and '<visibilityRule>' in refxml[x]: byv[x] = refxml[x]
    rest = [v for v in have if v not in want]
    s = s[:a] + ''.join(byv[x] for x in want) + ''.join(byv[x] for x in rest) + s[b:]
    return 'PATCHED', 'ordered: ' + ' > '.join(want) + (f'; added {missing_add}' if missing_add else ''), s

def update_rank(org, rec_id, rank):
    d = sf(['data', 'update', 'record', '-o', org, '-s', 'ExpressionSetVersion', '-i', rec_id, '-v', f'Rank={rank}'])
    return d.get('status') == 0, str(d.get('message') or '')[:200]

def r_es_rank(rule, org, apply, dry=False, bak=None):
    """D-06: every expression set version with a rank has Rank = VersionNumber. Record-based (no retrieve)."""
    types = ', '.join("'" + t + "'" for t in rule['usageTypes'])
    rows = query(org, f"SELECT Id, ApiName, VersionNumber, Rank, IsActive, ExpressionSetId, ExpressionSet.UsageType FROM ExpressionSetVersion WHERE ExpressionSet.UsageType IN ({types})")
    rows = [r for r in rows if r.get('Rank') is not None]
    bad = [r for r in rows if int(r['Rank']) != int(r['VersionNumber'])]
    if not bad: return 'PASS', f'{len(rows)} versions, rank = version on all'
    desc = '; '.join(f"{r['ApiName']} v{int(r['VersionNumber'])} rank {int(r['Rank'])}" for r in bad)
    if not apply: return 'FAIL', 'rank differs from version: ' + desc
    if bak:
        os.makedirs(bak, exist_ok=True)
        json.dump([{k: r.get(k) for k in ('Id', 'ApiName', 'VersionNumber', 'Rank', 'IsActive', 'ExpressionSetId')} for r in rows], open(os.path.join(bak, 'expression-set-ranks.json'), 'w'), indent=1)
    held = {}
    for r in rows: held.setdefault(r['ExpressionSetId'], {})[int(r['Rank'])] = r['ApiName']
    done, skipped, failed = [], [], []
    for r in sorted(bad, key=lambda x: -int(x['VersionNumber'])):
        tgt, cur, es = int(r['VersionNumber']), int(r['Rank']), r['ExpressionSetId']
        other = held[es].get(tgt)
        if other and other != r['ApiName']:
            skipped.append(f"{r['ApiName']} (rank {tgt} held by {other})"); continue
        if dry: done.append(f"{r['ApiName']} {cur}->{tgt} (dry run)"); held[es].pop(cur, None); held[es][tgt] = r['ApiName']; continue
        ok, msg = update_rank(org, r['Id'], tgt)
        if not ok:
            time.sleep(3)
            again = query(org, f"SELECT Rank FROM ExpressionSetVersion WHERE Id = '{r['Id']}'")
            ok = bool(again) and again[0].get('Rank') is not None and int(again[0]['Rank']) == tgt
        if ok: done.append(f"{r['ApiName']} {cur}->{tgt}"); held[es].pop(cur, None); held[es][tgt] = r['ApiName']
        else: failed.append(f"{r['ApiName']} ({msg}); set it in Setup > Pricing Procedures > version > Rank")
    msg = '; '.join(x for x in ['set: ' + ', '.join(done) if done else '', 'skipped (clash): ' + ', '.join(skipped) if skipped else '', 'failed: ' + ', '.join(failed) if failed else ''] if x)
    if failed or skipped: return 'FAIL', msg
    return ('PLANNED' if dry else 'PATCHED'), msg

ORG = None
def field_ok(objfield):
    obj, rest = objfield.split('.', 1)
    if '.' in rest or '[' in rest: return True        # relationship paths (Product2.Name[...]) are standard
    return field_exists(ORG, obj + '.' + rest)

def drop_missing_fields(blockxml):
    dropped = []
    def keep(m):
        v = m.group(1)
        mm = re.match(r'^(QuoteLineItem|QuoteLineGroup|Quote|Opportunity)\.([A-Za-z0-9_]+)$', v)
        if mm and not field_ok(v): dropped.append(v); return ''
        return m.group(0)
    out = re.sub(r'\s*<valueListItems>\s*<value>([^<]+)</value>\s*</valueListItems>', keep, blockxml)
    return out, dropped

def r_component_props(rule, s, apply):
    ref = open(ref_path(rule['reference'])).read()
    rm, tm = component_block(ref, rule['component']), component_block(s, rule['component'])
    if not tm: return 'SKIP', f"{rule['component']} not on the page", s
    rp = [norm(x) for x in props(drop_missing_fields(rm.group(0))[0])]
    tp = [norm(x) for x in props(tm.group(0))]
    if rp == tp: return 'PASS', 'line table properties match the reference', s
    if not apply: return 'FAIL', f'{len(set(rp) ^ set(tp))} property blocks differ from the reference', s
    blk = tm.group(0)
    first = blk.find('<componentInstanceProperties>'); last = blk.rfind('</componentInstanceProperties>') + len('</componentInstanceProperties>')
    newprops, dropped = drop_missing_fields('\n                '.join(props(rm.group(0))))
    newblk = (blk[:first] + newprops + blk[last:]) if first >= 0 else blk.replace('<componentName>', newprops + '\n                <componentName>', 1)
    return 'PATCHED', 'line table properties copied from the reference' + (f'; skipped fields not in this org: {sorted(set(dropped))}' if dropped else ''), s.replace(blk, newblk, 1)

def r_field_present(rule, s, apply):
    if '<fieldItem>' + rule['field'] + '</fieldItem>' in s: return 'PASS', rule['field'] + ' on the page', s
    obj = {'RLM_Quote_Record_Page': 'Quote', 'RLM_Opportunity_Record_Page': 'Opportunity'}.get(rule['page'])
    if obj and not field_exists(ORG, obj + '.' + rule['field'].split('.', 1)[1]): return 'SKIP', rule['field'] + ' field not in this org', s
    if not apply: return 'FAIL', rule['field'] + ' missing', s
    m = re.search(r'<itemInstances>\s*<fieldInstance>(?:(?!</itemInstances>).)*?<fieldItem>' + re.escape(rule['after']) + r'</fieldItem>.*?</itemInstances>', s, re.S)
    if not m: return 'FAIL', f"anchor {rule['after']} not on the page; add {rule['field']} in Lightning App Builder", s
    ident = 'Record' + re.sub(r'\W', '_', rule['field'].split('.', 1)[1]) + 'Field'
    ins = f"""
        <itemInstances>
            <fieldInstance>
                <fieldInstanceProperties>
                    <name>uiBehavior</name>
                    <value>none</value>
                </fieldInstanceProperties>
                <fieldItem>{rule['field']}</fieldItem>
                <identifier>{ident}</identifier>
            </fieldInstance>
        </itemInstances>"""
    return 'PATCHED', f"{rule['field']} added after {rule['after']}", s[:m.end()] + ins + s[m.end():]

def r_tabs(rule, s):
    titles = re.findall(r'<name>title</name>\s*<value>([^<]+)</value>', s)
    miss = [t for t in rule['tabs'] if t not in titles]
    if not miss: return 'PASS', 'tabs: ' + ', '.join(titles)
    return 'FAIL', f'report-only: missing tabs {miss}; current {titles}. Add them in Lightning App Builder (only when the recipe that fills them is installed)'

# ---------------------------------------------------------------- main
def run(mode, org, only, dry):
    global ORG
    ORG = org
    cat = json.load(open(os.path.join(HERE, 'defaults.json')))
    todo = [d for d in cat['defaults'] if not only or d['id'] in only]
    tmp = tempfile.mkdtemp(prefix='rc02-'); project(tmp)
    members = sorted({r_member for d in todo for r_member in members_of(d)})
    if members:
        d = retrieve(org, tmp, members)
        if d.get('status') != 0: print('retrieve failed:', str(d.get('message'))[:300]); sys.exit(1)
    bak = None
    if mode == 'apply':
        bak = os.path.join(os.getcwd(), 'backup', time.strftime('%Y%m%d-%H%M%S')); shutil.copytree(os.path.join(tmp, 'force-app'), bak)
        print('backup:', bak)
    changed = set(); results = []; rec_changed = False
    for dflt in todo:
        if dflt.get('requires', {}).get('fields'):
            missing = [f for f in dflt['requires']['fields'] if not field_exists(org, f)]
            if missing: results.append((dflt['id'], 'SKIP', 'requires missing: ' + ', '.join(missing))); continue
        for rule in dflt['rules']:
            t = rule['type']; apply = (mode == 'apply' and rule.get('patch') != 'report-only')
            try:
                if t == 'layout_assignment': st, msg = r_layout_assignment(rule, org); results.append((dflt['id'], st, msg)); continue
                if t == 'expression_set_rank':
                    st, msg = r_es_rank(rule, org, apply, dry, bak); results.append((dflt['id'], st, msg))
                    rec_changed = rec_changed or st == 'PATCHED'; continue
                mem = rule_member(rule); path = file_for(tmp, mem)
                if not os.path.exists(path): results.append((dflt['id'], 'SKIP', mem + ' not in org')); continue
                s = open(path).read()
                if t == 'layout_matches_reference': st, msg = r_layout_ref(rule, s); results.append((dflt['id'], st, msg)); continue
                if t == 'flexipage_tabs': st, msg = r_tabs(rule, s); results.append((dflt['id'], st, msg)); continue
                fn = {'flow_record_create_assignments': r_flow, 'layout_platform_action': r_layout_action, 'flexipage_action_order': r_action_order,
                      'flexipage_component_props': r_component_props, 'flexipage_field_present': r_field_present}[t]
                st, msg, s2 = fn(rule, s, apply)
                if st == 'PATCHED': open(path, 'w').write(s2); changed.add(path)
                results.append((dflt['id'], st, msg))
            except Exception as e:
                results.append((dflt['id'], 'ERROR', str(e)[:200]))
    for r in results: print(f'{r[0]}  {r[1]:8} {r[2]}')
    if mode == 'apply' and changed:
        dep = tempfile.mkdtemp(prefix='rc02dep-'); project(dep)
        for p in changed:
            rel = os.path.relpath(p, tmp); os.makedirs(os.path.dirname(os.path.join(dep, rel)), exist_ok=True); shutil.copy(p, os.path.join(dep, rel))
        cwd = os.getcwd(); os.chdir(dep)
        try:
            args = ['project', 'deploy', 'start', '-o', org, '-d', 'force-app', '--api-version', API, '--wait', '30'] + (['--dry-run'] if dry else [])
            out = sf(args)
        finally: os.chdir(cwd)
        print('deploy', 'validate-only' if dry else '', 'status:', out.get('result', {}).get('status') or out.get('message', '')[:400])
        for f in (out.get('result', {}).get('details', {}) or {}).get('componentFailures', []) or []:
            print('  FAIL', f.get('fullName'), f.get('problem'))
        if not dry: print('--- re-check'); run('check', org, only, False)
    elif mode == 'apply' and rec_changed:
        print('--- re-check'); run('check', org, only, False)

def members_of(d):
    out = []
    for r in d['rules']:
        if r['type'] not in ('layout_assignment', 'expression_set_rank'): out.append(rule_member(r))
    return out

def rule_member(r):
    if 'flow' in r: return 'Flow:' + r['flow']
    if 'layout' in r: return 'Layout:' + r['layout']
    if 'page' in r: return 'FlexiPage:' + r['page']
    raise ValueError(r)

_fc = {}
def field_exists(org, f):
    obj, fld = f.split('.', 1)
    if obj not in _fc:
        d = sf(['sobject', 'describe', '-s', obj, '-o', org])
        _fc[obj] = {x['name'] for x in d.get('result', {}).get('fields', [])}
    return fld in _fc[obj]

if __name__ == '__main__':
    ap = argparse.ArgumentParser(); ap.add_argument('mode', choices=['check', 'apply']); ap.add_argument('--org', required=True)
    ap.add_argument('--only', default=''); ap.add_argument('--dry-run', action='store_true')
    a = ap.parse_args()
    if a.mode == 'apply' and not a.only: sys.exit('apply needs --only D-xx[,D-yy] (apply defaults deliberately)')
    run(a.mode, a.org, [x.strip() for x in a.only.split(',') if x.strip()], a.dry_run)
