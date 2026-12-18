"""
RC-82 Billing & Finance Cockpit: demo seed.

Modes
  export <source-org>                 Capture the finance series + account channel tags to finance-seed.json
  load   <target-org> [--dry-run]     Tag accounts, then upsert the finance series (dates shifted to today)
  enrich <target-org> [--dry-run]     Fill payment channel / deposit refs and invoice PO on existing billing records
  recalc <target-org>                 Rebuild monthly actuals and today's snapshot from live Revenue Cloud data

Notes
  * The cockpit only counts accounts with Account.AD_Sales_Channel__c set (AD_CashFlow.demoAccounts()).
    `load` tags accounts by name from the capture. Use --tag-billed to also tag every account that has invoices.
  * Invoices, payments and billing schedules are NOT inserted. They come from the demo storyline
    (orders -> billing schedules -> invoice run -> payments). Run `enrich` and `recalc` afterwards.
"""
import csv, datetime as dt, json, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SEED = os.path.join(HERE, "..", "data", "finance-seed.json")

def sf(args, check=True):
    p = subprocess.run(["sf"] + args + ["--json"], capture_output=True, text=True)
    try:
        out = json.loads(p.stdout or "{}")
    except json.JSONDecodeError:
        out = {"status": 1, "message": p.stdout + p.stderr}
    if check and out.get("status", 1) != 0:
        raise SystemExit(f"sf {' '.join(args[:3])} failed: {out.get('message') or out}")
    return out

def query(org, soql):
    return sf(["data", "query", "--target-org", org, "--query", soql])["result"]["records"]

def clean(r):
    return {k: v for k, v in r.items() if k != "attributes"}

def add_months(d, n):
    if not d:
        return d
    d = dt.date.fromisoformat(d[:10])
    m = d.month - 1 + n
    y, m = d.year + m // 12, m % 12 + 1
    import calendar
    last_src = calendar.monthrange(d.year, d.month)[1]
    last_dst = calendar.monthrange(y, m)[1]
    day = last_dst if d.day == last_src else min(d.day, last_dst)
    return dt.date(y, m, day).isoformat()

import re
TOKEN = re.compile(r"(?<!\d)(\d{4})-(\d{2})(?:-(\d{2}))?(?!\d)")
def shift_text(txt, n, idmap):
    """Shift YYYY-MM / YYYY-MM-DD tokens by n months and swap source record ids for target ids."""
    if not txt:
        return txt
    def rep(mo):
        if mo.group(3):
            return add_months(mo.group(0), n)
        return add_months(mo.group(0) + "-01", n)[:7]
    out = TOKEN.sub(rep, txt)
    for src, dst in idmap.items():
        if src and src in out:
            out = out.replace(src, dst or src)
    return out

FIELDS = {
    "AD_Finance_Monthly__c": ["Account__c", "Metric_Key__c", "Metric__c", "Scenario__c", "Source__c", "Month__c", "As_Of__c",
                              "Amount__c", "Notes__c", "Account__r.Name", "Product__r.Name"],
    "AD_Finance_Snapshot__c": ["Account__c", "Invoice_Id__c", "Snapshot_Key__c", "Snapshot_Date__c", "Kind__c", "Account__r.Name", "Invoice_Number__c",
                               "Invoice_Date__c", "Due_Date__c", "Days_Overdue__c", "Days_Since_Invoice__c",
                               "Aging_Bucket__c", "Invoice_Age_Bucket__c", "Invoice_Total__c", "Open_Amount__c",
                               "Booked__c", "Invoiced__c", "Unbilled__c", "Recognized__c", "Deferred__c", "Remaining__c"],
    "AD_ERP_GL_Entry__c": ["Id", "Account__c", "SF_Document_Id__c", "AD_Seed_Key__c", "Account__r.Name", "Credit__c", "Debit__c", "ERP_Document_Number__c",
                           "Entity__c", "GL_Account_Code__c", "GL_Account_Name__c", "Memo__c", "Period__c",
                           "Posting_Date__c", "SF_Amount__c", "SF_Document_Number__c", "Source_Type__c",
                           "Sync_Status__c", "Variance__c"],
    "AD_Bank_Statement_Line__c": ["AD_Amount__c", "AD_Bank_Account__c", "AD_Bank_Ref__c", "AD_Description__c",
                                  "AD_Matched_To__c", "AD_Statement_Date__c", "AD_Status__c"],
}
DATE_FIELDS = {"Month__c", "As_Of__c", "Snapshot_Date__c", "Invoice_Date__c", "Due_Date__c", "Posting_Date__c",
               "AD_Statement_Date__c"}
EXT_ID = {"AD_Finance_Monthly__c": "Metric_Key__c", "AD_Finance_Snapshot__c": "Snapshot_Key__c",
          "AD_ERP_GL_Entry__c": "AD_Seed_Key__c"}

def flat(r):
    out = {}
    for k, v in clean(r).items():
        if isinstance(v, dict):
            out[k] = (v or {}).get("Name")
        else:
            out[k] = v
    return out

# ---------------------------------------------------------------- export
def export(org):
    data = {"capturedFrom": org, "capturedOn": dt.date.today().isoformat(), "objects": {}}
    for obj, fields in FIELDS.items():
        rows = [flat(r) for r in query(org, f"SELECT {', '.join(fields)} FROM {obj}")]
        if obj == "AD_ERP_GL_Entry__c":
            for r in rows:
                r["AD_Seed_Key__c"] = r.get("AD_Seed_Key__c") or ("GL-" + r["Id"])
                r.pop("Id", None)
        data["objects"][obj] = rows
        print(f"  {obj}: {len(rows)}")
    data["accounts"] = [clean(r) for r in query(org,
        "SELECT Name, AD_Sales_Channel__c, AD_Partner_Account__r.Name, AD_Default_Customer_PO__c "
        "FROM Account WHERE AD_Sales_Channel__c != null")]
    for a in data["accounts"]:
        a["Partner"] = (a.pop("AD_Partner_Account__r", None) or {}).get("Name")
    print(f"  accounts tagged: {len(data['accounts'])}")
    os.makedirs(os.path.dirname(SEED), exist_ok=True)
    json.dump(data, open(SEED, "w"), indent=1, default=str)
    print("Wrote", os.path.normpath(SEED))

# ---------------------------------------------------------------- load
def bulk_upsert(org, obj, rows, ext, dry):
    if not rows:
        return
    cols = sorted({k for r in rows for k in r})
    if dry:
        print(f"  [dry-run] {obj}: {len(rows)} rows, columns {cols}")
        return
    fd, path = tempfile.mkstemp(suffix=".csv")
    with os.fdopen(fd, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=cols, lineterminator="\n")
        w.writeheader()
        for r in rows:
            w.writerow({k: ("" if r.get(k) is None else r[k]) for k in cols})
    if ext:
        res = sf(["data", "upsert", "bulk", "--target-org", org, "--sobject", obj, "--file", path,
                  "--external-id", ext, "--wait", "10", "--line-ending", "LF"], check=False)
    else:
        res = sf(["data", "import", "bulk", "--target-org", org, "--sobject", obj, "--file", path,
                  "--wait", "10", "--line-ending", "LF"], check=False)
    r = res.get("result") or {}
    print(f"  {obj}: processed={r.get('processedRecords')} failed={r.get('failedRecords')} {'' if res.get('status')==0 else res.get('message','')[:200]}")

def load(org, dry, tag_billed):
    data = json.load(open(SEED))
    acct = {r["Name"]: r["Id"] for r in query(org, "SELECT Id, Name FROM Account LIMIT 50000")}
    prod = {r["Name"]: r["Id"] for r in query(org, "SELECT Id, Name FROM Product2 LIMIT 50000")}
    inv = {r["DocumentNumber"]: r["Id"] for r in query(org, "SELECT Id, DocumentNumber FROM Invoice WHERE DocumentNumber != null LIMIT 50000")}

    # 1) account tags (this is what puts accounts in the cockpit's scope)
    tags = []
    for a in data["accounts"]:
        if a["Name"] in acct:
            tags.append({"Id": acct[a["Name"]], "AD_Sales_Channel__c": a["AD_Sales_Channel__c"],
                         "AD_Partner_Account__c": acct.get(a.get("Partner") or ""),
                         "AD_Default_Customer_PO__c": a.get("AD_Default_Customer_PO__c")})
    if tag_billed:
        have = {t["Id"] for t in tags}
        for r in query(org, "SELECT BillingAccountId FROM Invoice WHERE BillingAccountId != null GROUP BY BillingAccountId"):
            if r["BillingAccountId"] not in have:
                tags.append({"Id": r["BillingAccountId"], "AD_Sales_Channel__c": "Direct"})
    print(f"Account tags: {len(tags)} of {len(data['accounts'])} captured accounts matched by name")
    bulk_upsert(org, "Account", tags, "Id", dry)

    # 2) finance series, shifted so the newest captured month lands on the current month
    months = [r["Month__c"] for r in data["objects"]["AD_Finance_Monthly__c"] if r.get("Month__c") and r.get("Scenario__c") == "Actual"]
    anchor = dt.date.fromisoformat(max(months)[:10]) if months else dt.date.fromisoformat(data["capturedOn"])
    today = dt.date.today()
    shift = (today.year - anchor.year) * 12 + (today.month - anchor.month)
    print(f"Shifting dates by {shift} month(s) (captured anchor {anchor})")
    # source id -> target id (accounts by name, invoices by document number)
    idmap = {}
    for obj, rows in data["objects"].items():
        for r in rows:
            if r.get("Account__c") and r.get("Account__r"):
                idmap[r["Account__c"]] = acct.get(r["Account__r"])
            if r.get("Invoice_Id__c") and r.get("Invoice_Number__c"):
                idmap[r["Invoice_Id__c"]] = inv.get(r["Invoice_Number__c"])
            if r.get("SF_Document_Id__c") and r.get("SF_Document_Number__c"):
                idmap[r["SF_Document_Id__c"]] = inv.get(r["SF_Document_Number__c"])
    for obj, rows in data["objects"].items():
        out = []
        for r in rows:
            r = dict(r)
            for k in list(r):
                if k in DATE_FIELDS:
                    r[k] = add_months(r[k], shift)
                elif k in ("Metric_Key__c", "Snapshot_Key__c", "AD_Seed_Key__c", "Period__c"):
                    r[k] = shift_text(r[k], shift, idmap)
            r.pop("Account__c", None); r.pop("Invoice_Id__c", None); r.pop("SF_Document_Id__c", None)
            name = r.pop("Account__r", None)
            if obj != "AD_Bank_Statement_Line__c":
                r["Account__c"] = acct.get(name) if name else None
            if obj == "AD_Finance_Monthly__c":
                r["Product__c"] = prod.get(r.pop("Product__r", None) or "")
            if obj == "AD_Finance_Snapshot__c":
                r["Invoice_Id__c"] = inv.get(r.get("Invoice_Number__c") or "")
            if obj == "AD_ERP_GL_Entry__c":
                r["SF_Document_Id__c"] = inv.get(r.get("SF_Document_Number__c") or "")
            out.append(r)
        if obj == "AD_Bank_Statement_Line__c" and not dry:
            if query(org, "SELECT COUNT(Id) n FROM AD_Bank_Statement_Line__c")[0]["n"] > 0:
                print("  AD_Bank_Statement_Line__c: rows already exist, skipped")
                continue
        bulk_upsert(org, obj, out, EXT_ID.get(obj), dry)

# ---------------------------------------------------------------- enrich
CHANNELS = ["ACH", "Wire", "Card", "Lockbox Check"]
def enrich(org, dry):
    pays = query(org, "SELECT Id, PaymentNumber FROM Payment WHERE AD_Payment_Channel__c = null LIMIT 10000")
    rows = []
    for i, p in enumerate(pays):
        ch = CHANNELS[i % len(CHANNELS)]
        r = {"Id": p["Id"], "AD_Payment_Channel__c": ch, "AD_Deposit_Ref__c": f"DEP-{1000 + i // 5}"}
        if ch == "Lockbox Check":
            r["AD_Lockbox_Batch__c"] = f"LBX-{100 + i // 8}"
        rows.append(r)
    print(f"Payments to tag: {len(rows)}")
    bulk_upsert(org, "Payment", rows, "Id", dry)
    invs = query(org, "SELECT Id, BillingAccount.AD_Default_Customer_PO__c FROM Invoice "
                      "WHERE AD_Customer_PO__c = null AND Status = 'Draft' AND BillingAccount.AD_Default_Customer_PO__c != null LIMIT 10000")
    rows = [{"Id": r["Id"], "AD_Customer_PO__c": r["BillingAccount"]["AD_Default_Customer_PO__c"]} for r in invs]
    print(f"Draft invoices to default PO: {len(rows)}")
    bulk_upsert(org, "Invoice", rows, "Id", dry)

# ---------------------------------------------------------------- recalc
def recalc(org):
    apex = """
Date t = Date.today();
for (Integer i = 11; i >= 0; i--) AD_CashFlow.captureActuals(t.toStartOfMonth().addMonths(-i));
AD_CashFlow.captureForecast(t, 6);
System.debug('snapshot rows: ' + AD_FinanceSnapshotJob.capture(t));
"""
    fd, path = tempfile.mkstemp(suffix=".apex")
    with os.fdopen(fd, "w") as f:
        f.write(apex)
    res = sf(["apex", "run", "--target-org", org, "--file", path], check=False)
    r = res.get("result") or {}
    print("recalc:", "OK" if r.get("success") else (r.get("compileProblem") or r.get("exceptionMessage") or res.get("message")))

if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    mode, org, flags = sys.argv[1], sys.argv[2], sys.argv[3:]
    dry = "--dry-run" in flags
    {"export": lambda: export(org),
     "load": lambda: load(org, dry, "--tag-billed" in flags),
     "enrich": lambda: enrich(org, dry),
     "recalc": lambda: recalc(org)}[mode]()
