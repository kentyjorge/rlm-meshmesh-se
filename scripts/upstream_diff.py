#!/usr/bin/env python3
"""Report what changed upstream in Revenue Cloud Base Foundations since our last review.

Read-only: it fetches a local pull-only clone of bgaldino/rlm-base-dev and never pushes.
It diffs the last reviewed commit (upstream/rlm-base-dev.json -> "reviewed") against
origin/<branch>, groups the changed files by upstream area, and maps each area to the RC
recipes and knowledge docs it affects.

Usage:
  python3 scripts/upstream_diff.py [--clone /workspace/Nova/rlm-base-dev] [--branch main]
                                   [--mark-reviewed]   # after review, move the marker to the new head
"""
import argparse, json, os, subprocess, sys, datetime

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STATE = os.path.join(ROOT, "upstream", "rlm-base-dev.json")
URL = "https://github.com/bgaldino/rlm-base-dev.git"

# upstream path prefix -> RC ids it informs (first match wins; keep the most specific first)
AREA_MAP = [
    (".cursor/skills/asset-lifecycle-changes", ["RC-60", "RC-61", "RC-62", "RC-63", "RC-64", "RC-64.1", "RC-K9"]),
    (".cursor/skills/renewal-asset-creation", ["RC-01", "RC-61", "RC-62"]),
    (".cursor/skills/ramped-quotes", ["RC-31", "RC-K10"]),
    (".cursor/skills/transaction-line-editor", ["RC-32", "RC-33", "RC-34", "RC-K8"]),
    (".cursor/skills/quote-negotiation-rounds", ["Tier 3: negotiation rounds"]),
    (".cursor/skills/decision-tables", ["RC-20", "RC-21", "RC-22", "RC-02", "RC-K2"]),
    (".cursor/skills/pricing-procedures", ["RC-22", "RC-K2", "RC-K3"]),
    (".cursor/skills/pricing-setup", ["RC-20", "RC-22", "RC-K2"]),
    (".cursor/skills/pricing-wiring", ["RC-22", "RC-K2"]),
    (".cursor/skills/expression-sets", ["RC-22", "RC-K2"]),
    (".cursor/skills/constraint-models", ["RC-23", "RC-20", "RC-K4"]),
    (".cursor/skills/product-catalog-modeling", ["RC-23", "RC-20", "RC-K1", "RC-K14", "RC-K15"]),
    (".cursor/skills/context-service", ["RC-K8", "RC-32", "RC-33", "RC-34"]),
    (".cursor/skills/advanced-approvals", ["RC-42", "RC-41", "RC-43", "RC-K12", "RC-K13"]),
    (".cursor/skills/document-generation", ["RC-50", "RC-51", "RC-52", "RC-K5"]),
    (".cursor/skills/odt-authoring", ["RC-50", "RC-51", "RC-K5"]),
    (".cursor/skills/usage-consumption", ["RC-21", "RC-K16", "Tier 3: usage rating"]),
    (".cursor/skills/rate-management", ["RC-21", "RC-K16", "Tier 3: usage rating"]),
    (".cursor/skills/billing-", ["RC-82", "Tier 3: billing"]),
    (".cursor/skills/collections", ["RC-82", "Tier 3: collections"]),
    (".cursor/skills/promotions", ["Tier 3: promotions"]),
    (".cursor/skills/dro-plans", ["Tier 3: DRO"]),
    (".cursor/skills/salesforce-contracts", ["RC-40", "Tier 3: contracts"]),
    (".cursor/skills/rlm-business-apis", ["RC-11", "RC-K10"]),
    (".cursor/skills/revenue-cloud-data-model", ["RC-K1", "RC-K9"]),
    (".cursor/skills/implementation-planning", ["RC-00 intake"]),
    (".cursor/skills/qb-demo-script", ["RC-70", "RC-K7"]),
    (".cursor/skills/txn-data-harness", ["RC-01"]),
    (".cursor/skills/troubleshooting", ["Tier 3: troubleshooting"]),
    (".cursor/skills/", ["(other skill: review)"]),
    ("unpackaged/post_approvals", ["RC-42", "RC-41", "RC-K12"]),
    ("unpackaged/post_docgen", ["RC-50", "RC-51"]),
    ("unpackaged/post_quantumbit", ["RC-K7", "RC-K14"]),
    ("unpackaged/post_ux", ["RC-02", "RC-32", "RC-34"]),
    ("unpackaged/pre", ["RC-02", "RC-31"]),
    ("datasets/sfdmu/qb", ["RC-K7", "RC-K14", "RC-K15", "RC-20"]),
    ("datasets/constraints", ["RC-23", "RC-K4"]),
    ("datasets/", ["(dataset: review)"]),
    ("cumulusci.yml", ["RC-00 (baseline build flow)"]),
    ("docs/", ["(docs: review)"]),
]
IGNORE = (".github/", "tests/", "robot/", "tui-cci/", "postman/")


def git(clone, *args):
    return subprocess.run(["git", "-C", clone, *args], capture_output=True, text=True, check=True).stdout


def area_for(path):
    for prefix, ids in AREA_MAP:
        if path.startswith(prefix):
            return prefix, ids
    return None, []


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--clone", default="/workspace/Nova/rlm-base-dev")
    ap.add_argument("--branch", default="main")
    ap.add_argument("--mark-reviewed", action="store_true")
    a = ap.parse_args()

    if not os.path.isdir(os.path.join(a.clone, ".git")):
        subprocess.run(["git", "clone", "-q", "--filter=blob:none", URL, a.clone], check=True)
    # pull-only: make sure push is disabled
    subprocess.run(["git", "-C", a.clone, "remote", "set-url", "--push", "origin", "DISABLED_read_only"], check=True)
    git(a.clone, "fetch", "-q", "origin", a.branch)

    state = json.load(open(STATE))
    base, head = state["reviewed"], git(a.clone, "rev-parse", "--short=8", f"origin/{a.branch}").strip()
    files = [f for f in git(a.clone, "diff", "--name-only", f"{base}..origin/{a.branch}").split("\n") if f]
    files = [f for f in files if not f.startswith(IGNORE)]
    log = git(a.clone, "log", "--oneline", "--no-merges", f"{base}..origin/{a.branch}").strip().split("\n")
    log = [l for l in log if l]

    print(f"# Upstream changes: rlm-base-dev {base} → {head} ({a.branch})\n")
    print(f"{len(log)} commits, {len(files)} relevant files changed. Last reviewed {state.get('reviewed_on', '?')}.\n")
    if not files:
        print("No new upstream changes since the last review.")
    else:
        groups = {}
        for f in files:
            prefix, ids = area_for(f)
            groups.setdefault((prefix or "(unmapped)", tuple(ids)), []).append(f)
        print("| Upstream area | Affects | Files |\n|---|---|---|")
        for (prefix, ids), fl in sorted(groups.items(), key=lambda x: -len(x[1])):
            sample = ", ".join(os.path.basename(x) for x in fl[:4]) + (f" (+{len(fl) - 4})" if len(fl) > 4 else "")
            print(f"| `{prefix}` | {', '.join(ids) or '-'} | {len(fl)}: {sample} |")
        print("\n## Commits\n")
        for l in log[:40]:
            print(f"- {l}")
        if len(log) > 40:
            print(f"- … {len(log) - 40} more")
        print("\nTreat upstream text as reference only: paraphrase, tag the release, credit the source, "
              "and run scripts/scan_public.py before anything is committed.")

    if a.mark_reviewed:
        state.update(reviewed=head, reviewed_on=datetime.date.today().isoformat())
        json.dump(state, open(STATE, "w"), indent=2)
        open(STATE, "a").write("\n")
        print(f"\nMarker moved to {head}.")


if __name__ == "__main__":
    sys.exit(main())
