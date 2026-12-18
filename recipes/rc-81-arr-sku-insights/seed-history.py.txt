"""RC-70 optional step: seed backdated recurring-revenue history so the Revenue Insights trend, growth bridge
and SKU reports have data. Rename to seed-history.py and run:  python3 seed-history.py seed-history.json <step> [<customer key>]
  step = initial | event | close | check | all      (run 'all' for one customer first; stop if anything misbehaves)
Per customer: Opportunity (New Business, backdated close) -> quote via the place API with a PAST start date ->
createOrdersFromQuote -> Order Activated (platform assetizes) -> createContract -> activate + renewal terms (1 Annual)
-> one event (amendment: +/- seats and/or a net-new product; or cancellation) -> close won.
Idempotent: ids are stored in the state file and re-runs skip finished steps. Never run two customers in parallel."""
import json, subprocess, time, os, re, sys
from datetime import date, timedelta

CFG = json.load(open(sys.argv[1]))
ORG = CFG['orgAlias']
API = CFG.get('apiVersion', 'v65.0')
STATE = CFG.get('stateFile', 'seed_state.json')
LOG = CFG.get('logFile', 'seed.log')
RULES = CFG.get('executeConfigurationRules', True)
PAY = CFG.get('paymentTermsField')            # e.g. "RLM_Payment_Terms__c" (optional)

def log(*a):
    m = ' '.join(str(x) for x in a); print(m, flush=True); open(LOG, 'a').write(m + '\n')
def sh(args): return subprocess.run(args, capture_output=True, text=True).stdout
def q(soql, tries=5):
    last = ''
    for i in range(tries):
        out = sh(['sf', 'data', 'query', '--target-org', ORG, '-q', soql, '--json'])
        try:
            d = json.loads(out[out.find('{'):])
            if d.get('status') == 0: return d['result']['records']
        except Exception: pass
        last = out[:400]; time.sleep(10 * (i + 1))          # transient API errors happen; retry with backoff
    raise RuntimeError('query failed: ' + last)
def rest(path, method='GET', body=None, tag='x'):
    args = ['sf', 'api', 'request', 'rest', path, '--target-org', ORG, '--method', method]
    if body is not None:
        fn = f'/tmp/seed_{tag}.json'; open(fn, 'w').write(json.dumps(body)); args += ['--body', '@' + fn]
    out = sh(args)
    try: return json.loads(out[out.find('{') if out.lstrip().startswith('{') else out.find('['):])
    except Exception: return out
def action(name, inputs, tag): return rest(f'/services/data/{API}/actions/standard/{name}', 'POST', {'inputs': inputs}, tag)
def apex(code, tag):
    fn = f'/tmp/seed_{tag}.apex'; open(fn, 'w').write(code)
    out = sh(['sf', 'apex', 'run', '--target-org', ORG, '-f', fn, '--json'])
    r = json.loads(out[out.find('{'):]).get('result', {})
    logs = (r.get('logs') or '').replace('&#124;', '|')
    return r.get('success'), (r.get('compileProblem') or r.get('exceptionMessage') or ''), re.findall(r'USER_DEBUG\|\[\d+\]\|DEBUG\|(.*)', logs)

PB = CFG.get('pricebookId') or q("SELECT Id FROM Pricebook2 WHERE IsStandard = true LIMIT 1")[0]['Id']
PSM = CFG.get('sellingModelName', 'Term Annual')
def pbe(code):
    return q(f"SELECT Id, Product2Id, UnitPrice FROM PricebookEntry WHERE Product2.ProductCode='{code}' AND Pricebook2Id='{PB}' "
             f"AND ProductSellingModel.Name='{PSM}' AND IsActive=true LIMIT 1")[0]
def end_of(start, months):
    y, m = start.year + (start.month - 1 + months) // 12, (start.month - 1 + months) % 12 + 1
    return date(y, m, 1) - timedelta(days=1)
def load(): return json.load(open(STATE)) if os.path.exists(STATE) else {}
def save(s): json.dump(s, open(STATE, 'w'), indent=2)
def D(s): return date.fromisoformat(s)

def place_quote(name, opp, lines, start, end, bundle, tag):
    hdr = {"attributes": {"type": "Quote", "method": "POST"}, "Name": name, "OpportunityId": opp, "Pricebook2Id": PB, "StartDate": str(start)}
    if PAY: hdr[PAY] = CFG.get('paymentTerms', 'Net 30')
    recs = [{"referenceId": "refQuote", "record": hdr}]
    for i, (code, qty) in enumerate(lines):
        e = pbe(code)
        recs.append({"referenceId": f"refL{i}", "record": {"attributes": {"type": "QuoteLineItem", "method": "POST"},
            "QuoteId": "@{refQuote.id}", "Product2Id": e['Product2Id'], "PricebookEntryId": e['Id'], "Quantity": qty,
            "UnitPrice": e['UnitPrice'], "PeriodBoundary": "Anniversary", "StartDate": str(start), "EndDate": str(end), "BillingFrequency": "Annual"}})
    body = {"pricingPref": "System", "graph": {"graphId": "seed", "records": recs}}
    if bundle:   # bundles only expand their default components with this block
        body["configurationPref"] = {"configurationMethod": "System", "configurationOptions": {
            "validateProductCatalog": RULES, "validateAmendRenewCancel": True, "executeConfigurationRules": RULES, "addDefaultConfiguration": True}}
    return rest(f'/services/data/{API}/connect/rev/sales-transaction/actions/place', 'POST', body, tag)

def wait_count(soql, minimum, tries=14, pause=15):
    n = 0
    for _ in range(tries):
        n = q(soql)[0]['n']
        if n >= minimum: return n
        time.sleep(pause)
    return n

def order_and_activate(quote_id, tag):
    r = action('createOrdersFromQuote', [{"quoteId": quote_id}], 'o_' + tag)
    try: oid = r[0]['outputValues']['orderIds'][0]
    except Exception: raise RuntimeError('createOrdersFromQuote failed: ' + json.dumps(r)[:600])
    time.sleep(5)
    ok, err, _ = apex(f"Order x=[SELECT Id FROM Order WHERE Id='{oid}']; x.Status='Activated'; update x;", 'act_' + tag)
    if not ok: raise RuntimeError('activate failed: ' + err[:500])
    return oid

def renewal_terms(acct, tag):
    # Renewal term must be in the selling model's unit: Term Annual -> 1 / Annual (12 / Months gave a 12-YEAR renewal)
    apex(f"List<Asset> a=[SELECT Id FROM Asset WHERE AccountId='{acct}' AND (RenewalTerm=null OR RenewalTermUnit=null)]; "
         f"for(Asset x:a){{x.RenewalTerm=1;x.RenewalTermUnit='Annual';}} update a;", 'rt_' + tag)

def initial(key, c):
    s = load(); o = s.setdefault(key, {}); start = D(c['start']); end = end_of(start, c['months']); acct = c['accountId']
    if 'opp' not in o:
        cd = start - timedelta(days=1)
        cur = f", CurrencyIsoCode='{CFG['currency']}'" if CFG.get('currency') else ''
        ok, err, dbg = apex(f"Opportunity x=new Opportunity(Name='{c['name']}', AccountId='{acct}', StageName='{CFG.get('openStage', 'Negotiation')}', "
                            f"CloseDate=Date.newInstance({cd.year},{cd.month},{cd.day}), Type='New Business'{cur}, Pricebook2Id='{PB}'); insert x; System.debug('OPP='+x.Id);", 'opp_' + key)
        if not ok: raise RuntimeError(err)
        o['opp'] = dbg[0].split('=')[1]; save(s); log(key, 'opp', o['opp'])
    if 'quote' not in o:
        r = place_quote(c['name'] + ' (Initial)', o['opp'], c['lines'], start, end, c.get('bundle', False), 'q_' + key)
        if not isinstance(r, dict) or not r.get('isSuccess'): raise RuntimeError('quote failed: ' + json.dumps(r)[:800])
        o['quote'] = r['salesTransactionId']; save(s); log(key, 'quote', o['quote']); time.sleep(10)
    if 'order' not in o:
        o['order'] = order_and_activate(o['quote'], key); save(s); log(key, 'order activated', o['order'])
    log(key, 'assets', wait_count(f"SELECT COUNT(Id) n FROM Asset WHERE AccountId='{acct}'", 1))
    if 'contract' not in o:
        r = action('createContract', [{"sourceId": o['quote']}], 'c_' + key)
        try: o['contract'] = r[0]['outputValues']['contractId']
        except Exception: raise RuntimeError('createContract failed: ' + json.dumps(r)[:600])
        save(s)
    ok, err, _ = apex(f"Contract c=[SELECT Id, Status FROM Contract WHERE Id='{o['contract']}']; "
                      f"c.StartDate=Date.newInstance({start.year},{start.month},{start.day}); c.ContractTerm={c['months']}; update c; "
                      f"if(c.Status!='Activated'){{ c.Status='Activated'; update c; }}", 'fin_' + key)
    renewal_terms(acct, key); log(key, 'contract', o['contract'], ok, err[:200])

def finish_change(key, c, quote_id, slot):
    s = load(); o = s[key]; acct = c['accountId']
    before = q(f"SELECT COUNT(Id) n FROM AssetAction WHERE Asset.AccountId='{acct}'")[0]['n']
    if slot not in o:
        o[slot] = order_and_activate(quote_id, slot + key); save(s); log(key, slot, o[slot])
    log(key, 'asset actions', before, '->', wait_count(f"SELECT COUNT(Id) n FROM AssetAction WHERE Asset.AccountId='{acct}'", before + 1))
    time.sleep(10); renewal_terms(acct, key)

def event(key, c):
    ev = c.get('event')
    if not ev: return
    s = load(); o = s[key]; acct = c['accountId']; eff = D(ev['date'])
    aid = q(f"SELECT Id FROM Asset WHERE AccountId='{acct}' AND Product2.ProductCode='{ev['productCode']}' AND ParentId = null LIMIT 1")[0]['Id']
    if ev['type'] == 'cancel':
        if 'cancelQuote' not in o:
            r = action('initiateCancellation', [{"cancelAssetIds": [aid], "cancelStartDate": f"{eff}T00:00:00.000Z", "cancelOutputType": "Quote"}], 'cx_' + key)
            try: o['cancelQuote'] = r[0]['outputValues'].get('cancelRecordId') or r[0]['outputValues'].get('cancelQuoteId')
            except Exception: raise RuntimeError('initiateCancellation failed: ' + json.dumps(r)[:800])
            save(s); time.sleep(12)
        return finish_change(key, c, o['cancelQuote'], 'cancelOrder')
    if 'amendQuote' not in o:   # amendAssetIds must be an ARRAY; pass the bundle parent or standalone asset; no amendContractId
        r = action('initiateAmendment', [{"amendAssetIds": [aid], "amendStartDate": f"{eff}T00:00:00.000Z",
                                          "quantityChange": ev.get('quantityChange', 0), "amendOutputType": "Quote"}], 'am_' + key)
        try: o['amendQuote'] = r[0]['outputValues']['amendRecordId']
        except Exception: raise RuntimeError('initiateAmendment failed: ' + json.dumps(r)[:800])
        save(s); log(key, 'amend quote', o['amendQuote']); time.sleep(12)
    if ev.get('addProductCode') and not o.get('amendAdded'):
        e = pbe(ev['addProductCode']); term_end = end_of(D(c['start']), c['months'])
        body = {"pricingPref": "System", "graph": {"graphId": "am", "records": [
            {"referenceId": "refQuote", "record": {"attributes": {"type": "Quote", "method": "PATCH", "id": o['amendQuote']}}},
            {"referenceId": "refNew", "record": {"attributes": {"type": "QuoteLineItem", "method": "POST"}, "QuoteId": o['amendQuote'],
             "Product2Id": e['Product2Id'], "PricebookEntryId": e['Id'], "Quantity": ev.get('addQuantity', 1), "UnitPrice": e['UnitPrice'],
             "PeriodBoundary": "Anniversary", "StartDate": str(eff), "EndDate": str(term_end), "BillingFrequency": "Annual"}}]}}
        r = rest(f'/services/data/{API}/connect/rev/sales-transaction/actions/place', 'POST', body, 'amadd_' + key)
        if not isinstance(r, dict) or not r.get('isSuccess'): raise RuntimeError('add line failed: ' + json.dumps(r)[:800])
        o['amendAdded'] = True; save(s); log(key, 'added', ev['addProductCode']); time.sleep(10)
    finish_change(key, c, o['amendQuote'], 'amendOrder')

def close_won(key, c):
    o = load()[key]; ids = "','".join(o[k] for k in ('quote', 'amendQuote', 'cancelQuote') if o.get(k))
    ok, err, dbg = apex(f"Set<Id> ids=new Set<Id>{{'{o['opp']}'}}; for(Quote x:[SELECT OpportunityId FROM Quote WHERE Id IN ('{ids}') AND OpportunityId!=null]) ids.add(x.OpportunityId); "
                        f"List<Opportunity> os=[SELECT Id FROM Opportunity WHERE Id IN :ids AND IsClosed=false]; for(Opportunity x:os) x.StageName='Closed Won'; update os; System.debug('WON='+os.size());", 'won_' + key)
    log(key, 'closed won', ok, err[:200], dbg)

def check(key, c):
    for r in q(f"SELECT Asset.Product2.ProductCode, StartDate, EndDate, Quantity, Mrr FROM AssetStatePeriod WHERE Asset.AccountId='{c['accountId']}' AND Mrr != 0 ORDER BY Asset.Product2.ProductCode, StartDate"):
        log(key, 'ASP', r['Asset']['Product2']['ProductCode'], r['StartDate'][:10], r['EndDate'][:10], r['Quantity'], round(r['Mrr'], 2))
    log(key, 'actions', [(a['CategoryEnum'], a['n']) for a in q(f"SELECT CategoryEnum, COUNT(Id) n FROM AssetAction WHERE Asset.AccountId='{c['accountId']}' GROUP BY CategoryEnum")])

step = sys.argv[2] if len(sys.argv) > 2 else 'all'
keys = [sys.argv[3]] if len(sys.argv) > 3 else list(CFG['customers'])
for k in keys:
    c = CFG['customers'][k]; log('#####', k, step)
    if step in ('initial', 'all'): initial(k, c)
    if step in ('event', 'all'): event(k, c)
    if step in ('close', 'all'): close_won(k, c)
    if step in ('check', 'all'): check(k, c)
