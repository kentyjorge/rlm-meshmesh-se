import { LightningElement, api, wire } from 'lwc';
import { gql, graphql, refreshGraphQL } from 'lightning/uiGraphQLApi';
import { n, fmtShort } from 'c/rrvArrUtils';

const ALL = '__all__';
const MONEY = [
    'RRV_Total_ARR__c', 'RRV_Starting_ARR__c', 'RRV_New_ARR__c', 'RRV_Upsell_Amount__c',
    'RRV_Renewed_ARR__c', 'RRV_Uplift_ARR__c', 'RRV_Churn_Amount__c', 'RRV_Net_New_ARR__c', 'RRV_Total_Contract_Value__c',
    'RRV_Year1_ARR__c', 'RRV_Year2_ARR__c', 'RRV_Year3_ARR__c', 'RRV_Services_Subtotal__c',
    'RRV_NonRecurring_Rev__c'
];

function decode(s) {
    if (!s) return s;
    return s.replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>')
        .replace(/&quot;/g, '"').replace(/&#39;/g, "'");
}

function sumRows(rows) {
    const t = {};
    MONEY.forEach((f) => { t[f] = 0; });
    rows.forEach((r) => MONEY.forEach((f) => { t[f] += n(r[f]); }));
    return t;
}

const QUERY = gql`
    query rrvArrPortfolio($after: String) {
        uiapi {
            query {
                Opportunity(first: 2000, after: $after, where: { RRV_ARR_Source_Quote__c: { ne: null } }) {
                    edges {
                        node {
                            Id
                            Name { value }
                            StageName { value }
                            IsClosed { value }
                            IsWon { value }
                            AccountId { value }
                            Account { Name { value } Industry { value } }
                            RRV_Total_ARR__c { value }
                            RRV_Starting_ARR__c { value }
                            RRV_New_ARR__c { value }
                            RRV_Upsell_Amount__c { value }
                            RRV_Renewed_ARR__c { value }
                            RRV_Uplift_ARR__c { value }
                            RRV_Churn_Amount__c { value }
                            RRV_Net_New_ARR__c { value }
                            RRV_Total_Contract_Value__c { value }
                            RRV_Year1_ARR__c { value }
                            RRV_Year2_ARR__c { value }
                            RRV_Year3_ARR__c { value }
                            RRV_Services_Subtotal__c { value }
                            RRV_NonRecurring_Rev__c { value }
                        }
                    }
                    pageInfo { hasNextPage endCursor }
                }
            }
        }
    }
`;

const COLUMNS = [
    { label: 'Account', fieldName: 'accountUrl', type: 'url', sortable: true,
        typeAttributes: { label: { fieldName: 'accountName' }, target: '_self' } },
    { label: 'Industry', fieldName: 'industry', sortable: true },
    { label: 'Opps', fieldName: 'opps', type: 'number', sortable: true, initialWidth: 80 },
    { label: 'Total ACV', fieldName: 'totalArr', type: 'currency', sortable: true, typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Net New ACV', fieldName: 'netNew', type: 'currency', sortable: true, typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'New', fieldName: 'newArr', type: 'currency', sortable: true, typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Upsell', fieldName: 'upsell', type: 'currency', sortable: true, typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Uplift', fieldName: 'uplift', type: 'currency', sortable: true, typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Churn', fieldName: 'churn', type: 'currency', sortable: true, typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'TCV', fieldName: 'tcv', type: 'currency', sortable: true, typeAttributes: { maximumFractionDigits: 0 } },
    { type: 'button-icon', initialWidth: 50,
        typeAttributes: { iconName: 'utility:filterList', name: 'focus', title: 'Show only this account', alternativeText: 'Filter to account', variant: 'bare' } }
];

export default class RrvArrPortfolio extends LightningElement {
    @api recordId;
    @api objectApiName;

    rows = [];
    error;
    isLoading = true;
    after = null;
    pagesLoaded = 0;
    wiredResult;

    industry = ALL;
    accountId = ALL;
    stage = 'all';

    columns = COLUMNS;
    sortedBy = 'totalArr';
    sortedDirection = 'desc';

    stageOptions = [
        { label: 'All', value: 'all' },
        { label: 'Open pipeline', value: 'open' },
        { label: 'Closed Won', value: 'won' }
    ];

    connectedCallback() {
        if (this.recordId && (this.objectApiName === 'Account' || String(this.recordId).startsWith('001'))) {
            this.accountId = this.recordId;
        }
    }

    get variables() {
        return { after: this.after };
    }

    @wire(graphql, { query: QUERY, variables: '$variables' })
    wiredOpps(result) {
        this.wiredResult = result;
        const { data, errors } = result;
        if (errors) {
            this.error = errors.map((e) => e.message).join('; ');
            this.isLoading = false;
            return;
        }
        if (!data) return;
        const conn = data.uiapi.query.Opportunity;
        const page = conn.edges.map(({ node }) => {
            const r = {
                id: node.Id,
                name: node.Name.value,
                stage: node.StageName.value,
                isClosed: node.IsClosed.value,
                isWon: node.IsWon.value,
                accountId: node.AccountId.value,
                accountName: node.Account ? decode(node.Account.Name.value) : '(No account)',
                industry: node.Account && node.Account.Industry.value ? decode(node.Account.Industry.value) : '(None)'
            };
            MONEY.forEach((f) => { r[f] = node[f] ? node[f].value : null; });
            return r;
        });
        this.rows = this.after ? [...this.rows, ...page] : page;
        this.pagesLoaded += 1;
        this.error = undefined;
        if (conn.pageInfo.hasNextPage && this.pagesLoaded < 10) {
            this.after = conn.pageInfo.endCursor;
        } else {
            this.isLoading = false;
        }
    }

    // ---------- filters ----------
    get industryOptions() {
        const set = new Set(this.rows.map((r) => r.industry));
        return [{ label: 'All industries', value: ALL }, ...[...set].sort().map((i) => ({ label: i, value: i }))];
    }

    get accountOptions() {
        const map = new Map();
        this.rows
            .filter((r) => this.industry === ALL || r.industry === this.industry)
            .forEach((r) => { if (r.accountId) map.set(r.accountId, r.accountName); });
        const opts = [...map.entries()].sort((a, b) => a[1].localeCompare(b[1])).map(([v, l]) => ({ label: l, value: v }));
        return [{ label: 'All accounts', value: ALL }, ...opts];
    }

    get filtered() {
        return this.rows.filter((r) =>
            (this.industry === ALL || r.industry === this.industry) &&
            (this.accountId === ALL || r.accountId === this.accountId) &&
            (this.stage === 'all' || (this.stage === 'open' && !r.isClosed) || (this.stage === 'won' && r.isWon)));
    }

    handleIndustry(e) {
        this.industry = e.detail.value;
        if (this.accountId !== ALL && !this.rows.some((r) => r.accountId === this.accountId && (this.industry === ALL || r.industry === this.industry))) {
            this.accountId = ALL;
        }
    }

    handleAccount(e) {
        this.accountId = e.detail.value;
        if (this.accountId !== ALL && this.industry !== ALL && !this.rows.some((r) => r.accountId === this.accountId && r.industry === this.industry)) {
            this.industry = ALL;
        }
    }

    handleStage(e) {
        this.stage = e.detail.value;
    }

    get hasFilters() {
        return this.industry !== ALL || this.accountId !== ALL || this.stage !== 'all';
    }

    handleReset() {
        this.industry = ALL;
        this.accountId = ALL;
        this.stage = 'all';
    }

    handleRefresh() {
        this.isLoading = true;
        this.after = null;
        this.pagesLoaded = 0;
        const child = this.template.querySelector('c-rrv-renewal-forecast');
        Promise.all([refreshGraphQL(this.wiredResult), child ? child.refresh() : null])
            .finally(() => { this.isLoading = false; });
    }

    // ---------- aggregates ----------
    get totals() {
        return sumRows(this.filtered);
    }

    get hasData() {
        return this.filtered.length > 0;
    }

    get oppCount() {
        return this.filtered.length;
    }

    get accountCount() {
        return new Set(this.filtered.map((r) => r.accountId)).size;
    }

    get kpis() {
        const t = this.totals;
        return [
            { key: 'arr', label: 'Total ACV', value: t.RRV_Total_ARR__c, cls: 'kpi kpi-primary', money: true },
            { key: 'net', label: 'Net New ACV', value: t.RRV_Net_New_ARR__c, cls: 'kpi kpi-accent', money: true },
            { key: 'tcv', label: 'Total Contract Value', value: t.RRV_Total_Contract_Value__c, cls: 'kpi', money: true },
            { key: 'opps', label: 'Opportunities', value: this.oppCount, cls: 'kpi', money: false },
            { key: 'accts', label: 'Accounts', value: this.accountCount, cls: 'kpi', money: false }
        ];
    }

    get minis() {
        const t = this.totals;
        return [
            { key: 'new', label: 'New ACV', value: t.RRV_New_ARR__c, cls: 'mini mini-new' },
            { key: 'up', label: 'Upsell ACV', value: t.RRV_Upsell_Amount__c, cls: 'mini mini-upsell' },
            { key: 'ren', label: 'Renewed ACV', value: t.RRV_Renewed_ARR__c, cls: 'mini mini-renewed' },
            { key: 'upl', label: 'Uplift ACV', value: t.RRV_Uplift_ARR__c, cls: 'mini mini-uplift' },
            { key: 'churn', label: 'Churn ACV', value: -t.RRV_Churn_Amount__c, cls: 'mini mini-churn' },
            { key: 'svc', label: 'Services', value: t.RRV_Services_Subtotal__c, cls: 'mini mini-services' },
            { key: 'one', label: 'One-Time Revenue', value: t.RRV_NonRecurring_Rev__c, cls: 'mini mini-onetime' }
        ];
    }

    get mix() {
        const t = this.totals;
        const recurring = t.RRV_Total_Contract_Value__c;
        const services = t.RRV_Services_Subtotal__c;
        const other = Math.max(0, t.RRV_NonRecurring_Rev__c - services);
        const total = recurring + services + other || 1;
        return [
            { key: 'rec', label: 'Recurring (TCV)', value: recurring, cls: 'seg seg-rec', swatch: 'swatch seg-rec' },
            { key: 'svc', label: 'Services', value: services, cls: 'seg seg-svc', swatch: 'swatch seg-svc' },
            { key: 'oth', label: 'Other one-time', value: other, cls: 'seg seg-oth', swatch: 'swatch seg-oth' }
        ].filter((s) => s.value > 0).map((s) => {
            const pct = (100 * s.value) / total;
            return { ...s, style: `width:${pct}%`, pctText: `${pct.toFixed(0)}%`, valueText: fmtShort(s.value) };
        });
    }

    get mixTotalText() {
        return fmtShort(this.mix.reduce((a, s) => a + s.value, 0));
    }

    // ---------- accounts table ----------
    get accountRows() {
        const map = new Map();
        this.filtered.forEach((r) => {
            const k = r.accountId || 'none';
            if (!map.has(k)) {
                map.set(k, { id: k, accountId: r.accountId, accountName: r.accountName, accountUrl: r.accountId ? `/${r.accountId}` : null,
                    industry: r.industry, opps: 0, totalArr: 0, netNew: 0, newArr: 0, upsell: 0, uplift: 0, churn: 0, tcv: 0 });
            }
            const a = map.get(k);
            a.opps += 1;
            a.totalArr += n(r.RRV_Total_ARR__c);
            a.netNew += n(r.RRV_Net_New_ARR__c);
            a.newArr += n(r.RRV_New_ARR__c);
            a.upsell += n(r.RRV_Upsell_Amount__c);
            a.uplift += n(r.RRV_Uplift_ARR__c);
            a.churn += n(r.RRV_Churn_Amount__c);
            a.tcv += n(r.RRV_Total_Contract_Value__c);
        });
        const list = [...map.values()];
        const f = this.sortedBy === 'accountUrl' ? 'accountName' : this.sortedBy;
        const dir = this.sortedDirection === 'asc' ? 1 : -1;
        return list.sort((x, y) => {
            const a = x[f];
            const b = y[f];
            if (typeof a === 'string' || typeof b === 'string') return dir * String(a || '').localeCompare(String(b || ''));
            return dir * ((a || 0) - (b || 0));
        });
    }

    handleSort(e) {
        this.sortedBy = e.detail.fieldName;
        this.sortedDirection = e.detail.sortDirection;
    }

    handleRowAction(e) {
        if (e.detail.action.name === 'focus' && e.detail.row.accountId) {
            this.accountId = e.detail.row.accountId;
            this.industry = ALL;
        }
    }

    get accountFilter() {
        return this.accountId === ALL ? null : this.accountId;
    }

    get industryFilter() {
        return this.industry === ALL ? null : this.industry;
    }

    get stageLabel() {
        return this.stageOptions.find((o) => o.value === this.stage).label;
    }
}