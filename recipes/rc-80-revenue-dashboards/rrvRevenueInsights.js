import { LightningElement, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getSummary from '@salesforce/apex/RRV_RevenueInsightsController.getSummary';
import getForecast from '@salesforce/apex/RRV_RevenueInsightsController.getForecast';
import getQuotes from '@salesforce/apex/RRV_RevenueInsightsController.getQuotes';
import getYearByYear from '@salesforce/apex/RRV_RevenueInsightsController.getYearByYear';
import refresh from '@salesforce/apex/RRV_RevenueInsightsController.refresh';
import jobStatus from '@salesforce/apex/RRV_RevenueInsightsController.jobStatus';

const CUR = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD', maximumFractionDigits: 0 });
const CMP = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD', notation: 'compact', maximumFractionDigits: 1 });
const fmt = (v) => CUR.format(Number(v || 0));
const fmtC = (v) => CMP.format(Number(v || 0));
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

const DEAL_COLS = [
    { label: 'Deal', fieldName: 'oppUrl', type: 'url', typeAttributes: { label: { fieldName: 'oppName' }, target: '_self' }, initialWidth: 260 },
    { label: 'Account', fieldName: 'accountName' },
    { label: 'Opp Type', fieldName: 'oppType', initialWidth: 130 },
    { label: 'Main Motion', fieldName: 'primaryMotion', initialWidth: 150 },
    { label: 'New Logo', fieldName: 'newLogo', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Upsell (incl. ramp)', fieldName: 'upsell', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Downsell', fieldName: 'downsell', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Renewal Delta', fieldName: 'renewalDelta', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Churn', fieldName: 'churn', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Net ARR Change', fieldName: 'net', type: 'currency', typeAttributes: { maximumFractionDigits: 0 }, cellAttributes: { class: { fieldName: 'netClass' } } }
];

const LINE_COLS = [
    { label: 'Product', fieldName: 'product', initialWidth: 230 },
    { label: 'Year', fieldName: 'year', type: 'number', initialWidth: 70 },
    { label: 'Motion', fieldName: 'motion', initialWidth: 110 },
    { label: 'Months', fieldName: 'months', type: 'number', initialWidth: 80 },
    { label: 'Partial Year', fieldName: 'partialLabel', initialWidth: 110 },
    { label: 'List Annual', fieldName: 'listAnnual', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Discount Impact', fieldName: 'discount', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Net Annualized ACV (Commissionable)', fieldName: 'netAnnual', type: 'currency', typeAttributes: { maximumFractionDigits: 0 }, initialWidth: 200 },
    { label: 'Prorated Booked', fieldName: 'prorated', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } }
];

const FC_COLS = [
    { label: 'Close Quarter', fieldName: 'quarter', initialWidth: 120 },
    { label: 'Stage', fieldName: 'stage', initialWidth: 150 },
    { label: '# Opps', fieldName: 'count', type: 'number', initialWidth: 80 },
    { label: 'Net New ARR', fieldName: 'netNew', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'New ARR', fieldName: 'newArr', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Uplift ARR', fieldName: 'uplift', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Renewed ARR', fieldName: 'renewed', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Year 1 ARR', fieldName: 'y1', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Year 2 ARR', fieldName: 'y2', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Year 3 ARR', fieldName: 'y3', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } },
    { label: 'Weighted Amount', fieldName: 'expected', type: 'currency', typeAttributes: { maximumFractionDigits: 0 } }
];

export default class RrvRevenueInsights extends LightningElement {
    period = 'ALL';
    accountId = null;
    summary;
    forecast = [];
    quotes = [];
    quoteId;
    lines = [];
    error;
    refreshing = false;
    dealCols = DEAL_COLS;
    lineCols = LINE_COLS;
    fcCols = FC_COLS;
    _sumWire; _fcWire; _qWire;

    periods = [
        { label: 'All', value: 'ALL' }, { label: 'This FY', value: 'THIS_FY' },
        { label: 'Last FY', value: 'LAST_FY' }, { label: 'Next FY', value: 'NEXT_FY' }, { label: 'Last 12 Mo', value: 'LAST_12' }
    ];

    @wire(getSummary, { period: '$period', accountId: '$accountId' })
    wiredSummary(res) {
        this._sumWire = res;
        if (res.data) { this.summary = res.data; this.error = undefined; }
        else if (res.error) { this.error = this.msg(res.error); }
    }

    @wire(getForecast, { accountId: '$accountId' })
    wiredForecast(res) {
        this._fcWire = res;
        if (res.data) this.forecast = res.data.map((r, i) => ({ ...r, key: 'f' + i }));
    }

    @wire(getQuotes, { accountId: '$accountId' })
    wiredQuotes(res) {
        this._qWire = res;
        if (res.data) {
            this.quotes = res.data;
            if (!this.quoteId && res.data.length) {
                // default to a multi-year quote if one exists
                const multi = res.data.find((q) => (q.RLM_TermMonths__c || 0) > 12) || res.data[0];
                this.selectQuote(multi.Id);
            }
        }
    }

    msg(e) { return (e && e.body && e.body.message) || 'Unexpected error'; }

    // ---------- header ----------
    get periodButtons() {
        return this.periods.map((p) => ({ ...p, variant: p.value === this.period ? 'brand' : 'neutral' }));
    }
    handlePeriod(e) { this.period = e.target.dataset.value; }
    handleAccount(e) { this.accountId = e.detail.recordId || null; this.quoteId = undefined; this.lines = []; }
    get lastRunText() {
        const d = this.summary && this.summary.lastRun;
        return d ? new Date(d).toLocaleString() : 'not yet run';
    }

    async handleRefresh() {
        this.refreshing = true;
        try {
            const jobId = await refresh();
            let status = 'Queued';
            for (let i = 0; i < 40 && !['Completed', 'Failed', 'Aborted'].includes(status); i++) {
                // eslint-disable-next-line @lwc/lwc/no-async-operation
                await new Promise((r) => setTimeout(r, 3000));
                status = await jobStatus({ jobId });
            }
            await Promise.all([refreshApex(this._sumWire), refreshApex(this._fcWire), refreshApex(this._qWire)]);
            if (this.quoteId) this.selectQuote(this.quoteId);
            this.dispatchEvent(new ShowToastEvent({ title: 'Revenue Insights', message: 'Recalculation ' + status.toLowerCase(), variant: status === 'Completed' ? 'success' : 'warning' }));
        } catch (e) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Refresh failed', message: this.msg(e), variant: 'error' }));
        } finally {
            this.refreshing = false;
        }
    }

    // ---------- KPIs ----------
    get kpis() {
        if (!this.summary) return [];
        const k = this.summary.kpis;
        const pipe = this.forecast.reduce((s, r) => s + Number(r.netNew || 0), 0);
        const card = (label, v, sub, tone) => ({ label, value: fmtC(v), full: fmt(v), sub, cls: 'kpi ' + (tone || (v < 0 ? 'neg' : 'pos')) });
        return [
            card('Net New ARR', k.netNew, 'All motions in period', 'brand'),
            card('New Logo ARR', k.newLogo, 'New business ' + fmtC(k.newLogoOpp) + ' / added product ' + fmtC(k.newLogoAdded)),
            card('Expansion ARR', k.expansion, 'Upsell + ramp Yr 2-3 + renewal uplift'),
            card('Contraction ARR', k.contraction, 'Downsell + renewal decrease', 'neg'),
            card('Churn ARR', k.churn, 'Cancellations', 'neg'),
            card('Open Pipeline Net New ARR', pipe, 'From synced quote ARR', 'brand')
        ];
    }

    // ---------- bridge ----------
    get bridge() {
        if (!this.summary) return [];
        const rows = this.summary.bridge;
        const max = Math.max(1, ...rows.map((r) => Math.abs(Number(r.value || 0))));
        return rows.map((r, i) => {
            const v = Number(r.value || 0);
            const w = Math.max(v === 0 ? 0 : 1, Math.round((Math.abs(v) / max) * 100));
            return { key: 'b' + i, label: r.label, value: fmt(v), barStyle: `width:${w}%`, cls: v < 0 ? 'bar neg-bar' : 'bar pos-bar', isNeg: v < 0, isPos: v > 0 };
        });
    }
    get renewalFlatCount() { return this.summary ? this.summary.kpis.renewalFlatCount : 0; }

    // ---------- new vs existing by month ----------
    get months() {
        if (!this.summary) return [];
        const rows = this.summary.months;
        const max = Math.max(1, ...rows.map((m) => Math.max(0, m.newLogo) + Math.max(0, m.existing)));
        return rows.map((m) => {
            const [y, mo] = m.month.split('-');
            const n = Math.max(0, m.newLogo), e = Math.max(0, m.existing);
            return {
                key: m.month, label: MONTHS[Number(mo) - 1] + ' ' + y.slice(2),
                newStyle: `height:${(n / max) * 100}%`, exStyle: `height:${(e / max) * 100}%`,
                tip: `New logo ${fmt(m.newLogo)} | Existing ${fmt(m.existing)}`, total: fmtC(m.newLogo + m.existing)
            };
        });
    }
    get hasMonths() { return this.months.length > 0; }
    get newVsExisting() {
        if (!this.summary) return null;
        const t = this.summary.months.reduce((a, m) => ({ n: a.n + m.newLogo, e: a.e + m.existing }), { n: 0, e: 0 });
        const tot = Math.abs(t.n) + Math.abs(t.e) || 1;
        return { n: fmt(t.n), e: fmt(t.e), nPct: Math.round((Math.abs(t.n) / tot) * 100), ePct: Math.round((Math.abs(t.e) / tot) * 100) };
    }

    // ---------- deals ----------
    get deals() {
        if (!this.summary) return [];
        return this.summary.deals.map((d, i) => ({ ...d, key: d.oppId || 'none' + i, oppUrl: d.oppUrl || '', oppName: d.oppName, netClass: d.net < 0 ? 'slds-text-color_error' : 'slds-text-color_success' }));
    }

    // ---------- year-by-year ----------
    get quoteOptions() {
        return this.quotes.map((q) => ({
            label: `${q.Name} (${q.Account ? q.Account.Name : 'No account'}${q.RLM_TermMonths__c ? ', ' + q.RLM_TermMonths__c + ' mo' : ''})`,
            value: q.Id
        }));
    }
    handleQuote(e) { this.selectQuote(e.detail.value); }
    async selectQuote(id) {
        this.quoteId = id;
        try {
            const data = await getYearByYear({ quoteId: id });
            this.lines = data.map((l) => ({
                key: l.Id, product: (l.ParentQuoteLineItemId ? '  - ' : '') + (l.Product2 ? l.Product2.Name : ''),
                year: l.RRV_Contract_Year__c, motion: l.RRV_Line_Motion__c, months: l.RRV_Term_Months__c,
                partial: l.RRV_Is_Partial_Year__c, partialLabel: l.RRV_Is_Partial_Year__c ? 'Partial' : '',
                listAnnual: l.RRV_List_Annual_Value__c || 0, discount: l.RRV_Annual_Discount__c || 0,
                discountTotal: l.RRV_Discount_Impact__c || 0, netAnnual: l.RRV_Annualized_Net_ACV__c || 0,
                prorated: l.RRV_Prorated_Booked_Amount__c || 0
            }));
        } catch (e) { this.error = this.msg(e); }
    }
    get hasLines() { return this.lines.length > 0; }
    get yearSummary() {
        const by = {};
        this.lines.forEach((l) => {
            const y = l.year || 1;
            by[y] = by[y] || { year: y, list: 0, disc: 0, net: 0, pro: 0, partial: 0, n: 0 };
            const b = by[y];
            b.list += l.listAnnual; b.disc += l.discount; b.net += l.netAnnual; b.pro += l.prorated; b.n += 1;
            if (l.partial) b.partial += 1;
        });
        return Object.values(by).sort((a, b) => a.year - b.year).map((b) => ({
            key: 'y' + b.year, label: 'Year ' + b.year, list: fmt(b.list), disc: fmt(b.disc), net: fmt(b.net), pro: fmt(b.pro),
            discPct: b.list ? Math.round((b.disc / b.list) * 1000) / 10 + '%' : '0%',
            partialText: b.partial ? b.partial + ' partial-year line(s)' : 'Full year', hasPartial: b.partial > 0,
            proBelow: b.pro < b.net
        }));
    }
    get commissionTotals() {
        const t = this.lines.reduce((a, l) => ({ net: a.net + l.netAnnual, pro: a.pro + l.prorated, disc: a.disc + l.discountTotal }), { net: 0, pro: 0, disc: 0 });
        return { net: fmt(t.net), pro: fmt(t.pro), disc: fmt(t.disc) };
    }

    // ---------- forecast ----------
    get forecastByQuarter() {
        const by = {};
        this.forecast.forEach((r) => {
            by[r.quarter] = by[r.quarter] || { q: r.quarter, netNew: 0, renewed: 0, n: 0 };
            by[r.quarter].netNew += Number(r.netNew); by[r.quarter].renewed += Number(r.renewed); by[r.quarter].n += r.count;
        });
        const rows = Object.values(by);
        const max = Math.max(1, ...rows.map((r) => Math.abs(r.netNew)));
        return rows.map((r) => ({ key: r.q, label: r.q, value: fmt(r.netNew), renewed: fmt(r.renewed), n: r.n, barStyle: `width:${Math.max(1, (Math.abs(r.netNew) / max) * 100)}%` }));
    }
    get hasForecast() { return this.forecast.length > 0; }
}
