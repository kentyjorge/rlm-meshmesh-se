# RC-82 Billing & Finance Cockpit: deploy in dependency order.
# Usage: bash scripts/deploy.sh <org-alias> [--validate] [--approver user@x.com] [--running-user user@x.com]
set -euo pipefail
ORG="${1:?org alias required}"; shift || true
VALIDATE=0; APPROVER=""; RUNNER=""
while [ $# -gt 0 ]; do case "$1" in
  --validate) VALIDATE=1;; --approver) APPROVER="$2"; shift;; --running-user) RUNNER="$2"; shift;; esac; shift; done
ME=$(sf org display --target-org "$ORG" --json | python3 -c "import json,sys;print(json.load(sys.stdin)['result']['username'])")
APPROVER="${APPROVER:-$ME}"; RUNNER="${RUNNER:-$ME}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; WORK="$(mktemp -d)"
cp -R "$ROOT/force-app" "$ROOT/sfdx-project.json" "$WORK/"
D="$WORK/force-app/main/default"
sed -i.bak "s#REPLACE_WITH_RUNNING_USER@example.com#$RUNNER#g" "$D"/dashboards/*/*.xml
sed -i.bak "s#REPLACE_WITH_APPROVER@example.com#$APPROVER#g" "$D"/approvalProcesses/*.xml
find "$D" -name "*.bak" -delete
cd "$WORK"
TESTS="AD_FinanceCockpitControllerTest AD_InvoiceAnalyticsTest AD_RevenueMetricsTest AD_CashFlowTest AD_CashApplicationControllerTest AD_InvoiceControlsControllerTest AD_InvoiceJournalsControllerTest"
T=""; for t in $TESTS; do T="$T --tests $t"; done

if [ "$VALIDATE" = 1 ]; then
  echo ">> Check-only validation of the full bundle (runs 7 test classes, changes nothing)"
  sf project deploy validate --target-org "$ORG" --source-dir force-app --test-level RunSpecifiedTests $T --wait 60
  exit 0
fi

step(){ echo ">> $1"; shift; sf project deploy start --target-org "$ORG" "$@" --wait 60; }
step "1/7 Objects and fields"            --source-dir "$D/objects"
step "2/7 Report types"                  --source-dir "$D/reportTypes"
step "3/7 Apex (with tests)"             --source-dir "$D/classes" --test-level RunSpecifiedTests $T
step "4/7 Lightning components"          --source-dir "$D/lwc"
step "5/7 Flows, approvals, tabs, pages, permission sets" \
     --source-dir "$D/flows" --source-dir "$D/approvalProcesses" --source-dir "$D/tabs" \
     --source-dir "$D/flexipages" --source-dir "$D/permissionsets"
step "6/7 Report folders and reports"    --source-dir "$D/reports"
step "7/7 Dashboard folders and dashboards" --source-dir "$D/dashboards"

for p in AD_Finance_Analytics AD_Cash_Application AD_Billing_Approvals; do
  sf org assign permset --name "$p" --target-org "$ORG" >/dev/null 2>&1 || true
done
cat > "$WORK/sched.apex" <<'AP'
if ([SELECT COUNT() FROM CronTrigger WHERE CronJobDetail.Name = 'AD Finance Snapshot (monthly)'] == 0) {
    System.schedule('AD Finance Snapshot (monthly)', '0 0 2 1 * ?', new AD_FinanceSnapshotJob());
}
AP
sf apex run --target-org "$ORG" --file "$WORK/sched.apex" >/dev/null && echo ">> Monthly snapshot job scheduled"
echo "Done. Next: python3 scripts/seed_billing.py load $ORG   (recipe Step 5)"
