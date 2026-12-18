# Deploys Revenue Reporting to a Salesforce org in dependency order.
# Usage: bash scripts/deploy.sh <org-alias> [--validate]
set -euo pipefail
ORG="${1:?Usage: bash scripts/deploy.sh <org-alias> [--validate]}"
MODE="${2:-}"
cd "$(dirname "$0")/.."

TESTS=(--tests RRV_RevenueMovementServiceTest --tests RRV_RevenueInsightsControllerTest --tests UsageRevenueDashboardControllerTest)
DASH=force-app/main/default/dashboards/Revenue_Insights_Dashboards/Revenue_Insights.dashboard-meta.xml

USERNAME=$(sf org display --target-org "$ORG" --json | python3 -c 'import json,sys;print(json.load(sys.stdin)["result"]["username"])')
echo "Target org user: $USERNAME (used as dashboard running user)"
cp "$DASH" "$DASH.bak"
trap 'mv "$DASH.bak" "$DASH"' EXIT
sed -i.tmp "s#REPLACE_WITH_RUNNING_USER@example.com#${USERNAME}#" "$DASH" && rm -f "$DASH.tmp"

if [[ "$MODE" == "--validate" ]]; then
  echo "==> Validating full package (no changes made)"
  sf project deploy validate --target-org "$ORG" --source-dir force-app --test-level RunSpecifiedTests "${TESTS[@]}" --wait 60
  exit 0
fi

step() { echo; echo "==> $1"; shift; sf project deploy start --target-org "$ORG" --wait 30 "$@"; }
D=force-app/main/default
step "1/8 Custom fields"            --source-dir $D/objects
step "2/8 Report types"             --source-dir $D/reportTypes
step "3/8 Apex (with tests)"        --source-dir $D/classes --test-level RunSpecifiedTests "${TESTS[@]}"
step "4/8 Lightning components"     --source-dir $D/lwc
step "5/8 ARR flows + quick action" --source-dir $D/flows --source-dir $D/quickActions
step "6/8 Pages, tabs, app, access" --source-dir $D/flexipages --source-dir $D/tabs --source-dir $D/applications --source-dir $D/permissionsets
step "7/8 Report folder + reports"  --source-dir $D/reports
step "8/8 Dashboard folder + dashboard" --source-dir $D/dashboards

echo; echo "==> Post-deploy"
sf org assign permset --target-org "$ORG" --name RRV_Revenue_Insights || true
sf apex run --target-org "$ORG" --file scripts/apex/schedule.apex
sf apex run --target-org "$ORG" --file scripts/apex/recalculate.apex
echo; echo "Done. Open the 'Revenue Reporting' app. Refresh the Revenue Insights dashboard once the batch finishes."
