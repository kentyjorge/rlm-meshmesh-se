# Demo Org Test Data: Accounts, Contacts & Opportunities

## Overview
Loads a realistic, ready-made set of B2B test data into a fresh Salesforce demo org: **98 accounts, 138 contacts and 239 opportunities**. The set was extracted from a pre-release demo org on 2026-11-24. Use it right after spinning up a demo org, so pipelines, account pages, reports and quoting demos have believable data.

- **Data file:** `seed-data.json` holds the full set. `accounts-summary.csv` is a human-readable index (one row per account).
- **Dates:** every date is stored relative to the load day (`{"daysFromLoad": N}`). Close dates, QBR dates and lease expirations always look current, whenever the data is loaded.
- **Standard fields** (`fields`) always load. **Demo-specific custom fields** (`customFields`, e.g. print spend, lease expiration, branch, region, buying role) load only if those fields exist in the target org. Otherwise they are skipped.
- **Complete accounts:** every account has a Phone, Type, Industry, Employees, Annual Revenue, Website, Description, and full Billing and Shipping address (street, city, state, postal code, country). Generated phone numbers use the fictional 555-01xx range; generated firmographics are plausible but fictional (see Step 6). **Every account has at least one contact**; accounts that had none in the source got a generated primary contact (IT or security leader, partner manager for partners).
- **Demo Scenario field:** the standard Account Site field is relabelled **Demo Scenario** and left empty on every account, so it can tag the records a demo storyline uses.
- **Duplicates:** accounts that already exist (same name) or that the org's duplicate rules flag as a match are skipped, with their contacts and opportunities.
- **Links:** contacts and opportunities are created under their account. The account hierarchy (2 parent links) and contact "reports to" links (2) are re-linked after loading.
- **Not included:** record owners (everything is owned by the loading user), record types, price books, products, quotes, contracts, partner links and the two opportunities that had no account.

What's in it:

| | |
|---|---|
| Account types | Customer 60 · Prospect 32 · Partner 4 · Distributor 1 · Other 1 (no blanks) |
| Industries | 22 on every account (Technology, Healthcare, Education, Transportation, Financial Services, Hospitality, Engineering, Government, Manufacturing, Media, …) |
| Opportunity stages | Closed Won 86 · Proposal/Price Quote 54 · Closed Lost 42 · Prospecting 30 · Needs Analysis 8 · Negotiation/Review 8 · Value Proposition 7 · Qualification 2 · other 2 |
| Opportunity types | Existing Customer - Upsell 95 · New Business 55 · Add-On Business 10 · Existing Business 3 · blank 76 |
| Currencies | USD 93 · AUD, CHF, EUR, GBP, JPY 1 each (non-USD only kept when multi-currency is enabled) |

## Prerequisites

### Required Connections
- Salesforce org (salesforce-core connection) with System Administrator access. This is the new demo org; alias below is `{{ORG_ALIAS}}`.

### Other Requirements
- `python3` and the Salesforce CLI on the agent machine (both standard in the workspace).
- The recipe files `seed-data.json` (required), `load_seed.py.txt` and `complete_accounts.py.txt` (the two scripts, also printed below), and `accounts-summary.csv` (optional), from the recipe reference folder, e.g. `.refs/demo-org-seed-accounts-contacts-opportunities/`.
- Optional, for the custom fields to load: the demo's custom fields deployed in the target org first (see Notes). Without them, the standard data still loads completely.

## Steps

### Step 1: Confirm the target org and check for existing data
Ask the user which connected org to load into if more than one is attached. Never load into a production org without explicit confirmation.
```bash
sf org display --target-org {{ORG_ALIAS}} --json | jq '.result | {username, instanceUrl, id}'
sf data query --target-org {{ORG_ALIAS}} -q "SELECT COUNT() FROM Account"
sf data query --target-org {{ORG_ALIAS}} -q "SELECT COUNT() FROM Opportunity"
```
If the org already has accounts with the same names, the loader skips those accounts and their children (use `--force` to load them anyway as duplicates).

### Step 2: Copy the scripts into a scratch folder
Copy `load_seed.py.txt` and `complete_accounts.py.txt` from the recipe folder (saving them as `load_seed.py` and `complete_accounts.py`) into a **separate** working folder (not inside the reference folder). For reference, `load_seed.py` contains exactly this:

```python
"""Load demo seed data (accounts + contacts + opportunities) into a Salesforce org.

Usage: python3 load_seed.py <org-alias> <seed-data.json> [--dry-run] [--no-custom] [--force]
  --dry-run   build and validate everything against the org's schema, write nothing
  --no-custom skip customFields even if the fields exist
  --force     load accounts even if an account with the same Name already exists
Writes load-result.json (created Ids, for cleanup) next to the seed file.
"""
import json, subprocess, sys, datetime, os, tempfile

API = 'v66.0'
args = [a for a in sys.argv[1:] if not a.startswith('--')]
flags = {a for a in sys.argv[1:] if a.startswith('--')}
ORG, SEED = args[0], args[1]
DRY, NO_CUSTOM, FORCE = '--dry-run' in flags, '--no-custom' in flags, '--force' in flags
TODAY = datetime.date.today()


def sf(a, body=None):
    cmd = ['sf'] + a + ['--target-org', ORG, '--json']
    tmp = None
    if body is not None:
        tmp = tempfile.NamedTemporaryFile('w', suffix='.json', delete=False)
        json.dump(body, tmp); tmp.close()
        cmd[cmd.index('--body') + 1] = '@' + tmp.name
    out = subprocess.run(cmd, capture_output=True, text=True).stdout
    if tmp: os.unlink(tmp.name)
    try:
        return json.loads(out)
    except ValueError:
        return {'status': 1, 'raw': out}


def rest(method, path, body):
    return sf(['api', 'request', 'rest', f'/services/data/{API}{path}', '--method', method, '--body', 'X'], body)


schema = {}
for obj in ('Account', 'Contact', 'Opportunity'):
    fields = sf(['sobject', 'describe', '--sobject', obj])['result']['fields']
    schema[obj] = {f['name']: f for f in fields if f['createable']}
state_picklists = 'BillingStateCode' in schema['Account']
log = {'droppedFields': {}, 'droppedValues': {}}


def note(kind, key):
    log[kind][key] = log[kind].get(key, 0) + 1


def clean(obj, fields, custom):
    out = {}
    items = list(fields.items()) + ([] if NO_CUSTOM else list(custom.items()))
    for k, v in items:
        f = schema[obj].get(k)
        if isinstance(v, dict) and 'daysFromLoad' in v:
            v = str(TODAY + datetime.timedelta(days=v['daysFromLoad']))
        if state_picklists and k[-5:] in ('State', 'untry') and k.replace('State', 'StateCode').replace('Country', 'CountryCode') in schema[obj]:
            code = k.replace('State', 'StateCode').replace('Country', 'CountryCode')
            if len(str(v)) == 2:
                k, f = code, schema[obj][code]
            else:
                note('droppedValues', f'{obj}.{k}={v}'); continue
        if f is None:
            note('droppedFields', f'{obj}.{k}'); continue
        if f['type'] in ('picklist', 'multipicklist') and f.get('restrictedPicklist'):
            allowed = {p['value'] for p in f['picklistValues'] if p['active']}
            if f['type'] == 'picklist' and v not in allowed:
                note('droppedValues', f'{obj}.{k}={v}'); continue
        out[k] = v
    if obj == 'Opportunity':
        out.setdefault('StageName', 'Prospecting'); out.setdefault('CloseDate', str(TODAY + datetime.timedelta(days=30)))
    return out


seed = json.load(open(SEED))
existing = set()
if not FORCE:
    r = sf(['data', 'query', '-q', 'SELECT Name FROM Account'])
    existing = {x['Name'] for x in r.get('result', {}).get('records', [])}

batches, cur, size, skipped = [], [], 0, []
refmap = {}
for i, acc in enumerate(seed['accounts']):
    if acc['fields'].get('Name') in existing:
        skipped.append(acc['fields']['Name']); continue
    ref = f'A{i}'; refmap[ref] = ('Account', acc['key'])
    rec = {'attributes': {'type': 'Account', 'referenceId': ref}}
    rec.update(clean('Account', acc['fields'], acc.get('customFields', {})))
    n = 1
    kids = []
    for j, c in enumerate(acc['contacts']):
        cref = f'C{i}x{j}'; refmap[cref] = ('Contact', c['key'])
        kids.append({'attributes': {'type': 'Contact', 'referenceId': cref}, **clean('Contact', c['fields'], c.get('customFields', {}))})
    if kids: rec['Contacts'] = {'records': kids}; n += len(kids)
    opps = []
    for j, o in enumerate(acc['opportunities']):
        oref = f'O{i}x{j}'; refmap[oref] = ('Opportunity', f"{acc['key']}#{j}")
        opps.append({'attributes': {'type': 'Opportunity', 'referenceId': oref}, **clean('Opportunity', o['fields'], o.get('customFields', {}))})
    if opps: rec['Opportunities'] = {'records': opps}; n += len(opps)
    if n > 200:
        sys.exit(f'Account {acc["key"]} has {n} records; split it (tree limit is 200 per request).')
    if size + n > 200:
        batches.append(cur); cur, size = [], 0
    cur.append(rec); size += n
if cur: batches.append(cur)

print(json.dumps({'today': str(TODAY), 'stateCountryPicklists': state_picklists, 'batches': len(batches),
                  'recordsPerBatch': [sum(1 + len(r.get('Contacts', {}).get('records', [])) + len(r.get('Opportunities', {}).get('records', [])) for r in b) for b in batches],
                  'skippedExisting': len(skipped), **log}, indent=1))
if DRY:
    json.dump(batches, open(os.path.join(os.path.dirname(os.path.abspath(SEED)), 'dry-run-payload.json'), 'w'), indent=1)
    sys.exit(0)

def unwrap(res):
    """'sf api request rest' returns {statusCode, headers, body}; older CLIs return the body directly."""
    body = res.get('result', res)
    if isinstance(body, dict) and 'body' in body and 'statusCode' in body:
        body = body['body']
        if isinstance(body, str):
            try: body = json.loads(body)
            except ValueError: pass
    return body


created, dupes = {}, []
for b in batches:
    while b:
        body = unwrap(rest('POST', '/composite/tree/Account', {'records': b}))
        if isinstance(body, dict) and not body.get('hasErrors') and 'results' in body:
            for r in body['results']:
                obj, key = refmap[r['referenceId']]
                created[f'{obj}:{key}'] = r['id']
            break
        errs = [(r['referenceId'], e) for r in (body.get('results', []) if isinstance(body, dict) else []) for e in r.get('errors', [])]
        if errs and all(e['statusCode'] == 'DUPLICATES_DETECTED' for _, e in errs):
            # a duplicate rule matched an existing record: drop those accounts (with children) and retry the batch
            bad = {ref[1:].split('x')[0] for ref, _ in errs}
            for rec in b:
                if rec['attributes']['referenceId'][1:] in bad: dupes.append(rec['Name'])
            b = [rec for rec in b if rec['attributes']['referenceId'][1:] not in bad]
            continue
        print('BATCH FAILED (whole batch rolled back):', json.dumps(errs or body)[:2000]); break
if dupes:
    print('skipped as duplicates (matched by a duplicate rule):', dupes)

# Second pass: account hierarchy and reports-to links
updates = []
for acc in seed['accounts']:
    aid = created.get(f"Account:{acc['key']}")
    if aid and acc.get('parentKey') and created.get(f"Account:{acc['parentKey']}"):
        updates.append({'attributes': {'type': 'Account'}, 'id': aid, 'ParentId': created[f"Account:{acc['parentKey']}"]})
    for c in acc['contacts']:
        cid = created.get(f"Contact:{c['key']}")
        if cid and c.get('reportsToKey') and created.get(f"Contact:{c['reportsToKey']}"):
            updates.append({'attributes': {'type': 'Contact'}, 'id': cid, 'ReportsToId': created[f"Contact:{c['reportsToKey']}"]})
if updates:
    print('links:', json.dumps(rest('PATCH', '/composite/sobjects', {'allOrNone': False, 'records': updates}).get('result'))[:500])

json.dump(created, open(os.path.join(os.path.dirname(os.path.abspath(SEED)), 'load-result.json'), 'w'), indent=1)
print('created', {o: sum(k.startswith(o + ':') for k in created) for o in ('Account', 'Contact', 'Opportunity')})
```

What it does:
- **Schema check:** reads the target org's schema, and drops fields that don't exist and picklist values that aren't allowed, logging each one.
- **Dates:** converts relative dates to real ones.
- **State/country picklists:** if enabled, maps 2-letter values to the State/Country Code fields.
- **Loading:** creates each account with its contacts and opportunities in batches of up to 200 records. A failed batch rolls back as a whole.
- **Duplicate rules:** if a batch is rejected with DUPLICATES_DETECTED, the flagged accounts (and their children) are dropped and the batch is retried automatically. They're listed as `skipped as duplicates`.
- **Response handling:** reads both response shapes the CLI can return (a `{statusCode, headers, body}` wrapper, or the plain body). Older copies of this loader misread the wrapper and reported batches as failed even though they had been written.
- **Re-linking:** restores the parent account and reports-to links.
- **Result file:** writes `load-result.json` with every created Id.

`complete_accounts.py` fills blanks on accounts already in the org (Step 6) and can clear the Demo Scenario field. It contains exactly this:

```python
"""Make every demo account complete. Fills blanks only, never overwrites (one exception: a website that
points at another account's own domain is regenerated).

Fields: Phone, Type, full Billing + Shipping address, Industry, NumberOfEmployees, AnnualRevenue, Website,
Description. Accounts with no contacts get one primary contact. Optionally clears Account Site ("Demo Scenario"), which is reserved for demo tagging.

Usage:
  python3 complete_accounts.py seed <seed-data.json>                        # complete the seed file in place (also clears Site)
  python3 complete_accounts.py org  <org-alias> [--dry-run] [--clear-site]  # backfill accounts already in an org

Rules (deterministic: the same account name always gets the same values, in the seed and in any org):
  Phone      fictional number in the city's area code, 555-01xx range (reserved for fiction)
  Type       Customer if the account has a Closed Won opportunity, Partner if the name says
             "Partner"/"Reseller", otherwise Prospect
  Billing    missing street / city / state / postal code / country filled from the city table;
             accounts with no city at all get a US city picked from the table
  Shipping   missing parts copied from the (completed) billing address
  Industry   keyword match on the account name (INDUSTRY_RULES), default Technology; set first
  Employees  from AnnualRevenue / revenue-per-employee if revenue exists, else a band by Type
             (test/demo accounts 50-500), rounded to a nice number
  Revenue    employees x industry revenue-per-employee x 0.8-1.25, rounded to $100K, minimum $1M
  Website    https://www.<name slug><country TLD>; also replaces a website that is another account's domain
  Description two sentences: size, industry, location, headcount + an industry-specific security angle
  Contact    accounts with no contacts get one: name from fixed lists, IT/security title by industry
             (Partner Alliance Manager for partners), email first.last@<website domain>, account phone,
             mailing address = billing address
  Site       org mode: cleared only with --clear-site; seed mode: always cleared (seed files ship clean)
Writes before.json (org mode) with the prior values of every account, and created-contacts.json, for rollback.
"""
import json, subprocess, sys, tempfile, os, hashlib, re

API = 'v66.0'
# city: (state, postal code, phone prefix, country, phone style)
CITY = {
    'Atlanta': ('GA', '30303', '404', 'United States', 'us'), 'Austin': ('TX', '78701', '512', 'United States', 'us'),
    'Baltimore': ('MD', '21202', '410', 'United States', 'us'), 'Brooklyn': ('NY', '11201', '718', 'United States', 'us'),
    'Burlington': ('NC', '27215', '336', 'United States', 'us'), 'Charlotte': ('NC', '28202', '704', 'United States', 'us'),
    'Chicago': ('IL', '60601', '312', 'United States', 'us'), 'Cleveland': ('OH', '44114', '216', 'United States', 'us'),
    'Columbus': ('OH', '43215', '614', 'United States', 'us'), 'Dallas': ('TX', '75201', '214', 'United States', 'us'),
    'Denver': ('CO', '80202', '303', 'United States', 'us'), 'Detroit': ('MI', '48226', '313', 'United States', 'us'),
    'Dublin': ('OH', '43017', '614', 'United States', 'us'), 'Erie': ('PA', '16501', '814', 'United States', 'us'),
    'Harrison': ('NY', '10528', '914', 'United States', 'us'), 'Hartford': ('CT', '06103', '860', 'United States', 'us'),
    'Indianapolis': ('IN', '46204', '317', 'United States', 'us'), 'Milwaukee': ('WI', '53202', '414', 'United States', 'us'),
    'New York': ('NY', '10001', '212', 'United States', 'us'), 'Norfolk': ('VA', '23510', '757', 'United States', 'us'),
    'Philadelphia': ('PA', '19103', '215', 'United States', 'us'), 'Pittsburgh': ('PA', '15222', '412', 'United States', 'us'),
    'Roanoke': ('VA', '24011', '540', 'United States', 'us'), 'San Francisco': ('CA', '94105', '415', 'United States', 'us'),
    'Seattle': ('WA', '98101', '206', 'United States', 'us'), 'Tampa': ('FL', '33602', '813', 'United States', 'us'),
    'Toledo': ('OH', '43604', '419', 'United States', 'us'), 'Virginia Beach': ('VA', '23451', '757', 'United States', 'us'),
    'Wilmington': ('NC', '28401', '910', 'United States', 'us'),
    'Toronto': ('ON', 'M5H 2N2', '416', 'Canada', 'us'), 'Vancouver': ('BC', 'V6C 1T2', '604', 'Canada', 'us'),
    'Sydney': ('NSW', '2000', '+61 2 5550', 'Australia', 'intl'), 'Zurich': ('ZH', '8001', '+41 44 555', 'Switzerland', 'intl'),
    'London': ('England', 'EC2V 7HH', '+44 20 7946', 'United Kingdom', 'intl'), 'Frankfurt': ('Hesse', '60311', '+49 69 5550', 'Germany', 'intl'),
    'Tokyo': ('Tokyo', '100-0005', '+81 3 5550', 'Japan', 'intl'),
}
FALLBACK_CITIES = ['Chicago', 'Columbus', 'Pittsburgh', 'Milwaukee', 'Atlanta', 'Denver', 'Seattle', 'Dallas']
STREETS = ['Market St', 'Commerce Dr', 'Lakeview Ave', 'Main St', 'Industrial Pkwy', 'Park Ave', 'Riverside Dr',
           'Corporate Blvd', 'Harbor Way', 'Union St', 'Washington Ave', 'Madison St', 'Franklin Rd', 'Liberty Ln']
PARTS = ('Street', 'City', 'State', 'PostalCode', 'Country')

# ---------------------------------------------------------------- firmographics
# Industry: keyword match on the account name (first match wins). Values are standard Industry picklist values.
INDUSTRY_RULES = [
    (('bank', 'credit union', 'mortgage'), 'Banking'),
    (('financial', 'capital', 'trust', 'wealth', 'fund'), 'Financial Services'),
    (('insurance', 'assurance'), 'Insurance'),
    (('health', 'medical', 'clinic', 'hospital', 'pharma', 'care'), 'Healthcare & Life Sciences'),
    (('university', 'college', 'school', 'academy', 'education', 'learning'), 'Education'),
    (('construction', 'builders', 'contracting'), 'Construction'),
    (('energy', 'power', 'solar', 'oil', 'utility', 'utilities'), 'Energy'),
    (('media', 'studio', 'publishing', 'broadcast'), 'Media'),
    (('logistics', 'distribution', 'freight', 'transport', 'shipping'), 'Transportation'),
    (('hotel', 'resort', 'recreation', 'hospitality'), 'Hospitality'),
    (('foods', 'food', 'beverage', 'cola', 'farms', 'farm'), 'Food & Beverage'),
    (('manufacturing', 'industries', 'works', 'steel', 'doorcraft'), 'Manufacturing'),
    (('services', 'consulting', 'advisors', 'partners llp'), 'Consulting'),
    (('tech', 'systems', 'digital', 'software', 'cloud', 'data', 'solutions', 'partner', 'reseller',
      'distributor', 'networks', 'labs'), 'Technology'),
]
DEFAULT_INDUSTRY = 'Technology'

# Revenue per employee (USD) by industry; unknown industries use DEFAULT_RPE.
RPE = {
    'Technology': 300000, 'Financial Services': 400000, 'Banking': 400000, 'Finance': 400000, 'Insurance': 400000,
    'Energy': 600000, 'Utilities': 500000, 'Healthcare': 180000, 'Healthcare & Life Sciences': 180000,
    'Biotechnology': 300000, 'Education': 120000, 'Government': 150000, 'Not For Profit': 100000,
    'Manufacturing': 250000, 'Machinery': 250000, 'Electronics': 280000, 'Chemicals': 400000,
    'Transportation': 220000, 'Shipping': 220000, 'Hospitality': 90000, 'Recreation': 90000,
    'Engineering': 200000, 'Media': 250000, 'Entertainment': 250000, 'Communications': 300000,
    'Telecommunications': 350000, 'Food & Beverage': 280000, 'Retail': 200000, 'Apparel': 200000,
    'Real Estate': 300000, 'Construction': 230000, 'Legal': 250000, 'Consulting': 200000,
    'Agriculture': 180000, 'Environmental': 200000,
}
DEFAULT_RPE = 200000

# Employee bands by account Type (min, max); test/demo accounts use TEST_BAND.
BANDS = {'Customer': (250, 5000), 'Prospect': (50, 2500), 'Partner': (20, 500), 'Distributor': (20, 500)}
DEFAULT_BAND = (100, 2000)
TEST_BAND = (50, 500)
TEST_WORDS = ('check', 'verify', 'probe', 'sample', 'demo', ' zz', 'test', 'dry run', 'quantumbit')

INDUSTRY_PHRASE = {
    'Technology': 'technology company', 'Financial Services': 'financial services firm', 'Banking': 'bank',
    'Finance': 'financial services firm', 'Insurance': 'insurance provider', 'Energy': 'energy company',
    'Utilities': 'utility', 'Healthcare': 'healthcare provider', 'Healthcare & Life Sciences': 'healthcare and life sciences organisation',
    'Biotechnology': 'biotechnology company', 'Education': 'education institution', 'Government': 'public sector organisation',
    'Not For Profit': 'not-for-profit organisation', 'Manufacturing': 'manufacturer', 'Machinery': 'machinery manufacturer',
    'Electronics': 'electronics company', 'Chemicals': 'chemicals company', 'Transportation': 'transportation and logistics company',
    'Shipping': 'shipping company', 'Hospitality': 'hospitality group', 'Recreation': 'recreation organisation',
    'Engineering': 'engineering firm', 'Media': 'media company', 'Entertainment': 'entertainment company',
    'Communications': 'communications company', 'Telecommunications': 'telecommunications provider',
    'Food & Beverage': 'food and beverage company', 'Retail': 'retailer', 'Apparel': 'apparel company',
    'Real Estate': 'real estate firm', 'Construction': 'construction company', 'Legal': 'law firm',
    'Consulting': 'professional services firm', 'Agriculture': 'agricultural business', 'Environmental': 'environmental services company',
}
INDUSTRY_FOCUS = {
    'Technology': 'Runs cloud infrastructure, CI/CD pipelines and admin consoles that depend on tightly controlled credentials and secrets.',
    'Financial Services': 'Secures customer financial data and privileged access across branches, trading systems and digital channels.',
    'Banking': 'Protects customer accounts and core banking systems, with strict PCI DSS and audit requirements on privileged access.',
    'Finance': 'Secures customer financial data and privileged access across branches, trading systems and digital channels.',
    'Insurance': 'Handles policyholder and claims data across agents, adjusters and partner portals.',
    'Energy': 'Operates critical infrastructure where remote and vendor access to operational systems must be controlled and recorded.',
    'Utilities': 'Operates critical infrastructure where remote and vendor access to operational systems must be controlled and recorded.',
    'Healthcare': 'Protects patient and clinical data across hospitals, clinics and remote staff under HIPAA.',
    'Healthcare & Life Sciences': 'Protects patient, clinical and research data across sites, labs and remote staff under HIPAA.',
    'Education': 'Supports students, faculty and IT staff with shared systems, research data and a constant flow of new users.',
    'Government': 'Manages citizen data and shared administrative systems with strict access and audit obligations.',
    'Manufacturing': 'Connects plant systems, ERP and supplier portals, with shared admin accounts on the shop floor.',
    'Transportation': 'Coordinates fleets, depots and partner systems, with many shared operational logins.',
    'Hospitality': 'Runs property, reservation and payment systems across many sites with high staff turnover.',
    'Engineering': 'Manages project data, CAD systems and contractor access across distributed teams.',
    'Media': 'Manages content systems, social accounts and agency access across creative teams.',
    'Food & Beverage': 'Runs production, distribution and retail systems with shared credentials across sites.',
    'Retail': 'Runs point-of-sale, e-commerce and store systems that handle cardholder data.',
    'Real Estate': 'Manages property, tenant and financial systems across portfolios and brokers.',
    'Construction': 'Coordinates project sites, subcontractors and field teams that share system access.',
    'Legal': 'Protects confidential client matters and document systems across partners and staff.',
    'Consulting': 'Gives consultants access to many client environments that must be separated and audited.',
    'Agriculture': 'Runs operations, supply chain and equipment systems across farms and distribution sites.',
}
DEFAULT_FOCUS = 'Manages business systems and shared administrative access across teams and locations.'

COUNTRY_TLD = {'United Kingdom': '.co.uk', 'UK': '.co.uk', 'England': '.co.uk', 'Germany': '.de', 'Australia': '.com.au',
               'Canada': '.ca', 'Switzerland': '.ch', 'Japan': '.co.jp'}
SUFFIXES = {'inc', 'llc', 'ltd', 'co', 'corp', 'corporation', 'group', 'company', 'the', 'plc', 'gmbh', 'ag', 'sa', 'llp'}


def h(name, salt=''):
    return int(hashlib.md5((salt + name).encode()).hexdigest(), 16)


def is_test(name):
    n = ' ' + name.lower()
    return any(w in n for w in TEST_WORDS)


def infer_industry(name):
    n = name.lower()
    for words, ind in INDUSTRY_RULES:
        if any(w in n for w in words):
            return ind
    return DEFAULT_INDUSTRY


def nice(n):
    n = int(n)
    if n >= 1000: return max(1000, int(round(n / 50.0)) * 50)
    return max(10, int(round(n / 10.0)) * 10)


def slug(name):
    base = re.sub(r'\(.*?\)', ' ', name).lower()
    words = [w for w in re.split(r'[^a-z0-9]+', base) if w and w not in SUFFIXES]
    return ''.join(words) or re.sub(r'[^a-z0-9]', '', name.lower()) or 'account'


def domain_of(url):
    d = re.sub(r'^https?://', '', (url or '').strip().lower()).split('/')[0]
    return d[4:] if d.startswith('www.') else d


def website_for(name, country):
    return f"https://www.{slug(name)}{COUNTRY_TLD.get(country or '', '.com')}"


def phone_for(name, city):
    _, _, prefix, _, style = CITY.get(city, CITY['Chicago'])
    nn = h(name, 'ph') % 100
    return f'({prefix}) 555-01{nn:02d}' if style == 'us' else f'{prefix} 01{nn:02d}'


def complete(name, f, has_won, slug_owner=None):
    """Return dict of field -> value to set (blanks only, plus the website-fix rule) for one account's fields f.
    slug_owner maps a name slug to the account name that owns it (for the website-fix rule)."""
    out = {}
    blank = lambda k: f.get(k) in (None, '') and out.get(k) in (None, '')
    val = lambda k: out.get(k) if out.get(k) not in (None, '') else f.get(k)
    # --- address, phone, type (unchanged rules)
    city = f.get('BillingCity') or f.get('ShippingCity')
    if not city:
        city = FALLBACK_CITIES[h(name, 'city') % len(FALLBACK_CITIES)]
    state, postal, _, country, _ = CITY.get(city, (None, None, None, None, None))
    gen = {'Street': f"{100 + h(name, 'st') % 9800} {STREETS[h(name, 'sn') % len(STREETS)]}",
           'City': city, 'State': state, 'PostalCode': postal, 'Country': country}
    for p in PARTS:
        if blank('Billing' + p):
            v = f.get('Shipping' + p) or gen[p]
            if v: out['Billing' + p] = v
    for p in PARTS:
        if blank('Shipping' + p):
            v = f.get('Billing' + p) or out.get('Billing' + p)
            if v: out['Shipping' + p] = v
    if blank('Phone'):
        out['Phone'] = phone_for(name, val('BillingCity') or city)
    if blank('Type'):
        out['Type'] = 'Customer' if has_won else ('Partner' if any(w in name for w in ('Partner', 'Reseller')) else 'Prospect')
    # --- industry first (revenue and description depend on it)
    if blank('Industry'):
        out['Industry'] = infer_industry(name)
    industry = val('Industry')
    rpe = RPE.get(industry, DEFAULT_RPE)
    # --- employees and revenue
    if blank('NumberOfEmployees'):
        rev = f.get('AnnualRevenue')
        if rev:
            out['NumberOfEmployees'] = nice(max(10, float(rev) / rpe))
        else:
            lo, hi = TEST_BAND if is_test(name) else BANDS.get(val('Type'), DEFAULT_BAND)
            out['NumberOfEmployees'] = nice(lo + (h(name, 'emp') % 1000) / 999.0 * (hi - lo))
    if blank('AnnualRevenue'):
        jitter = 0.8 + (h(name, 'rev') % 1000) / 999.0 * 0.45
        rev = int(val('NumberOfEmployees')) * rpe * jitter
        out['AnnualRevenue'] = max(1000000, int(round(rev / 100000.0)) * 100000)
    # --- website (blank, or pointing at another account's own domain)
    own = website_for(name, val('BillingCountry'))
    if blank('Website'):
        out['Website'] = own
    elif slug_owner:
        d = domain_of(f.get('Website')).split('.')[0]
        owner = slug_owner.get(d)
        if owner and owner != name and slug(name) != d:
            out['Website'] = own
    # --- description
    if blank('Description'):
        emp = int(val('NumberOfEmployees') or 0)
        size = 'specialist' if emp < 200 else ('mid-sized' if emp < 2000 else 'large')
        place = ', '.join(x for x in (val('BillingCity'), val('BillingState') or val('BillingCountry')) if x)
        phrase = INDUSTRY_PHRASE.get(industry)
        lead = f"{name} is a {size} {phrase}" if phrase else f"{name} is an organisation"
        out['Description'] = (f"{lead} based in {place}, with about {emp:,} employees. "
                              f"{INDUSTRY_FOCUS.get(industry, DEFAULT_FOCUS)}")
    return out


# ---------------------------------------------------------------- primary contact (accounts with no contacts)
FIRST = ['Avery', 'Jordan', 'Morgan', 'Taylor', 'Casey', 'Riley', 'Jamie', 'Quinn', 'Dana', 'Reese', 'Elena', 'Marcus',
         'Priya', 'Daniel', 'Sofia', 'Omar', 'Hannah', 'Lucas', 'Grace', 'Nathan', 'Maya', 'Ethan', 'Chloe', 'Samuel']
LAST = ['Bennett', 'Okafor', 'Lindqvist', 'Ramirez', 'Chen', 'Whitaker', 'Patel', 'Novak', 'Harrington', 'Sato',
        'Delgado', 'Fischer', 'Morrison', 'Kowalski', 'Brennan', 'Nakamura', 'Ellison', 'Castillo', 'Hughes', 'Varga']
TITLES = {'Technology': 'Chief Information Security Officer', 'Banking': 'Head of Information Security',
          'Financial Services': 'VP, IT Security', 'Finance': 'VP, IT Security', 'Insurance': 'Director of IT Security',
          'Healthcare': 'Director of IT', 'Healthcare & Life Sciences': 'Director of IT', 'Education': 'Director of IT Services',
          'Government': 'IT Security Manager', 'Legal': 'IT Director', 'Consulting': 'Head of IT'}
DEFAULT_TITLE = 'IT Director'
PARTNER_TITLE = 'Partner Alliance Manager'
CONTACT_ADDR = ('Street', 'City', 'State', 'PostalCode', 'Country')


def contact_for(name, a):
    """One primary contact for an account dict a (completed account fields)."""
    fn = FIRST[h(name, 'cfn') % len(FIRST)]
    ln = LAST[h(name, 'cln') % len(LAST)]
    dom = domain_of(a.get('Website')) or (slug(name) + '.com')
    typ = a.get('Type') or ''
    c = {'FirstName': fn, 'LastName': ln,
         'Title': PARTNER_TITLE if typ in ('Partner', 'Reseller', 'Distributor') else TITLES.get(a.get('Industry'), DEFAULT_TITLE),
         'Email': f"{fn.lower()}.{ln.lower()}@{dom}", 'Phone': a.get('Phone')}
    for part in CONTACT_ADDR:
        if a.get('Billing' + part): c['Mailing' + part] = a['Billing' + part]
    return {k: v for k, v in c.items() if v}


def sf(a, body=None, org=None):
    cmd = ['sf'] + a + ['--target-org', org, '--json']
    tmp = None
    if body is not None:
        tmp = tempfile.NamedTemporaryFile('w', suffix='.json', delete=False); json.dump(body, tmp); tmp.close()
        cmd += ['--body', '@' + tmp.name]
    out = subprocess.run(cmd, capture_output=True, text=True).stdout
    if tmp: os.unlink(tmp.name)
    r = json.loads(out)
    res = r.get('result', r)
    # 'sf api request rest' wraps the response as {statusCode, headers, body}
    if isinstance(res, dict) and 'statusCode' in res and 'body' in res:
        res = res['body']
        if isinstance(res, str):
            try: res = json.loads(res)
            except ValueError: pass
    return res


GROUPS = ('Phone', 'Type', 'Industry', 'NumberOfEmployees', 'AnnualRevenue', 'Website', 'Description')


def count(n, fills, before):
    for g in GROUPS:
        if g in fills:
            key = 'Website fixed' if g == 'Website' and before.get('Website') else g
            n[key] = n.get(key, 0) + 1
    if any(k.startswith('Billing') for k in fills): n['Billing'] = n.get('Billing', 0) + 1
    if any(k.startswith('Shipping') for k in fills): n['Shipping'] = n.get('Shipping', 0) + 1


def run_seed(path):
    d = json.load(open(path))
    owners = {slug(a['fields']['Name']): a['fields']['Name'] for a in d['accounts']}
    n = {}
    for a in d['accounts']:
        f = a['fields']
        won = any(o['fields'].get('StageName') == 'Closed Won' for o in a['opportunities'])
        fills = complete(f['Name'], f, won, owners)
        count(n, fills, f)
        f.update(fills)
        if f.pop('Site', None) is not None: n['Site cleared'] = n.get('Site cleared', 0) + 1
        if not a['contacts']:
            a['contacts'].append({'key': a['key'] + '#c0', 'fields': contact_for(f['Name'], f), 'customFields': {}})
            n['Contact added'] = n.get('Contact added', 0) + 1
    json.dump(d, open(path, 'w'), indent=1)
    print('seed accounts completed:', n)


FIELDS = ['Id', 'Name', 'Type', 'Phone', 'Site', 'Industry', 'NumberOfEmployees', 'AnnualRevenue', 'Website', 'Description'] + \
         [f'{s}{p}' for s in ('Billing', 'Shipping') for p in PARTS]


def run_org(org, dry, clear_site):
    q = ("SELECT " + ', '.join(FIELDS) +
         ", (SELECT Id FROM Opportunities WHERE StageName = 'Closed Won' LIMIT 1), (SELECT Id FROM Contacts LIMIT 1) FROM Account")
    recs = sf(['data', 'query', '-q', q], org=org)['records']
    owners = {slug(a['Name']): a['Name'] for a in recs}
    json.dump([{k: a.get(k) for k in FIELDS} for a in recs], open('before.json', 'w'), indent=1)
    updates, contacts, n = [], [], {}
    for a in recs:
        won = bool(a.get('Opportunities') and a['Opportunities'].get('totalSize'))
        fills = complete(a['Name'], a, won, owners)
        count(n, fills, a)
        if clear_site and a.get('Site'):
            fills['Site'] = None; n['Site cleared'] = n.get('Site cleared', 0) + 1
        if fills:
            updates.append({'attributes': {'type': 'Account'}, 'id': a['Id'], **fills})
        if not (a.get('Contacts') and a['Contacts'].get('totalSize')):
            merged = {**a, **fills}
            contacts.append({'attributes': {'type': 'Contact'}, 'AccountId': a['Id'], **contact_for(a['Name'], merged)})
    if contacts: n['Contact added'] = len(contacts)
    print(f'{len(recs)} accounts; {len(updates)} need updates, {len(contacts)} need a contact:', n)
    fixes = [(a['Name'], a.get('Website'), u['Website']) for a in recs for u in updates
             if u['id'] == a['Id'] and a.get('Website') and 'Website' in u]
    for x in fixes: print('  website fix:', x)
    if dry:
        json.dump({'accountUpdates': updates, 'newContacts': contacts}, open('complete-accounts-dry-run.json', 'w'), indent=1); return
    errors = []
    for i in range(0, len(updates), 200):
        res = sf(['api', 'request', 'rest', f'/services/data/{API}/composite/sobjects', '--method', 'PATCH'],
                 {'allOrNone': False, 'records': updates[i:i + 200]}, org=org)
        for u, r in zip(updates[i:i + 200], res if isinstance(res, list) else []):
            if not r.get('success'): errors.append((u['id'], r.get('errors')))
        if not isinstance(res, list): errors.append(('batch', str(res)[:500]))
    print('updated', len(updates) - len(errors), 'errors', len(errors))
    for e in errors[:10]: print('  ', e)
    # primary contacts for accounts with none (duplicate rules can block; reported, not retried)
    created, cerr = [], []
    for i in range(0, len(contacts), 200):
        res = sf(['api', 'request', 'rest', f'/services/data/{API}/composite/sobjects', '--method', 'POST'],
                 {'allOrNone': False, 'records': contacts[i:i + 200]}, org=org)
        for c, r in zip(contacts[i:i + 200], res if isinstance(res, list) else []):
            (created if r.get('success') else cerr).append((c['AccountId'], r.get('id') or r.get('errors')))
        if not isinstance(res, list): cerr.append(('batch', str(res)[:500]))
    if contacts:
        json.dump(created, open('created-contacts.json', 'w'), indent=1)
        print('contacts created', len(created), 'errors', len(cerr))
        for e in cerr[:10]: print('  ', e)


if __name__ == '__main__':
    mode, target = sys.argv[1], sys.argv[2]
    if mode == 'seed':
        run_seed(target)
    else:
        run_org(target, '--dry-run' in sys.argv, '--clear-site' in sys.argv)
```

### Step 3: Dry run (no writes)
```bash
cp .refs/demo-org-seed-accounts-contacts-opportunities/seed-data.json ./seed-data.json
python3 load_seed.py {{ORG_ALIAS}} seed-data.json --dry-run
```
Read the output:
- `batches` should be 3 (200 / 200 / 59 records) on an empty org.
- `droppedFields` lists custom fields missing in this org, which is expected without the demo's custom fields.
- `droppedValues` lists picklist values the org doesn't allow (e.g. custom stages like "Negotiate" become "Prospecting"; non-USD currencies are dropped when multi-currency is off).
- `skippedExisting` counts accounts already in the org.

Show the user the dropped fields and values. If they want custom fields or stages kept, add them to the org first, then re-run the dry run. To load standard data only, add `--no-custom`.

### Step 4: Load
```bash
python3 load_seed.py {{ORG_ALIAS}} seed-data.json
```
Expect `created {'Account': 98, 'Contact': 138, 'Opportunity': 239}` on an empty org, or fewer when accounts already exist. Accounts the duplicate rules match (e.g. "Global Media - GR" against an existing "Global Media") are listed under `skipped as duplicates`. If a batch fails for another reason, the message shows the first error; fix the cause (see Troubleshooting) and re-run. Accounts that loaded are skipped automatically, so re-running is safe.

### Step 5: Relabel Account Site to "Demo Scenario"
The standard Account Site field is renamed to **Demo Scenario**. Standard field labels can't be renamed by a metadata deploy (a CustomObjectTranslation deploy fails with "Cannot translate standard field: Account.Site"), so use Setup:
1. Setup -> **Rename Tabs and Labels** (`/lightning/setup/RenameTab/home`), language **English**.
2. Click **Edit** next to **Accounts**, then **Next** (step 2 of 2, field labels).
3. In the **Account Site** row set Singular = `Demo Scenario`, Plural = `Demo Scenarios`, and untick **Starts with vowel sound**.
4. **Save**.

The classic page can also be opened directly: `/_ui/common/i18n/RenameTabStageManager?id=Account&l=en_US&setupid=RenameTab`.

Leave the separate "Parent Account Site" label as is unless the demo needs it.

### Step 6: Complete accounts already in the org
The seed file ships complete. Accounts that existed before the load (and were skipped), or that were created by hand or by other demo builds, may still lack a phone, type, address, industry or firmographics, or have no contact. Backfill them:
```bash
python3 complete_accounts.py org {{ORG_ALIAS}} --dry-run   # writes complete-accounts-dry-run.json and before.json, changes nothing
python3 complete_accounts.py org {{ORG_ALIAS}}             # add --clear-site to also empty Demo Scenario (Site)
```
Rules (fills blanks only, never overwrites, except the website fix below):
- **Phone:** fictional number in the city's area code, `(AAA) 555-01NN`; international cities use the local format.
- **Type:** Customer if the account has a Closed Won opportunity, Partner if the name contains Partner or Reseller, otherwise Prospect.
- **Billing:** missing parts come from shipping, then from the built-in city table (state, postal code, country). Accounts with no city get a US city.
- **Shipping:** missing parts are copied from billing.
- **Industry** (set first, because revenue and description use it): keyword match on the account name, using standard Industry picklist values, e.g. Bank/Mortgage → Banking, Health/Medical/Clinic → Healthcare & Life Sciences, University/College/School → Education, Construction → Construction, Services/Consulting → Consulting, Tech/Systems/Digital/Cloud/Partner → Technology. Default: Technology. Edit `INDUSTRY_RULES` to change the mapping.
- **Employees:** if Annual Revenue exists, revenue ÷ the industry's revenue per employee; otherwise a band by Type (Customer 250–5,000, Prospect 50–2,500, Partner/Distributor 20–500; test accounts such as "Probe Partner ZZ" 50–500), rounded to a nice number.
- **Annual Revenue:** employees × industry revenue per employee (`RPE`, e.g. Technology $300K, Banking $400K, Healthcare $180K, Education $120K) × 0.8–1.25, rounded to $100K, minimum $1M. Real brands keep their existing figures; generated revenue is an estimate, not a real number.
- **Website:** `https://www.<name slug><country TLD>` (`.co.uk`, `.de`, `.com.au`, `.ca`, `.ch`, `.co.jp`, otherwise `.com`). **Website fix:** a website whose domain is another account's own name slug (a copy error, e.g. Apex Dynamics showing `infinitech.com`) is replaced with the account's own. This is the only overwrite; the dry run prints each one as `website fix:`.
- **Description:** two sentences: size, industry, location and headcount, plus an industry-specific security angle, e.g. "Northwind Bank is a mid-sized bank based in Dallas, TX, with about 310 employees. Protects customer accounts and core banking systems, with strict PCI DSS and audit requirements on privileged access."
- **Contact:** an account with no contacts gets one primary contact: first and last name from fixed lists (picked by the account name), title by industry (e.g. Chief Information Security Officer for Technology, Head of Information Security for Banking, Director of IT for Healthcare; Partner Alliance Manager for partners and resellers), email `first.last@<website domain>`, the account's phone, and the billing address as mailing address. Accounts that already have a contact are left alone. Created Ids are written to `created-contacts.json`.
- **Demo Scenario (Site):** in org mode cleared only with `--clear-site`, so tags added by a demo build are never wiped by accident. Seed mode always clears it (the seed must ship clean).

The values are deterministic, so the same account name always gets the same values, in the seed file and in any org. Running it twice changes nothing the second time (`0 need updates, 0 need a contact`). `before.json` holds every account's prior values; to roll back, PATCH those values back. Check the dry-run file for records owned by another demo build before applying. To re-complete a refreshed seed file: `python3 complete_accounts.py seed seed-data.json`.

## Verification
```bash
sf data query --target-org {{ORG_ALIAS}} -q "SELECT COUNT() FROM Account"
sf data query --target-org {{ORG_ALIAS}} -q "SELECT COUNT() FROM Contact"
sf data query --target-org {{ORG_ALIAS}} -q "SELECT StageName, COUNT(Id) n FROM Opportunity GROUP BY StageName"
sf data query --target-org {{ORG_ALIAS}} -q "SELECT Name, (SELECT Name FROM Contacts), (SELECT Name, StageName, CloseDate FROM Opportunities) FROM Account WHERE Name = 'Lakefront Park District'"
sf data query --target-org {{ORG_ALIAS}} -q "SELECT Name, Parent.Name FROM Account WHERE ParentId != null"
```
- Counts rise by 98 / 138 / 239 (or by fewer, if accounts were skipped).
- Open opportunities have close dates around the load date, not in 2026.
- Two accounts show a parent.
- `load-result.json` lists every created record.
- Account completeness, expect 0 incomplete accounts and the label `['Demo Scenario']`. Description is a long-text field and can't be filtered in SOQL, so the dry run is the final check: it should report `0 need updates`.
```bash
sf data query --target-org {{ORG_ALIAS}} -q "SELECT COUNT() FROM Account WHERE Phone = null OR Type = null OR Industry = null OR NumberOfEmployees = null OR AnnualRevenue = null OR Website = null OR BillingStreet = null OR BillingCity = null OR BillingState = null OR BillingPostalCode = null OR BillingCountry = null OR ShippingStreet = null OR ShippingCity = null OR ShippingState = null OR ShippingPostalCode = null OR ShippingCountry = null"
sf sobject describe --sobject Account --target-org {{ORG_ALIAS}} --json
sf data query --target-org {{ORG_ALIAS}} -q "SELECT COUNT() FROM Account WHERE Id NOT IN (SELECT AccountId FROM Contact WHERE AccountId != null)"   # expect 0
python3 complete_accounts.py org {{ORG_ALIAS}} --dry-run   # expect "0 need updates, 0 need a contact"
```

## Cleanup (optional)
To remove exactly what was loaded, delete the Ids in `load-result.json` in this order: opportunities, then contacts, then accounts.
```bash
jq -r 'to_entries[] | select(.key|startswith("Opportunity:")) | .value' load-result.json > opp-ids.txt
# repeat for Contact: and Account:, then delete each list in bulk (e.g. sf data delete bulk --sobject Opportunity --file <csv with Id header>)
```

## Troubleshooting

### Issue: Batch failed with DUPLICATES_DETECTED
**Cause:** an active duplicate rule (Accounts or Contacts) blocks the insert, often because of an account with a similar name already in the org.
**Fix:** none needed by default. The loader drops the flagged accounts and retries the batch, so near-duplicates are not created. Known matches: "Global Media - GR" (vs Global Media) and "Windy City South Side" (vs Windy City Recreation). To load them anyway, temporarily set the Account/Contact duplicate rules to "Allow" (Setup -> Duplicate Rules), re-run, then restore the rules.

### Issue: Loader said "BATCH FAILED" but records were created
**Cause:** older copies of the loader didn't unwrap the CLI's `{statusCode, headers, body}` response, so successful batches (status 201) were reported as failed and their Ids weren't saved in `load-result.json`.
**Fix:** use the current `load_seed.py`. If an old copy already ran, re-run the current loader: existing accounts are skipped by name, and records created today can be found with `CreatedDate = TODAY`.

### Issue: "Cannot translate standard field: Account.Site" when deploying the label
**Cause:** standard field labels cannot be deployed as translations.
**Fix:** rename it through Setup -> Rename Tabs and Labels (Step 5).

### Issue: Batch failed with FIELD_CUSTOM_VALIDATION_EXCEPTION or REQUIRED_FIELD_MISSING
**Cause:** the target org has validation rules or required fields the source org didn't (e.g. a required custom field on Opportunity).
**Fix:** read the field name in the error. Either deactivate the rule during the load, or add a default for that field to every record in `seed-data.json` (add it under `fields`) and re-run.

### Issue: State or country values rejected (INVALID_OR_NULL_FOR_RESTRICTED_PICKLIST on Billing/Shipping State or Country)
**Cause:** state and country picklists are enabled, and a value isn't a valid code. Some source values are full names, like "California" or "United States".
**Fix:** the loader keeps only 2-letter values and maps them to the code fields. Full names are dropped and listed in `droppedValues`. To keep them, replace them with ISO codes in `seed-data.json` (e.g. "United States" → "US", "California" → "CA").

### Issue: Stages or types look different from the source
**Cause:** the target org's Opportunity Stage or Type picklist doesn't have a value (e.g. "Negotiate", "Order Creation", "Existing Customer - Upsell").
**Fix:** add the values to the picklist (Setup → Object Manager → Opportunity → Fields) before loading. Otherwise unknown stages fall back to "Prospecting" and unknown types are left blank.

### Issue: Currency values dropped
**Cause:** multi-currency isn't enabled in the target org, so the CurrencyIsoCode field doesn't exist.
**Fix:** expected. Everything loads in the org's default currency. Enable multi-currency first if the 5 non-USD accounts matter.

### Issue: Two accounts share a website, or a website points at a different company
**Cause:** copy errors in the source data (e.g. Apex Dynamics carried Infinitech's website).
**Fix:** `complete_accounts.py` replaces a website whose domain is another account's own name slug, and lists each fix in the dry run. Websites that don't match any account are left alone; fix those by hand.

### Issue: Generated industry looks wrong
**Cause:** industry is inferred from words in the account name, and the first matching rule wins (e.g. "Trust" → Financial Services).
**Fix:** set Industry on the account before running the script (it never overwrites), or adjust `INDUSTRY_RULES` and re-run on the seed file.

### Issue: Contact creation failed with DUPLICATES_DETECTED
**Cause:** the org's contact duplicate rule matched a generated contact (same name and email as an existing one).
**Fix:** generated names and emails are unique per account domain, so this is rare. Change the contact by hand, or set the Contact duplicate rule to Allow, re-run `complete_accounts.py org`, then restore the rule.

## Notes
- The custom fields come from the source demo: managed print and managed services, with Account lifecycle, print spend, lease and QBR fields, Opportunity branch/region/business-line/print/MSP amounts and checklist flags, and Contact buying role. They are kept in `seed-data.json` so the full data comes back in an org that has the same fields deployed. To bring them over, retrieve the CustomField metadata for those names from the source org and deploy them first.
- Firmographics (Industry, Employees, Annual Revenue, Website, Description) are generated for accounts that had none, and are fictional. Values that existed in the source org were kept as is.
- To refresh the data set from an org later, re-run the extraction: query all createable fields, drop Ids, owners, record types and system fields, and convert dates to `daysFromLoad` relative to the extraction day.
- Account names include demo-specific test accounts (e.g. "Config Check Phase3", "Probe Partner ZZ", "Manual Ramp Verify Acc"). Their old Account Site tags were removed from the seed, because the field is now the empty Demo Scenario field. Remove entries from `seed-data.json` if a cleaner list is wanted; `accounts-summary.csv` helps pick them.
