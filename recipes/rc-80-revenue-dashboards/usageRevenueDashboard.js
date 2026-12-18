import { LightningElement, api, wire } from 'lwc';
import getAccountOptions from '@salesforce/apex/UsageRevenueDashboardController.getAccountOptions';
import getUsageRows from '@salesforce/apex/UsageRevenueDashboardController.getUsageRows';
import getMrrSummary from '@salesforce/apex/UsageRevenueDashboardController.getMrrSummary';
import getMrrTrend from '@salesforce/apex/UsageRevenueDashboardController.getMrrTrend';

const MONTH_NAMES = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

const COLUMNS = [
    { label: 'Account', fieldName: 'accountName', sortable: true },
    { label: 'Resource', fieldName: 'resource', sortable: true },
    { label: 'Month', fieldName: 'monthLabel', sortable: true },
    { label: 'Unit', fieldName: 'uom' },
    { label: 'Available', fieldName: 'included', type: 'number', sortable: true, cellAttributes: { alignment: 'right' } },
    { label: 'Consumed', fieldName: 'consumed', type: 'number', sortable: true, cellAttributes: { alignment: 'right' } },
    {
        label: 'Overage', fieldName: 'overage', type: 'number', sortable: true,
        cellAttributes: { alignment: 'right', class: { fieldName: 'overageClass' } }
    },
    {
        label: 'Utilization', fieldName: 'utilization', type: 'percent', sortable: true,
        typeAttributes: { maximumFractionDigits: 0 },
        cellAttributes: { alignment: 'right', class: { fieldName: 'overageClass' } }
    },
    { label: 'Status', fieldName: 'statusLabel', sortable: true, cellAttributes: { class: { fieldName: 'overageClass' } } }
];

function monthLabel(key) {
    if (!key) return '';
    const [y, m] = key.split('-');
    return `${MONTH_NAMES[parseInt(m, 10) - 1]} ${y}`;
}

function pct(value, max) {
    if (!max || max <= 0 || !value) return 0;
    return Math.max(0, Math.min(100, (value / max) * 100));
}

function fmt(n) {
    if (n === null || n === undefined) return '0';
    return Number(n).toLocaleString(undefined, { maximumFractionDigits: 2 });
}

export default class UsageRevenueDashboard extends LightningElement {
    @api defaultMonths = 6;

    accountId = '';
    months;
    monthsNum = 6;
    selectedResource;
    columns = COLUMNS;
    sortedBy = 'accountName';
    sortDirection = 'asc';

    accountOptions = [{ label: 'All accounts', value: '' }];
    usageRows = [];
    mrrSummary;
    mrrTrend = [];

    usageLoaded = false;
    mrrLoaded = false;
    trendLoaded = false;
    error;

    connectedCallback() {
        this.monthsNum = parseInt(this.defaultMonths, 10) || 6;
        this.months = String(this.monthsNum);
    }

    get monthOptions() {
        return [
            { label: 'Last 3 months', value: '3' },
            { label: 'Last 6 months', value: '6' },
            { label: 'Last 12 months', value: '12' }
        ];
    }

    // ---------- Wires ----------

    @wire(getAccountOptions)
    wiredAccounts({ data, error }) {
        if (data) this.accountOptions = data;
        else if (error) this.error = this.reduceError(error);
    }

    @wire(getUsageRows, { accountId: '$accountId', months: '$monthsNum' })
    wiredUsage({ data, error }) {
        if (data) {
            this.usageRows = data.map((r) => ({
                ...r,
                monthLabel: monthLabel(r.month),
                overageClass: r.overLimit ? 'slds-text-color_error' : '',
                statusLabel: r.included > 0 ? (r.overLimit ? 'Over allowance' : 'Within allowance') : (r.consumed > 0 ? 'No allowance' : 'No usage')
            }));
            const resources = this.resourceNames;
            if (!this.selectedResource || !resources.includes(this.selectedResource)) {
                this.selectedResource = this.pickDefaultResource();
            }
            this.usageLoaded = true;
            this.error = undefined;
        } else if (error) {
            this.error = this.reduceError(error);
            this.usageLoaded = true;
        }
    }

    @wire(getMrrSummary, { accountId: '$accountId' })
    wiredMrr({ data, error }) {
        if (data) {
            this.mrrSummary = data;
            this.mrrLoaded = true;
        } else if (error) {
            this.error = this.reduceError(error);
            this.mrrLoaded = true;
        }
    }

    @wire(getMrrTrend, { accountId: '$accountId', months: '$monthsNum' })
    wiredTrend({ data, error }) {
        if (data) {
            this.mrrTrend = data;
            this.trendLoaded = true;
        } else if (error) {
            this.error = this.reduceError(error);
            this.trendLoaded = true;
        }
    }

    // ---------- Handlers ----------

    handleAccountChange(event) {
        this.accountId = event.detail.value;
    }

    handleMonthsChange(event) {
        this.months = event.detail.value;
        this.monthsNum = parseInt(this.months, 10) || 6;
    }

    handleResourceChange(event) {
        this.selectedResource = event.detail.value;
    }

    handleSort(event) {
        this.sortedBy = event.detail.fieldName;
        this.sortDirection = event.detail.sortDirection;
    }

    // ---------- State ----------

    get isLoading() {
        return !(this.usageLoaded && this.mrrLoaded && this.trendLoaded);
    }

    get hasUsage() {
        return this.usageRows.length > 0;
    }

    // ---------- KPIs ----------

    get totalMrr() {
        return this.mrrSummary ? this.mrrSummary.totalMrr : 0;
    }

    get arr() {
        return this.mrrSummary ? this.mrrSummary.arr : 0;
    }

    get activeSubscriptions() {
        return this.mrrSummary ? this.mrrSummary.activeSubscriptions : 0;
    }

    get currentMonthKey() {
        const d = new Date();
        return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`;
    }

    // Latest month that has closed; falls back to the latest month with data.
    get kpiMonthKey() {
        const months = [...new Set(this.usageRows.map((r) => r.month))].sort();
        const closed = months.filter((m) => m < this.currentMonthKey);
        if (closed.length) return closed[closed.length - 1];
        return months.length ? months[months.length - 1] : null;
    }

    get kpiMonthLabel() {
        return this.kpiMonthKey ? monthLabel(this.kpiMonthKey) : '—';
    }

    get kpiUtilization() {
        const rows = this.usageRows.filter((r) => r.month === this.kpiMonthKey && r.included > 0);
        const included = rows.reduce((s, r) => s + r.included, 0);
        const consumed = rows.reduce((s, r) => s + r.consumed, 0);
        return included > 0 ? consumed / included : null;
    }

    get kpiUtilizationDisplay() {
        return this.kpiUtilization === null ? 'n/a' : `${Math.round(this.kpiUtilization * 100)}%`;
    }

    get kpiUtilizationClass() {
        return this.kpiUtilization !== null && this.kpiUtilization > 1 ? 'kpi-value kpi-value_alert' : 'kpi-value';
    }

    get kpiOverLimitCount() {
        return this.usageRows.filter((r) => r.month === this.kpiMonthKey && r.overLimit).length;
    }

    // ---------- Usage vs available chart ----------

    get resourceNames() {
        return [...new Set(this.usageRows.map((r) => r.resource))].sort();
    }

    get resourceOptions() {
        return this.resourceNames.map((r) => ({ label: r, value: r }));
    }

    pickDefaultResource() {
        const totals = {};
        this.usageRows.forEach((r) => {
            totals[r.resource] = (totals[r.resource] || 0) + (r.included > 0 ? 1e12 : 0) + r.consumed;
        });
        const sorted = Object.keys(totals).sort((a, b) => totals[b] - totals[a]);
        return sorted.length ? sorted[0] : undefined;
    }

    get selectedUom() {
        const row = this.usageRows.find((r) => r.resource === this.selectedResource);
        return row ? row.uom : '';
    }

    get usageChart() {
        const byMonth = {};
        this.usageRows
            .filter((r) => r.resource === this.selectedResource)
            .forEach((r) => {
                const m = byMonth[r.month] || { month: r.month, included: 0, consumed: 0, overage: 0 };
                m.included += r.included;
                m.consumed += r.consumed;
                m.overage += r.overage;
                byMonth[r.month] = m;
            });
        const months = Object.values(byMonth).sort((a, b) => (a.month < b.month ? -1 : 1));
        const max = months.reduce((mx, m) => Math.max(mx, m.included, m.consumed), 0);
        return months.map((m) => {
            const within = Math.min(m.consumed, m.included);
            const over = Math.max(m.consumed - m.included, 0);
            return {
                key: m.month,
                label: monthLabel(m.month),
                includedText: fmt(m.included),
                consumedText: fmt(m.consumed),
                overText: over > 0 ? `${fmt(over)} over` : '',
                includedStyle: `width:${pct(m.included, max)}%`,
                withinStyle: `width:${pct(within, max)}%`,
                overStyle: `width:${pct(over, max)}%`,
                hasOver: over > 0
            };
        });
    }

    get hasUsageChart() {
        return this.usageChart.length > 0;
    }

    // ---------- MRR charts ----------

    get trendBars() {
        const max = this.mrrTrend.reduce((mx, p) => Math.max(mx, p.mrr), 0);
        return this.mrrTrend.map((p) => ({
            key: p.month,
            label: monthLabel(p.month),
            value: p.mrr,
            style: `height:${Math.max(pct(p.mrr, max), p.mrr > 0 ? 2 : 0)}%`
        }));
    }

    get hasTrend() {
        return this.mrrTrend.some((p) => p.mrr > 0);
    }

    get mrrByAccount() {
        const rows = this.mrrSummary ? this.mrrSummary.byAccount.filter((r) => r.mrr > 0) : [];
        const max = rows.reduce((mx, r) => Math.max(mx, r.mrr), 0);
        return rows.map((r) => ({
            key: r.accountId,
            name: r.accountName,
            mrr: r.mrr,
            subscriptions: r.subscriptions,
            style: `width:${pct(r.mrr, max)}%`
        }));
    }

    get hasMrrByAccount() {
        return this.mrrByAccount.length > 0;
    }

    // ---------- Table ----------

    get sortedRows() {
        const field = this.sortedBy === 'monthLabel' ? 'month' : this.sortedBy;
        const dir = this.sortDirection === 'asc' ? 1 : -1;
        return [...this.usageRows].sort((a, b) => {
            const x = a[field] === null || a[field] === undefined ? '' : a[field];
            const y = b[field] === null || b[field] === undefined ? '' : b[field];
            if (x === y) return 0;
            return x > y ? dir : -dir;
        });
    }

    // ---------- Utils ----------

    reduceError(error) {
        if (Array.isArray(error?.body)) return error.body.map((e) => e.message).join(', ');
        return error?.body?.message || error?.message || 'Unknown error';
    }
}