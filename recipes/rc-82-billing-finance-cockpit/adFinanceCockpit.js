import { LightningElement, api, track } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import getKpis from '@salesforce/apex/AD_FinanceCockpitController.getKpis';
import getTrends from '@salesforce/apex/AD_FinanceCockpitController.getTrends';
import getRates from '@salesforce/apex/AD_FinanceCockpitController.getRates';
import getBreakdown from '@salesforce/apex/AD_FinanceCockpitController.getBreakdown';
import getAging from '@salesforce/apex/AD_FinanceCockpitController.getAging';
import getAgingInvoices from '@salesforce/apex/AD_FinanceCockpitController.getAgingInvoices';
import getArrMovement from '@salesforce/apex/AD_FinanceCockpitController.getArrMovement';
import getUnbilled from '@salesforce/apex/AD_FinanceCockpitController.getUnbilled';
import getErpExceptions from '@salesforce/apex/AD_FinanceCockpitController.getErpExceptions';
import getErpByPeriod from '@salesforce/apex/AD_FinanceCockpitController.getErpByPeriod';
import getBookings from '@salesforce/apex/AD_FinanceCockpitController.getBookings';
import getLinks from '@salesforce/apex/AD_FinanceCockpitController.getLinks';
import getPendingCredits from '@salesforce/apex/AD_FinanceCockpitController.getPendingCredits';
import getCreditCheck from '@salesforce/apex/AD_FinanceCockpitController.getCreditCheck';
import getRevenue from '@salesforce/apex/AD_FinanceCockpitController.getRevenue';
import getAgingAsOf from '@salesforce/apex/AD_FinanceCockpitController.getAgingAsOf';
import getReportIds from '@salesforce/apex/AD_FinanceCockpitController.getReportIds';
import getCashFlow from '@salesforce/apex/AD_FinanceCockpitController.getCashFlow';
import getYoY from '@salesforce/apex/AD_FinanceCockpitController.getYoY';
import getInvoiceRegister from '@salesforce/apex/AD_InvoiceAnalytics.getInvoiceRegister';
import getGroupingPreview from '@salesforce/apex/AD_InvoiceAnalytics.getGroupingPreview';
import getBillingForecast from '@salesforce/apex/AD_InvoiceAnalytics.getBillingForecast';

const CUR = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD', maximumFractionDigits: 0 });
const SHORT = (v) => {
    const n = Number(v) || 0, a = Math.abs(n), sign = n < 0 ? '−' : '';
    if (a >= 1e6) return sign + '$' + (a / 1e6).toFixed(a >= 1e7 ? 0 : 2) + 'M';
    if (a >= 1e3) return sign + '$' + (a / 1e3).toFixed(a >= 1e5 ? 0 : 1) + 'K';
    return sign + '$' + Math.round(a);
};
const fmtDate = (d) => (d ? new Date(d + 'T00:00:00').toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' }) : '—');
const COLORS = { subscription: '#3b82f6', usage: '#22c55e', services: '#f59e0b', trueup: '#a855f7', cash: '#14b8a6', bookings: '#6366f1', arr: '#0ea5e9' };
// two workspaces: Accounting (invoicing first) and Finance
const SECTIONS = [
    { key: 'acctOverview', ws: 'accounting', label: 'Overview', icon: 'utility:home' },
    { key: 'invoices', ws: 'accounting', label: 'Invoices & grouping', icon: 'utility:file' },
    { key: 'billing', ws: 'accounting', label: 'Billing & usage', icon: 'utility:moneybag' },
    { key: 'forecast', ws: 'accounting', label: 'Billing forecast', icon: 'utility:date_time' },
    { key: 'receivables', ws: 'accounting', label: 'Receivables & aging', icon: 'utility:clock' },
    { key: 'credits', ws: 'accounting', label: 'Credits & adjustments', icon: 'utility:undo' },
    { key: 'close', ws: 'accounting', label: 'Close & ERP', icon: 'utility:approval' },
    { key: 'exec', ws: 'finance', label: 'Overview', icon: 'utility:home' },
    { key: 'bookings', ws: 'finance', label: 'Bookings → Billing', icon: 'utility:cart' },
    { key: 'revenue', ws: 'finance', label: 'Revenue & Deferred', icon: 'utility:currency' },
    { key: 'cash', ws: 'finance', label: 'Cash & Planning', icon: 'utility:trending' },
    { key: 'channel', ws: 'finance', label: 'Channel', icon: 'utility:hierarchy' },
    { key: 'reports', ws: 'both', label: 'Reports & dashboards', icon: 'utility:chart' }
];
const CARD_REPORTS = {
    bookings: 'FA Bookings by Month', billings: 'FA Invoice Journal', cash: 'FA Payments and Applications', arr: 'FA Current MRR and ARR by Channel',
    backlog: 'FA Backlog by Month', notinv: 'FA Booked, Not Yet Invoiced', lag: 'FA Bookings by Channel & Type', usage: 'FA Usage Billed by Month',
    prebill: 'FA Pre-Bill: Draft Invoices', unbilled: 'FA Missing Billing: Overdue (90 days)', openAr: 'FA AR Aging by Channel', overdue: 'FA Open AR by Partner',
    dso: 'FA DSO (Last 90 Days)', erp: 'FA ERP Sync Exceptions', credits: 'FA Credit Memo Register', writeoffs: 'FA Write-offs (Bad Debt)', creditsPending: 'FA Credits to Process',
    fcNext: 'FA Billing Forecast by Account', fcHorizon: 'FA Billing Forecast by Product', fcCatch: 'FA Billing Forecast by Type', invCount: 'FA Invoice Journal', invNext: 'FA Billing Schedules by Invoice Group',
    cashBack: 'FA Cash: Actual vs Budget', arYoy: 'FA AR Month-End: Year over Year', next90: 'FA Cash Forecast (Next 6 Months)', ytdBudget: 'FA Budget vs Actual (FY)', fyOutlook: 'FA Cash Forecast (Next 6 Months)',
    deferred: 'FA Deferred Revenue Waterfall', unbilledRev: 'FA Deferred Revenue by Account', recognized: 'FA Deferred Revenue Waterfall', remaining: 'FA Deferred Revenue Waterfall', booked: 'FA Bookings by Month', invoiced: 'FA Invoice Journal'
};
const RING_REPORTS = { 'Collection rate': 'FA Billed vs Collected by Channel', 'AR current': 'FA AR Aging by Channel', 'ERP match': 'FA ERP Sync Exceptions', 'Usage over commit': 'FA Usage vs Commitment' };
const CHANNELS = ['Direct', 'Reseller', 'Distributor', 'MSP', 'Marketplace'];

function AdFinanceCockpit_today() { const d = new Date(); return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0'); }
const MON = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const pctTxt = (v) => (v === null || v === undefined ? '' : (v >= 0 ? '▲ ' : '▼ ') + Math.abs(v).toFixed(1) + '%');
const AGE_COLORS = { Current: '#22c55e', '1-30 days': '#facc15', '31-60 days': '#f59e0b', '61-90 days': '#f97316', '90+ days': '#ef4444',
    '0-30 days': '#22c55e', '91-120 days': '#f97316', '120+ days': '#ef4444' };
const KIND_COLORS = { Scheduled: '#3b82f6', 'Catch-up': '#f59e0b', 'Usage estimate': '#22c55e' };
const ORDER_TYPES = ['New business', 'Amendment', 'Renewal', 'Reduction / cancellation', 'Transfer'];
const TYPE_COLORS = { 'New business': '#4f46e5', Amendment: '#f59e0b', Renewal: '#14b8a6', 'Reduction / cancellation': '#ef4444', Transfer: '#94a3b8' };
const csvCell = (v) => { const t = v === null || v === undefined ? '' : String(v); return /[",\n]/.test(t) ? '"' + t.replace(/"/g, '""') + '"' : t; };
function isoOf(d) { return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0'); }

export default class AdFinanceCockpit extends NavigationMixin(LightningElement) {
    @api defaultPersona = 'accounting';
    mode = 'accounting';         // accounting | finance
    section = 'acctOverview';
    channel = '';
    loading = false;
    error;
    @track kpis = [];
    @track trends = [];
    @track rates = {};
    @track aging = [];
    agingBucket;
    @track agingInvoices = [];
    @track arrMove = [];
    @track unbilled = [];
    @track erpRows = [];
    @track erpPeriods = [];
    @track bookings = [];
    bookingFilter = 'open';
    @track links = [];
    @track pendingCredits = [];
    @track channelBillings = [];
    @track channelArr = [];
    @track topAccounts = [];
    // channel drill
    drillLevel = 'channel';
    drillChannel = '';
    drillPartner;
    partnerLabel;
    @track drillRows = [];
    drillMetric = 'billings';
    // account drawer
    drawerAccountId;
    drawerLabel;
    reportIds = {};
    asOfPreset = 'today';
    asOf = AdFinanceCockpit_today();
    @track revenue;
    agingTotal = 0;
    agingAll = [];
    loadedAt;
    // cash & planning
    @track cash;
    @track yoy;
    lookback = '12';
    forward = '6';
    includeCatchUp = false;
    yoyMetric = 'AR month-end';
    // accounting
    agingBasis = 'due';            // due | invoice
    agingInv = [];
    @track invoices = [];
    @track groups = [];
    invPeriod = '12m';
    invStatus = 'all';
    invType = 'all';
    @track fc;
    fcMonths = '6';
    fcBy = 'account';
    fcCatchUp = false;
    bookingType = 'all';

    connectedCallback() {
        // older pages used executive / business
        this.mode = this.defaultPersona === 'finance' || this.defaultPersona === 'executive' ? 'finance' : 'accounting';
        this.section = this.firstSection;
        this.refresh();
    }

    // ---------- shell ----------
    get isFinance() { return this.mode === 'finance'; }
    get firstSection() { return this.isFinance ? 'exec' : 'acctOverview'; }
    get modeOptions() { return [{ label: 'Accounting', value: 'accounting' }, { label: 'Finance', value: 'finance' }]; }
    get channelOptions() { return [{ label: 'All channels', value: '' }, ...CHANNELS.map((c) => ({ label: c, value: c }))]; }
    get nav() {
        return SECTIONS.filter((s) => s.ws === this.mode || s.ws === 'both')
            .map((s) => ({ ...s, cls: 'nav-item' + (s.key === this.section ? ' nav-active' : '') }));
    }
    get sectionLabel() { return this.isFinance ? 'FINANCE' : 'ACCOUNTING & INVOICING'; }
    get sectionTitle() {
        const s = SECTIONS.find((x) => x.key === this.section) || {};
        return s.key === 'exec' ? 'Finance overview' : s.key === 'acctOverview' ? 'Accounting overview' : s.label;
    }
    get sectionSub() {
        return {
            exec: 'Bookings, billings, cash, AR and ARR at a glance, with year over year',
            acctOverview: 'What was billed, what is open, what is waiting to bill and what needs attention before close',
            invoices: 'Invoice register with how each invoice was grouped and the order types behind it, plus what the next invoice run will create',
            forecast: 'What will bill, by account, product and month: scheduled billing, catch-up and the usage run-rate',
            credits: 'Credits waiting to process, credit memos and write-offs',
            bookings: 'What was sold, what has been invoiced, and what is still waiting to bill',
            billing: 'Billings by type, usage overage, pre-bill drafts and revenue at risk',
            receivables: 'Open AR and aging as of any date, by due date or by invoice (transaction) date',
            cash: 'Cash and AR this year vs last year, cash-flow projection and the budget plan',
            revenue: 'Booked vs invoiced vs recognized: deferred and unbilled revenue as of any date',
            channel: 'Direct, reseller, distributor, MSP and marketplace, drill to partner and customer',
            close: 'Revenue Cloud vs NetSuite reconciliation: sync exceptions and invoiced AR by period',
            reports: 'Every report and dashboard behind this cockpit'
        }[this.section];
    }
    get is() {
        const s = this.section;
        return { exec: s === 'exec', revenue: s === 'revenue', bookings: s === 'bookings', billing: s === 'billing', receivables: s === 'receivables', channel: s === 'channel', close: s === 'close', reports: s === 'reports', cash: s === 'cash',
            acctOverview: s === 'acctOverview', invoices: s === 'invoices', forecast: s === 'forecast', credits: s === 'credits' };
    }
    get showAsOf() { return ['revenue', 'receivables', 'cash', 'forecast'].includes(this.section); }
    get todayLabel() { return fmtDate(AdFinanceCockpit_today()); }
    get dataStamp() {
        const t = this.loadedAt ? this.loadedAt.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' }) : '';
        return 'Data as of ' + this.todayLabel + (t ? ', ' + t : '') + (this.channel ? ' · ' + this.channel + ' channel' : ' · All channels');
    }
    get trendRange() {
        const t = this.done;
        if (!t.length) return '';
        const lab = (k) => { const [y, m] = k.split('-'); return MON[Number(m) - 1] + ' ' + y; };
        return lab(t[0].key) + ' – ' + lab(t[t.length - 1].key);
    }
    get asOfOptions() { return [{ label: 'As of today', value: 'today' }, { label: 'End of last month', value: 'lm' }, { label: 'End of last quarter', value: 'lq' }, { label: 'End of last year', value: 'ly' }, { label: 'Custom date', value: 'custom' }]; }
    get isCustomAsOf() { return this.asOfPreset === 'custom'; }
    get asOfLabel() { return this.asOf === AdFinanceCockpit_today() ? 'today' : fmtDate(this.asOf); }
    handleAsOfPreset(e) {
        this.asOfPreset = e.detail.value;
        const n = new Date();
        if (this.asOfPreset === 'today') this.asOf = AdFinanceCockpit_today();
        else if (this.asOfPreset === 'lm') this.asOf = isoOf(new Date(n.getFullYear(), n.getMonth(), 0));
        else if (this.asOfPreset === 'lq') this.asOf = isoOf(new Date(n.getFullYear(), Math.floor(n.getMonth() / 3) * 3, 0));
        else if (this.asOfPreset === 'ly') this.asOf = isoOf(new Date(n.getFullYear(), 0, 0));
        if (this.asOfPreset !== 'custom') this.loadSection();
    }
    handleAsOfDate(e) { if (e.target.value) { this.asOf = e.target.value; this.loadSection(); } }
    handleMode(e) { this.mode = e.detail.value; this.section = this.firstSection; this.loadSection(); }
    handleChannel(e) { this.channel = e.detail.value; this.refresh(); }
    goSection(e) { this.section = e.currentTarget.dataset.key; this.loadSection(); }

    async refresh() {
        this.loading = true; this.error = undefined;
        try {
            const [k, t, r, ids] = await Promise.all([getKpis({ channel: this.channel }), getTrends({ channel: this.channel, months: 7 }), getRates({ channel: this.channel }), getReportIds()]);
            this.kpis = k; this.trends = t; this.rates = r; this.reportIds = ids || {}; this.loadedAt = new Date();
            await this.loadSection();
        } catch (e) { this.error = this.msg(e); }
        this.loading = false;
    }

    async loadSection() {
        const ch = this.channel;
        try {
            if (this.section === 'acctOverview') {
                const [ag, gp] = await Promise.all([getAgingAsOf({ channel: ch, asOf: AdFinanceCockpit_today() }), getGroupingPreview({ channel: ch })]);
                this.aging = ag.buckets; this.agingInv = ag.invoiceBuckets || []; this.agingTotal = ag.total; this.agingAll = ag.invoices || []; this.groups = gp;
            } else if (this.section === 'invoices') {
                const r = this.invRange;
                const [inv, gp] = await Promise.all([getInvoiceRegister({ channel: ch, fromDate: r[0], toDate: r[1] }), getGroupingPreview({ channel: ch })]);
                this.invoices = inv; this.groups = gp;
            } else if (this.section === 'forecast') {
                this.fc = await getBillingForecast({ channel: ch, asOf: this.asOf, months: Number(this.fcMonths) });
            } else if (this.section === 'credits') {
                this.pendingCredits = await getPendingCredits({ channel: ch });
            } else if (this.section === 'exec') {
                this.arrMove = await getArrMovement({ channel: ch });
                const [b, a, top] = await Promise.all([
                    getBreakdown({ metric: 'billings', groupBy: 'channel', channel: '', partnerId: null }),
                    getBreakdown({ metric: 'arr', groupBy: 'channel', channel: '', partnerId: null }),
                    getBreakdown({ metric: 'arr', groupBy: 'account', channel: ch, partnerId: null })]);
                this.channelBillings = b; this.channelArr = a; this.topAccounts = top.slice(0, 6);
                this.revenue = await getRevenue({ channel: ch, asOf: AdFinanceCockpit_today() });
            } else if (this.section === 'revenue') {
                this.revenue = await getRevenue({ channel: ch, asOf: this.asOf });
            } else if (this.section === 'bookings') {
                this.bookings = await getBookings({ channel: ch });
            } else if (this.section === 'billing') {
                this.unbilled = await getUnbilled({ channel: ch });
            } else if (this.section === 'receivables') {
                const ag = await getAgingAsOf({ channel: ch, asOf: this.asOf });
                this.aging = ag.buckets; this.agingInv = ag.invoiceBuckets || []; this.agingTotal = ag.total; this.agingAll = ag.invoices || []; this.agingBucket = undefined; this.agingInvoices = [];
            } else if (this.section === 'channel') {
                const [b, a] = await Promise.all([getBreakdown({ metric: 'billings', groupBy: 'channel', channel: '', partnerId: null }), getBreakdown({ metric: 'arr', groupBy: 'channel', channel: '', partnerId: null })]);
                this.channelBillings = b; this.channelArr = a;
                this.drillChannel = ch; this.drillPartner = undefined;
                await this.loadDrill(ch ? 'partner' : 'channel');
            } else if (this.section === 'close') {
                const [ex, per, mv, pc] = await Promise.all([getErpExceptions(), getErpByPeriod(), getArrMovement({ channel: ch }), getPendingCredits({ channel: ch })]);
                this.erpRows = ex; this.erpPeriods = per; this.arrMove = mv; this.pendingCredits = pc;
            } else if (this.section === 'cash') {
                const [cf, y] = await Promise.all([getCashFlow({ asOf: this.asOf, back: Number(this.lookback), forward: Number(this.forward) }), getYoY({ asOf: this.asOf })]);
                this.cash = cf; this.yoy = y;
            } else if (this.section === 'reports') {
                if (!this.links.length) this.links = await getLinks();
            }
        } catch (e) { this.error = this.msg(e); }
    }
    msg(e) { return (e && e.body && e.body.message) || 'Could not load data'; }

    // ---------- KPI cards with sparklines ----------
    kpi(key) { return this.kpis.find((k) => k.key === key) || { value: 0 }; }
    spark(series, color) {
        const vals = series.map((v) => Number(v) || 0);
        const w = 120, h = 36, max = Math.max(...vals, 1), min = Math.min(...vals, 0);
        const pts = vals.map((v, i) => [(i / Math.max(vals.length - 1, 1)) * w, h - 4 - ((v - min) / (max - min || 1)) * (h - 8)]);
        const line = pts.map((p, i) => (i ? 'L' : 'M') + p[0].toFixed(1) + ' ' + p[1].toFixed(1)).join(' ');
        const area = line + ` L ${w} ${h} L 0 ${h} Z`;
        const last = vals.length > 1 ? vals[vals.length - 1] : 0, prev = vals.length > 1 ? vals[vals.length - 2] : 0;
        const delta = prev ? ((last - prev) / Math.abs(prev)) * 100 : 0;
        const lp = pts[pts.length - 1] || [0, 0];
        return { line, area, color, fill: color, dotX: lp[0], dotY: lp[1], delta: (delta >= 0 ? '▲ ' : '▼ ') + Math.abs(delta).toFixed(0) + '% vs last month', deltaCls: 'delta ' + (delta >= 0 ? 'up' : 'down') };
    }
    card(key, label, value, sub, series, color, fmt, period, yoyFromKpi) {
        const s = this.spark(series, color);
        const k = this.kpis.find((x) => x.key === key);
        let yoy = '', yoyCls = 'yoy';
        if (yoyFromKpi && k && k.yoyPct !== null && k.yoyPct !== undefined) {
            const risingIsBad = key === 'openAr' || key === 'overdue';
            yoy = pctTxt(k.yoyPct) + ' YoY vs ' + SHORT(k.priorValue) + ' (' + k.priorLabel + ')';
            yoyCls = 'yoy ' + ((k.yoyPct >= 0) !== risingIsBad ? 'up' : 'down');
        }
        return { key, report: CARD_REPORTS[key], label, period: period || (k && k.period) || 'As of ' + this.todayLabel, yoy, yoyCls, value: fmt === 'days' ? (Math.round((value || 0) * 10) / 10) + ' days' : SHORT(value), full: CUR.format(value || 0), sub, ...s, areaStyle: `fill:${color};opacity:.12`, lineStyle: `stroke:${color}`, dotStyle: `fill:${color}` };
    }
    get done() {
        // completed months only: the current month is partial and would drag every trend to zero
        const t = this.trends || [];
        const now = new Date(); const cur = now.getFullYear() + '-' + String(now.getMonth() + 1).padStart(2, '0');
        return t.length && t[t.length - 1].key === cur ? t.slice(0, -1) : t;
    }
    get series() {
        const t = this.done;
        return { billed: t.map((p) => p.billed), cash: t.map((p) => p.cash), bookings: t.map((p) => p.bookings), arr: (this.trends || []).map((p) => p.arr), usage: t.map((p) => p.usage) };
    }
    get execCards() {
        const s = this.series;
        return [
            this.card('bookings', 'Bookings', this.kpi('bookings').value, 'Trailing 12 months', s.bookings, COLORS.bookings, null, null, true),
            this.card('billings', 'Billings', this.kpi('billings').value, 'Posted, net of tax, trailing 12 months', s.billed, COLORS.subscription, null, null, true),
            this.card('cash', 'Cash collected', this.kpi('cash').value, 'Processed payments, trailing 12 months', s.cash, COLORS.cash, null, null, true),
            this.card('openAr', 'Open AR', this.kpi('openAr').value, 'Posted invoices with a balance', s.billed, '#ef4444', null, null, true),
            this.card('arr', 'ARR', this.kpi('arr').value, 'Annual recurring revenue', s.arr, COLORS.arr),
            this.card('deferred', 'Deferred revenue', this.revTotals.deferred, 'Invoiced, not yet recognized', this.revSeries('deferred'), COLORS.trueup, null, 'As of ' + this.todayLabel)
        ];
    }
    // ---------- revenue position ----------
    get revTotals() { return (this.revenue && this.revenue.totals) || { booked: 0, invoiced: 0, recognized: 0, deferred: 0, unbilled: 0, remaining: 0 }; }
    revSeries(k) { return ((this.revenue && this.revenue.months) || []).map((m) => m[k]); }
    get revCards() {
        const t = this.revTotals;
        const per = 'As of ' + fmtDate((this.revenue && this.revenue.asOf) || this.asOf);
        const pct = t.booked ? Math.round((t.recognized / t.booked) * 100) : 0;
        return [
            this.card('booked', 'Booked', t.booked, 'Contract value of active orders', this.revSeries('booked'), COLORS.bookings, null, per),
            this.card('invoiced', 'Invoiced', t.invoiced, 'Posted, net of tax', this.revSeries('invoiced'), COLORS.subscription, null, per),
            this.card('recognized', 'Recognized (est.)', t.recognized, pct + '% of booked, ratable estimate', this.revSeries('recognized'), COLORS.usage, null, per),
            this.card('deferred', 'Deferred revenue', t.deferred, 'Invoiced, not yet recognized', this.revSeries('deferred'), COLORS.trueup, null, per),
            this.card('unbilledRev', 'Unbilled revenue', t.unbilled, 'Recognized, not yet invoiced', this.revSeries('unbilled'), COLORS.services, null, per),
            this.card('remaining', 'Remaining obligation', t.remaining, 'Booked, not yet recognized', this.revSeries('remaining'), COLORS.arr, null, per)
        ];
    }
    get revChart() {
        const m = ((this.revenue && this.revenue.months) || []).slice(1);
        const H = 170, W = 560, pad = 40, step = (W - pad) / Math.max(m.length, 1), bw = Math.min(44, step - 20);
        const max = Math.max(1, ...m.map((x) => Math.max(x.recognizedInPeriod || 0, x.deferred || 0)));
        const bars = m.map((x, i) => {
            const h = ((x.recognizedInPeriod || 0) / max) * (H - 10);
            const cx = pad + i * step + step / 2;
            const d = new Date(x.date + 'T00:00:00');
            return { key: 'rb' + i, x: (cx - bw / 2).toFixed(1), y: (H - h).toFixed(1), w: bw.toFixed(1), h: Math.max(h, 0).toFixed(1), cx: cx.toFixed(1), label: i === m.length - 1 ? 'As of' : d.toLocaleDateString('en-US', { month: 'short' }), val: SHORT(x.recognizedInPeriod || 0), valY: Math.max(H - h - 6, 10).toFixed(1), title: 'Recognized in period: ' + CUR.format(x.recognizedInPeriod || 0) };
        });
        const pts = m.map((x, i) => [pad + i * step + step / 2, H - ((x.deferred || 0) / max) * (H - 10)]);
        const grid = [0.25, 0.5, 0.75, 1].map((f) => ({ key: 'rg' + f, y: (H - f * (H - 10)).toFixed(1), label: SHORT(max * f) }));
        return { bars, line: pts.map((p, i) => (i ? 'L' : 'M') + p[0].toFixed(1) + ' ' + p[1].toFixed(1)).join(' '), dots: pts.map((p, i) => ({ key: 'rd' + i, x: p[0].toFixed(1), y: p[1].toFixed(1) })), grid, viewBox: `0 0 ${W} ${H + 24}`, labelY: H + 16 };
    }
    get revAccounts() {
        const rows = ((this.revenue && this.revenue.accounts) || []).slice().sort((a, b) => (b.deferred + b.unbilled) - (a.deferred + a.unbilled)).slice(0, 15);
        return rows.map((r) => ({ ...r, b: CUR.format(r.booked), i: CUR.format(r.invoiced), rc: CUR.format(r.recognized), d: CUR.format(r.deferred), u: CUR.format(r.unbilled), rm: CUR.format(r.remaining),
            pct: r.booked ? Math.min(100, Math.round((r.recognized / r.booked) * 100)) + '%' : '—', bar: `width:${r.booked ? Math.min(100, Math.round((r.recognized / r.booked) * 100)) : 0}%`, dCls: 'num' + (r.deferred > 0 ? ' purple' : ''), uCls: 'num' + (r.unbilled > 0 ? ' amber' : '') }));
    }
    get bookingCards() {
        const s = this.series;
        const open = this.bookings.filter((b) => b.status === 'Not invoiced');
        const lags = this.bookings.filter((b) => b.days !== null && b.days !== undefined && b.days >= 0).map((b) => b.days);
        const avg = lags.length ? lags.reduce((a, b) => a + b, 0) / lags.length : 0;
        return [
            this.card('bookings', 'Bookings', this.kpi('bookings').value, 'Trailing 12 months', s.bookings, COLORS.bookings, null, null, true),
            this.card('backlog', 'Backlog', this.kpi('backlog').value, 'Booked, not yet billed', s.bookings.map((v, i) => s.bookings.slice(0, i + 1).reduce((a, b) => a + b, 0) - s.billed.slice(0, i + 1).reduce((a, b) => a + b, 0)), COLORS.trueup),
            { ...this.card('notinv', 'Orders not invoiced', 0, open.length + ' of ' + this.bookings.length + ' orders', s.bookings, COLORS.services), value: String(open.length) },
            { ...this.card('lag', 'Order-to-invoice lag', 0, 'Average days to first invoice', s.billed, COLORS.cash), value: Math.round(avg) + ' days' }
        ];
    }
    get billingCards() {
        const s = this.series;
        return [
            this.card('billings', 'Billings', this.kpi('billings').value, 'Posted, net of tax', s.billed, COLORS.subscription),
            this.card('usage', 'Usage billed', s.usage.reduce((a, b) => a + b, 0), 'Last ' + s.usage.length + ' full months', s.usage, COLORS.usage, null, this.trendRange),
            this.card('prebill', 'Pre-bill drafts', this.kpi('prebill').value, (this.kpi('prebill').count || 0) + ' draft invoices', s.billed, COLORS.services),
            this.card('unbilled', 'Overdue to bill', this.kpi('unbilled').value, (this.kpi('unbilled').count || 0) + ' schedules past billing date', s.billed, '#ef4444')
        ];
    }
    get arCards() {
        const s = this.series;
        return [
            this.card('openAr', 'Open AR', this.agingTotal, 'Posted invoices with a balance', s.billed, COLORS.subscription, null, 'As of ' + fmtDate(this.asOf), this.asOf === AdFinanceCockpit_today()),
            this.card('overdue', 'Overdue', this.agingTotal - ((this.aging.find((b) => b.key === 'Current') || {}).value || 0), 'Past due date', s.billed, '#ef4444', null, 'As of ' + fmtDate(this.asOf)),
            this.card('dso', 'DSO', this.kpi('dso').value, 'Open AR / 90-day billings x 90', s.billed, COLORS.services, 'days'),
            this.card('cash', 'Cash collected', this.kpi('cash').value, 'Processed payments, trailing 12 months', s.cash, COLORS.cash, null, null, true)
        ];
    }
    get closeCards() {
        const s = this.series;
        return [
            this.card('erp', 'ERP variance', this.kpi('erp').value, (this.kpi('erp').count || 0) + ' documents out of sync', s.billed, '#ef4444'),
            this.card('prebill', 'Drafts to post before close', this.kpi('prebill').value, (this.kpi('prebill').count || 0) + ' draft invoices', s.billed, COLORS.services),
            this.card('unbilled', 'Billing past its date', this.kpi('unbilled').value, (this.kpi('unbilled').count || 0) + ' schedules not yet invoiced', s.billed, '#ef4444'),
            this.card('writeoffs', 'Write-offs', this.kpi('writeoffs').value, 'Bad debt for the period', s.billed, '#ef4444')
        ];
    }

    // ---------- stacked monthly bars ----------
    get stack() {
        const t = this.done;
        const H = 180, W = 560, pad = 36, bw = Math.min(46, (W - pad) / Math.max(t.length, 1) - 18);
        const totals = t.map((p) => p.subscription + p.usage + p.services + p.trueup);
        const max = Math.max(...totals, ...t.map((p) => p.cash), 1);
        const step = (W - pad) / Math.max(t.length, 1);
        const bars = t.map((p, i) => {
            const x = pad + i * step + (step - bw) / 2;
            let y = H;
            const segs = ['subscription', 'usage', 'services', 'trueup'].map((k) => {
                const h = (p[k] / max) * (H - 10);
                y -= h;
                return { key: k + i, x: x.toFixed(1), y: y.toFixed(1), w: bw.toFixed(1), h: Math.max(h, 0).toFixed(1), style: `fill:${COLORS[k]}`, title: `${p.label} ${k}: ${CUR.format(p[k])}` };
            }).filter((s) => Number(s.h) > 0);
            return { key: p.key, segs, labelX: (x + bw / 2).toFixed(1), label: p.label, total: SHORT(totals[i]), totalY: Math.max(y - 6, 10).toFixed(1) };
        });
        const cash = t.map((p, i) => [pad + i * step + step / 2, H - (p.cash / max) * (H - 10)]);
        const cashLine = cash.map((c, i) => (i ? 'L' : 'M') + c[0].toFixed(1) + ' ' + c[1].toFixed(1)).join(' ');
        const grid = [0.25, 0.5, 0.75, 1].map((f) => ({ key: 'g' + f, y: (H - f * (H - 10)).toFixed(1), label: SHORT(max * f) }));
        return { bars, cashLine, cashDots: cash.map((c, i) => ({ key: 'c' + i, x: c[0].toFixed(1), y: c[1].toFixed(1) })), grid, viewBox: `0 0 ${W} ${H + 24}`, baseY: H, labelY: H + 16, W };
    }
    get legend() {
        return [['subscription', 'Subscription'], ['usage', 'Usage'], ['services', 'Services'], ['trueup', 'True-up / commit'], ['cash', 'Cash collected']]
            .map(([k, l]) => ({ key: k, label: l, style: `background:${COLORS[k]}` + (k === 'cash' ? ';height:3px;border-radius:2px' : '') }));
    }
    get billedTotal() { return SHORT(this.done.reduce((a, p) => a + p.billed, 0)); }
    get monthsLabel() { return this.done.length + ' full months'; }
    get stackSub() { return this.billedTotal + ' billed, ' + this.trendRange + ' (' + this.monthsLabel + '), with cash collected'; }

    // ---------- cash & planning ----------
    get lookbackOptions() { return [{ label: 'Look back 6 months', value: '6' }, { label: 'Look back 12 months', value: '12' }, { label: 'Look back 18 months', value: '18' }, { label: 'Look back 24 months', value: '24' }]; }
    get forwardOptions() { return [{ label: 'Project 3 months', value: '3' }, { label: 'Project 6 months', value: '6' }, { label: 'Project 12 months', value: '12' }]; }
    handleLookback(e) { this.lookback = e.detail.value; this.loadSection(); }
    handleForward(e) { this.forward = e.detail.value; this.loadSection(); }
    handleCatchUp(e) { this.includeCatchUp = e.target.checked; }
    get yoyMetricOptions() { return ['AR month-end', 'Billings', 'Cash collected', 'Bookings'].map((m) => ({ label: m === 'AR month-end' ? 'AR (month-end)' : m, value: m })); }
    handleYoyMetric(e) { this.yoyMetric = e.detail.value; }
    get cashMonths() { return (this.cash && this.cash.months) || []; }
    get cashCards() {
        const c = this.cash || {}, y = this.yoy || {};
        const yoyOf = (a, b) => (b ? ((a - b) / Math.abs(b)) * 100 : null);
        const mk = (key, label, value, sub, period, delta, deltaGoodWhenUp, color, series) => {
            const base = this.card(key, label, value, sub, series, color, null, period);
            return { ...base, yoy: delta.text, yoyCls: 'yoy ' + (delta.v === null ? '' : (delta.v >= 0) === deltaGoodWhenUp ? 'up' : 'down') };
        };
        const months = this.cashMonths.filter((m) => !m.isFuture);
        const cy = yoyOf(c.cashBack, c.cashBackPy), ay = yoyOf(y.arNow, y.arPy);
        const att = c.cashYtdBudget ? (c.cashYtd / c.cashYtdBudget) * 100 : null, fy = c.fyCashBudget ? (c.fyCashOutlook / c.fyCashBudget) * 100 : null;
        return [
            mk('cashBack', 'Cash collected', c.cashBack, 'Look back ' + this.lookback + ' months', c.lookbackLabel, { v: cy, text: cy === null ? '' : pctTxt(cy) + ' YoY vs ' + SHORT(c.cashBackPy) + ' same months last year' }, true, COLORS.cash, months.map((m) => m.cash)),
            mk('arYoy', 'Open AR', y.arNow, 'This year vs last year', 'As of ' + (y.asOfLabel || ''), { v: ay, text: ay === null ? '' : pctTxt(ay) + ' YoY vs ' + SHORT(y.arPy) + ' (' + y.arPyLabel + ')' }, false, '#ef4444', months.map((m) => m.ar)),
            mk('next90', 'Projected cash, next 90 days', c.next90, 'Open AR + scheduled billing + usage run-rate', c.next90Label, { v: null, text: 'Avg ' + (c.avgDaysLate || 0) + ' days late · ' + (c.paymentTermDays || 30) + '-day terms' }, true, COLORS.subscription, this.cashMonths.filter((m) => m.isFuture || m.isCurrent).map((m) => m.cashForecast)),
            mk('ytdBudget', 'Cash vs budget, YTD', c.cashYtd, (att === null ? '' : Math.round(att) + '% of ') + SHORT(c.cashYtdBudget) + ' budget', c.ytdLabel, { v: att === null ? null : att - 100, text: att === null ? '' : (att >= 100 ? '▲ ' : '▼ ') + SHORT(Math.abs(c.cashYtd - c.cashYtdBudget)) + (att >= 100 ? ' ahead of plan' : ' behind plan') }, true, COLORS.bookings, months.map((m) => m.cashBudget)),
            mk('fyOutlook', 'FY' + (y.year || '') + ' cash outlook', c.fyCashOutlook, 'Actual to date + projection to Dec 31', 'FY' + (y.year || '') + ' · budget ' + SHORT(c.fyCashBudget), { v: fy === null ? null : fy - 100, text: fy === null ? '' : Math.round(fy) + '% of full-year budget' }, true, COLORS.arr, this.cashMonths.map((m) => (m.isFuture ? m.cashForecast : m.cash)))
        ];
    }
    get cashChart() {
        const m = this.cashMonths, cu = this.includeCatchUp;
        const H = 200, W = 760, pad = 44, n = Math.max(m.length, 1), step = (W - pad) / n, bw = Math.max(6, Math.min(34, step - 8));
        const fc = (x) => x.cashForecast + (cu ? x.cashCatchUp : 0);
        const max = Math.max(1, ...m.map((x) => Math.max(x.cash + (x.isCurrent ? fc(x) : 0), x.isFuture ? fc(x) : 0, x.cashBudget || 0, x.cashPriorYear || 0)));
        const y = (v) => H - (v / max) * (H - 12);
        let todayX = null;
        const bars = m.map((x, i) => {
            const cx = pad + i * step + step / 2, bx = cx - bw / 2;
            if (x.isCurrent) todayX = (pad + i * step).toFixed(1);
            const segs = [];
            let top = H;
            const push = (v, cls, title) => { if (v > 0) { const h = H - y(v); top -= h; segs.push({ key: cls + i, x: bx.toFixed(1), y: top.toFixed(1), w: bw.toFixed(1), h: h.toFixed(1), cls, title }); } };
            if (!x.isFuture) push(x.cash, 'bar-cash', x.label + ' actual: ' + CUR.format(x.cash));
            if (x.isFuture || x.isCurrent) push(x.cashForecast, 'bar-fc', x.label + ' projected: ' + CUR.format(x.cashForecast));
            if (cu && (x.isFuture || x.isCurrent)) push(x.cashCatchUp, 'bar-catch', x.label + ' catch-up billing: ' + CUR.format(x.cashCatchUp));
            const total = (x.isFuture ? 0 : x.cash) + (x.isFuture || x.isCurrent ? fc(x) : 0);
            return { key: 'cb' + i, segs, cx: cx.toFixed(1), label: n > 18 && i % 2 ? '' : x.label, val: n <= 14 ? SHORT(total) : '', valY: Math.max(top - 5, 10).toFixed(1) };
        });
        const line = (f) => m.map((x, i) => [pad + i * step + step / 2, f(x)]).filter((p) => p[1] > 0).map((p, i) => (i ? 'L' : 'M') + p[0].toFixed(1) + ' ' + y(p[1]).toFixed(1)).join(' ');
        const grid = [0.25, 0.5, 0.75, 1].map((f) => ({ key: 'cg' + f, y: y(max * f).toFixed(1), label: SHORT(max * f) }));
        return { bars, budget: line((x) => x.cashBudget || 0), prior: line((x) => x.cashPriorYear || 0), grid, viewBox: `0 0 ${W} ${H + 26}`, labelY: H + 16, todayX, hasToday: todayX !== null, todayLabelX: todayX === null ? 0 : (Number(todayX) + 4).toFixed(1), W, H };
    }
    get catchUpTotal() { return SHORT(this.cashMonths.reduce((a, m) => a + (m.cashCatchUp || 0), 0)); }
    get cashChartSub() { const c = this.cash || {}; return 'Actual ' + (c.lookbackLabel || '') + ' · projected ' + (c.forwardLabel || '') + ' · company-wide'; }
    get yoySeries() { return ((this.yoy && this.yoy.series) || {})[this.yoyMetric] || { points: [] }; }
    get yoyChart() {
        const pts = this.yoySeries.points || [];
        const H = 190, W = 560, pad = 44, step = (W - pad) / 12;
        const vals = pts.flatMap((p) => [p.thisYear, p.lastYear]).filter((v) => v !== null && v !== undefined);
        const max = Math.max(1, ...vals);
        const y = (v) => H - (v / max) * (H - 12);
        const path = (k) => pts.map((p, i) => [i, p[k]]).filter((p) => p[1] !== null && p[1] !== undefined).map((p, i) => (i ? 'L' : 'M') + (pad + p[0] * step + step / 2).toFixed(1) + ' ' + y(p[1]).toFixed(1)).join(' ');
        const dots = (k, cls) => pts.map((p, i) => ({ i, v: p[k], p })).filter((d) => d.v !== null && d.v !== undefined)
            .map((d) => ({ key: cls + d.i, cls, x: (pad + d.i * step + step / 2).toFixed(1), y: y(d.v).toFixed(1), title: d.p.label + ' ' + (k === 'thisYear' ? this.yoy.year : this.yoy.priorYear) + ': ' + CUR.format(d.v) + (k === 'thisYear' && d.p.source ? ' (' + d.p.source + ')' : '') + (k === 'thisYear' && d.p.yoyPct !== null && d.p.yoyPct !== undefined ? ' · ' + pctTxt(d.p.yoyPct) + ' YoY' : '') }));
        const gl = pts.findIndex((p) => p.source === 'Revenue Cloud');
        return { cur: path('thisYear'), prev: path('lastYear'), dotsCur: dots('thisYear', 'dot-cur'), dotsPrev: dots('lastYear', 'dot-prev'),
            labels: pts.map((p, i) => ({ key: 'yl' + i, x: (pad + i * step + step / 2).toFixed(1), label: p.label })), grid: [0.25, 0.5, 0.75, 1].map((f) => ({ key: 'yg' + f, y: y(max * f).toFixed(1), label: SHORT(max * f) })),
            viewBox: `0 0 ${W} ${H + 26}`, labelY: H + 16, hasGoLive: gl > 0, goLiveX: gl > 0 ? (pad + gl * step).toFixed(1) : 0, goLiveLabelX: gl > 0 ? (pad + gl * step + 4).toFixed(1) : 0, H };
    }
    get yoyYear() { return (this.yoy && this.yoy.year) || ''; }
    get yoyPriorYear() { return (this.yoy && this.yoy.priorYear) || ''; }
    get yoySummary() {
        const y = this.yoy; if (!y) return '';
        if (this.yoyMetric === 'AR month-end') return 'Open AR ' + fmtDate(y.asOf) + ': ' + CUR.format(y.arNow || 0) + ' vs ' + CUR.format(y.arPy || 0) + ' at ' + y.arPyLabel + ' (' + pctTxt(y.arPy ? ((y.arNow - y.arPy) / y.arPy) * 100 : null) + ')';
        const s = this.yoySeries;
        return y.ytdLabel + ': ' + CUR.format(s.ytd || 0) + ' vs ' + CUR.format(s.ytdPy || 0) + ' (' + pctTxt(s.ytdPy ? ((s.ytd - s.ytdPy) / Math.abs(s.ytdPy)) * 100 : null) + ')';
    }
    get planRows() {
        const cu = this.includeCatchUp;
        return this.cashMonths.map((m) => {
            const proj = m.isFuture || m.isCurrent;
            const bill = m.isFuture ? m.billingsForecast + (cu ? m.billingsCatchUp : 0) : m.billings + (m.isCurrent ? m.billingsForecast + (cu ? m.billingsCatchUp : 0) : 0);
            const cash = m.isFuture ? m.cashForecast + (cu ? m.cashCatchUp : 0) : m.cash + (m.isCurrent ? m.cashForecast + (cu ? m.cashCatchUp : 0) : 0);
            const v = m.cashBudget ? cash - m.cashBudget : null;
            const yy = m.cashPriorYear ? ((cash - m.cashPriorYear) / m.cashPriorYear) * 100 : null;
            const src = m.source || '—';
            return { key: m.month, label: m.label, src, srcCls: 'pill ' + (m.isFuture ? 'pill-muted' : m.isCurrent ? 'pill-warn' : src === 'Legacy ERP' ? 'pill-legacy' : src === 'RC + legacy AR' ? 'pill-mixed' : 'pill-ok'),
                rowCls: 'tr' + (m.isCurrent ? ' tr-today' : '') + (m.isFuture ? ' tr-future' : ''),
                bill: CUR.format(bill), billBud: m.billingsBudget ? CUR.format(m.billingsBudget) : '—', cash: CUR.format(cash), cashBud: m.cashBudget ? CUR.format(m.cashBudget) : '—',
                varTxt: v === null ? '—' : (v >= 0 ? '+' : '−') + CUR.format(Math.abs(v)), varCls: 'num ' + (v === null ? 'muted' : v >= 0 ? 'ok' : 'bad'),
                py: m.cashPriorYear ? CUR.format(m.cashPriorYear) : '—', yoyTxt: yy === null ? '—' : pctTxt(yy), yoyCls: 'num ' + (yy === null ? 'muted' : yy >= 0 ? 'ok' : 'bad'),
                ar: m.isFuture ? '—' : CUR.format(m.ar || 0), proj };
        });
    }
    get goLiveNote() { return (this.cash && this.cash.goLive) || ''; }

    // ---------- rings ----------
    ring(value, label, color, sub) {
        const v = Math.max(0, Math.min(100, Number(value) || 0));
        const r = 34, c = 2 * Math.PI * r;
        return { key: label, report: RING_REPORTS[label], label, sub, pct: Math.round(v) + '%', dash: `${(v / 100) * c} ${c}`, style: `stroke:${color}` };
    }
    get rings() {
        return [
            this.ring(this.rates.collection, 'Collection rate', '#3b82f6', 'Cash applied / billed'),
            this.ring(this.rates.current, 'AR current', '#22c55e', 'Open AR not yet due'),
            this.ring(this.rates.erpMatch, 'ERP match', '#f59e0b', 'Docs in sync with NetSuite')
        ];
    }
    get usageRings() {
        return [
            this.ring(this.rates.overage, 'Usage over commit', '#a855f7', 'Overage share of usage'),
            this.ring(this.rates.collection, 'Collection rate', '#3b82f6', 'Cash applied / billed')
        ];
    }
    get closeRings() { return [this.ring(this.rates.erpMatch, 'ERP match', '#f59e0b', 'Docs in sync with NetSuite')]; }

    // ---------- bars / lists ----------
    hbars(rows, color, extra) {
        const max = Math.max(1, ...rows.map((r) => Math.abs(r.value || 0)));
        return rows.map((r, i) => ({ ...r, uid: (r.key || r.recordId || '') + i, amount: SHORT(r.value), style: `width:${Math.max(2, Math.round((Math.abs(r.value || 0) / max) * 100))}%;background:${color}`, ...(extra ? extra(r) : {}) }));
    }
    get channelRows() {
        const arrBy = {}; this.channelArr.forEach((r) => { arrBy[r.key] = r.value; });
        return this.hbars(this.channelBillings, COLORS.subscription, (r) => ({ arr: SHORT(arrBy[r.key] || 0) }));
    }
    get topRows() { return this.hbars(this.topAccounts, COLORS.arr); }

    get bookingFilterOptions() { return [{ label: 'Waiting to bill', value: 'open' }, { label: 'Draft invoices', value: 'draft' }, { label: 'Partially invoiced', value: 'partial' }, { label: 'All orders', value: 'all' }]; }
    handleBookingFilter(e) { this.bookingFilter = e.detail.value; }
    get bookingRows() {
        const f = this.bookingFilter;
        return this.bookings.filter((b) => (f === 'all' || (f === 'open' ? b.status === 'Not invoiced' : f === 'draft' ? b.status === 'Draft invoice' : b.status === 'Partially invoiced'))
            && (this.bookingType === 'all' || (b.type || 'New business') === this.bookingType)).map((b) => {
            const pct = b.value ? Math.min(100, Math.round((b.value2 / b.value) * 100)) : 0;
            const t = b.type || 'New business';
            return { ...b, type: t, typeStyle: `background:${TYPE_COLORS[t] || '#94a3b8'}1f;color:${TYPE_COLORS[t] || '#475569'}`, booked: CUR.format(b.value), billed: CUR.format(b.value2), start: fmtDate(b.dt), first: fmtDate(b.dt2), lag: b.days === null || b.days === undefined ? '—' : b.days + 'd', pct: pct + '%', barStyle: `width:${pct}%`,
                pill: 'pill ' + (b.status === 'Fully invoiced' ? 'pill-ok' : b.status === 'Partially invoiced' || b.status === 'Draft invoice' ? 'pill-warn' : b.status === 'No billing' ? 'pill-muted' : 'pill-bad') };
        });
    }
    get hasBookingRows() { return this.bookingRows.length > 0; }

    get unbilledRows() { return this.unbilled.map((r, i) => ({ ...r, uid: 'u' + i, amount: CUR.format(r.value || 0), date: fmtDate(r.dt), pill: 'pill ' + (r.status === 'Overdue to bill' ? 'pill-bad' : 'pill-warn') })); }
    get unbilledTotal() { return CUR.format(this.unbilled.reduce((s, r) => s + (r.value || 0), 0)); }

    get agingBasisOptions() { return [{ label: 'Days past due', value: 'due' }, { label: 'Days since invoice', value: 'invoice' }]; }
    get agingByInvoice() { return this.agingBasis === 'invoice'; }
    handleAgingBasis(e) { this.agingBasis = e.detail.value; this.agingBucket = undefined; this.agingInvoices = []; }
    get agingBasisNote() { return this.agingByInvoice ? 'Aged by days since the invoice (transaction) date' : 'Aged by days past the due date'; }
    get agingRows() {
        const src = this.agingByInvoice ? this.agingInv : this.aging;
        const max = Math.max(1, ...src.map((r) => r.value || 0));
        return src.map((r) => ({ ...r, amount: CUR.format(r.value || 0), style: `height:${Math.max(4, Math.round(((r.value || 0) / max) * 140))}px;background:${AGE_COLORS[r.key] || '#94a3b8'}`, cls: 'col' + (this.agingBucket === r.key ? ' col-active' : '') }));
    }
    pickBucket(e) {
        this.agingBucket = e.currentTarget.dataset.key;
        const byInv = this.agingByInvoice;
        this.agingInvoices = this.agingAll.filter((a) => (byInv ? a.invoiceAgeBucket : a.bucket) === this.agingBucket).sort((a, b) => (byInv ? b.daysSinceInvoice - a.daysSinceInvoice : b.daysOverdue - a.daysOverdue))
            .map((a) => ({ recordId: a.invoiceId, accountId: a.accountId, label: a.invoiceNumber, sublabel: a.accountName, amount: CUR.format(a.open), due: fmtDate(a.dueDate), issued: fmtDate(a.invoiceDate), when: byInv ? 'issued ' + fmtDate(a.invoiceDate) : 'due ' + fmtDate(a.dueDate), days: byInv ? a.daysSinceInvoice : a.daysOverdue }));
    }
    get agingDaysLabel() { return this.agingByInvoice ? 'd old' : 'd late'; }
    downloadAging() {
        this.download('ar-aging-' + this.asOf + '.csv', ['Invoice', 'Account', 'Invoice date', 'Due date', 'Total', 'Paid', 'Credited', 'Open', 'Days past due', 'Due-date bucket', 'Days since invoice', 'Invoice-date bucket'],
            this.agingAll.map((a) => [a.invoiceNumber, a.accountName, a.invoiceDate, a.dueDate, a.total, a.paid, a.credited, a.open, a.daysOverdue, a.bucket, a.daysSinceInvoice, a.invoiceAgeBucket]));
    }
    get hasAgingInvoices() { return this.agingInvoices.length > 0; }

    get arrMoveRows() { return this.hbars(this.arrMove, '#22c55e', (r) => ({ style: `width:${Math.max(2, Math.round((Math.abs(r.value || 0) / Math.max(1, ...this.arrMove.map((x) => Math.abs(x.value || 0)))) * 100))}%;background:${(r.value || 0) < 0 ? '#ef4444' : '#22c55e'}` })); }
    get erpExceptionRows() { return this.erpRows.map((r, i) => ({ ...r, uid: 'e' + i, amount: CUR.format(r.value || 0), variance: CUR.format(r.value2 || 0) })); }
    get erpPeriodRows() {
        return this.erpPeriods.map((r) => {
            const d = (r.value || 0) - (r.value2 || 0);
            return { ...r, sf: CUR.format(r.value || 0), erp: CUR.format(r.value2 || 0), diff: CUR.format(d), cls: 'num ' + (Math.abs(d) > 0.005 ? 'bad' : 'ok') };
        });
    }
    get pendingCreditRows() { return this.pendingCredits.map((r, i) => ({ ...r, uid: 'pc' + i, amount: CUR.format(r.value || 0), start: fmtDate(r.dt), next: fmtDate(r.dt2) })); }
    get hasPendingCredits() { return this.pendingCredits.length > 0; }
    get creditWorkRows() {
        return this.pendingCreditRows.filter((r) => r.key === 'credit').map((r) => ({
            ...r,
            col1: r.type === 'Credit invoice' ? 'dated ' + r.start : r.type === 'Credit memo' ? 'posted ' + r.start : 'from ' + r.start,
            col2: r.type === 'Credit invoice' || r.type === 'Credit memo' ? '' : 'bills ' + r.next,
            pillCls: 'pill ' + (r.status === 'Needs approval' || r.status === 'Pending approval' ? 'pill-warn' : 'pill-ok')
        }));
    }
    get hasCreditWork() { return this.creditWorkRows.length > 0; }
    get futureRows() { return this.pendingCreditRows.filter((r) => r.key === 'future'); }
    get hasFuture() { return this.futureRows.length > 0; }
    get futureCount() { return this.futureRows.length; }
    get futureTotal() { return CUR.format(this.futureRows.reduce((s, r) => s + (r.value || 0), 0)); }
    get dashLinks() { return this.links.filter((l) => l.status === 'Dashboard'); }
    get folderLinks() { return this.links.filter((l) => l.status === 'Report folder').map((l) => ({ ...l, countLabel: l.count + ' reports' })); }

    // ---------- channel drill ----------
    get drillMetricOptions() { return [{ label: 'Billings', value: 'billings' }, { label: 'ARR', value: 'arr' }, { label: 'Open AR', value: 'openAr' }, { label: 'Bookings', value: 'bookings' }, { label: 'Backlog', value: 'backlog' }]; }
    async handleDrillMetric(e) { this.drillMetric = e.detail.value; await this.loadDrill(this.drillLevel); }
    async loadDrill(level) {
        this.drillLevel = level;
        this.drillRows = await getBreakdown({ metric: this.drillMetric, groupBy: level, channel: this.drillChannel, partnerId: this.drillPartner || null });
    }
    get drillBars() { return this.hbars(this.drillRows, COLORS.subscription, (r) => ({ sub: this.drillLevel === 'account' ? r.sublabel : r.count + (r.count === 1 ? ' account' : ' accounts') })); }
    get crumbs() {
        const c = [{ key: 'channel', label: 'All channels' }];
        if (this.drillChannel) c.push({ key: 'partner', label: this.drillChannel });
        if (this.drillLevel === 'account') c.push({ key: 'account', label: this.drillPartner ? this.partnerLabel : 'All accounts' });
        return c.map((x, i) => ({ ...x, last: i === c.length - 1 }));
    }
    get drillHint() { return { channel: 'Click a channel to see its partners', partner: 'Click a partner to see its customers', account: 'Click a customer to open its billing summary' }[this.drillLevel]; }
    async drillRow(e) {
        const { key, id, label } = e.currentTarget.dataset;
        if (this.drillLevel === 'channel') { this.drillChannel = key; await this.loadDrill('partner'); }
        else if (this.drillLevel === 'partner') { this.drillPartner = key === 'none' ? undefined : id; this.partnerLabel = label; await this.loadDrill('account'); }
        else { this.openAccount(id, label); }
    }
    async crumb(e) {
        const key = e.currentTarget.dataset.key;
        if (key === 'channel') { this.drillChannel = ''; this.drillPartner = undefined; await this.loadDrill('channel'); }
        else if (key === 'partner') { this.drillPartner = undefined; await this.loadDrill('partner'); }
    }

    // ---------- CSV download ----------
    download(name, headers, rows) {
        const csv = [headers, ...rows].map((r) => r.map(csvCell).join(',')).join('\n');
        const a = document.createElement('a');
        a.href = 'data:text/csv;charset=utf-8,' + encodeURIComponent(csv);
        a.download = name;
        a.style.display = 'none';
        this.template.querySelector('.app').appendChild(a);
        a.click();
        a.remove();
    }

    // ---------- accounting overview ----------
    get acctCards() {
        const s = this.series, k = (x) => this.kpi(x);
        const overdue = this.agingTotal - ((this.aging.find((b) => b.key === 'Current') || {}).value || 0);
        const nextRun = this.groups.filter((g) => g.nextBillingDate && g.nextBillingDate <= AdFinanceCockpit_today()).reduce((a, g) => a + (g.nextAmount || 0), 0);
        return [
            this.card('billings', 'Billed', k('billings').value, 'Posted invoices, net of tax', s.billed, COLORS.subscription, null, null, true),
            this.card('openAr', 'Open AR', this.agingTotal, (k('openAr').count || 0) + ' invoices with a balance', s.billed, '#ef4444', null, 'As of ' + this.todayLabel, true),
            this.card('overdue', 'Overdue', overdue, 'Past due date', s.billed, '#dc2626', null, 'As of ' + this.todayLabel),
            this.card('invNext', 'Ready for the next run', nextRun, 'Billing due today or earlier, by invoice group', s.billed, COLORS.services, null, 'As of ' + this.todayLabel),
            this.card('prebill', 'Draft invoices', k('prebill').value, (k('prebill').count || 0) + ' drafts awaiting posting', s.billed, COLORS.trueup),
            this.card('creditsPending', 'Credits to process', k('creditsPending').value, 'From amendments and cancellations', s.billed, '#ef4444')
        ];
    }
    get overviewAging() {
        const max = Math.max(1, ...this.aging.map((r) => r.value || 0));
        return this.aging.map((r) => ({ ...r, amount: SHORT(r.value || 0), style: `width:${Math.max(2, Math.round(((r.value || 0) / max) * 100))}%;background:${AGE_COLORS[r.key]}` }));
    }
    get attention() {
        const k = (x) => this.kpi(x);
        const items = [
            { key: 'unbilled', label: 'Overdue to bill', value: k('unbilled').value, count: k('unbilled').count, note: 'schedules past their billing date', report: 'FA Missing Billing: Overdue (90 days)', go: 'billing' },
            { key: 'prebill', label: 'Draft invoices to review', value: k('prebill').value, count: k('prebill').count, note: 'drafts awaiting posting', report: 'FA Pre-Bill: Draft Invoices', go: 'billing' },
            { key: 'creditsPending', label: 'Credits to process', value: k('creditsPending').value, count: null, note: 'negative billing from amendments', report: 'FA Credits to Process', go: 'credits' },
            { key: 'overdue', label: 'Overdue receivables', value: k('overdue').value, count: k('overdue').count, note: 'invoices past due', report: 'FA Open AR by Partner', go: 'receivables' },
            { key: 'erp', label: 'ERP sync exceptions', value: k('erp').value, count: k('erp').count, note: 'documents out of sync with NetSuite', report: 'FA ERP Sync Exceptions', go: 'close' }
        ];
        return items.filter((i) => Math.abs(i.value || 0) > 0.005).map((i) => ({ ...i, amount: CUR.format(i.value || 0), countLabel: i.count ? i.count + ' ' + i.note : i.note }));
    }
    goTo(e) { e.stopPropagation(); this.section = e.currentTarget.dataset.go; this.loadSection(); }

    // ---------- invoices & grouping ----------
    get invPeriodOptions() { return [{ label: 'This month', value: 'tm' }, { label: 'Last month', value: 'lm' }, { label: 'Last 90 days', value: '90d' }, { label: 'Last 12 months', value: '12m' }]; }
    get invStatusOptions() { return [{ label: 'Posted and draft', value: 'all' }, { label: 'Posted', value: 'Posted' }, { label: 'Draft', value: 'Draft' }, { label: 'With a balance', value: 'open' }]; }
    get typeOptions() { return [{ label: 'All order types', value: 'all' }, ...ORDER_TYPES.map((t) => ({ label: t, value: t }))]; }
    get invRange() {
        const n = new Date(), t = AdFinanceCockpit_today();
        if (this.invPeriod === 'tm') return [isoOf(new Date(n.getFullYear(), n.getMonth(), 1)), t];
        if (this.invPeriod === 'lm') return [isoOf(new Date(n.getFullYear(), n.getMonth() - 1, 1)), isoOf(new Date(n.getFullYear(), n.getMonth(), 0))];
        if (this.invPeriod === '90d') return [isoOf(new Date(n.getFullYear(), n.getMonth(), n.getDate() - 90)), t];
        return [isoOf(new Date(n.getFullYear() - 1, n.getMonth(), n.getDate() + 1)), t];
    }
    get invRangeLabel() { const r = this.invRange; return fmtDate(r[0]) + ' – ' + fmtDate(r[1]); }
    handleInvPeriod(e) { this.invPeriod = e.detail.value; this.loadSection(); }
    handleInvStatus(e) { this.invStatus = e.detail.value; }
    handleInvType(e) { this.invType = e.detail.value; }
    get invFiltered() {
        return this.invoices.filter((i) => (this.invStatus === 'all' || (this.invStatus === 'open' ? i.balance > 0.005 && i.status === 'Posted' : i.status === this.invStatus))
            && (this.invType === 'all' || (i.types || '').split(', ').includes(this.invType)));
    }
    get invRows() {
        return this.invFiltered.slice().sort((a, b) => (a.invoiceDate < b.invoiceDate ? 1 : -1)).map((i) => ({ ...i,
            date: fmtDate(i.invoiceDate), due: 'Due ' + fmtDate(i.dueDate), netF: CUR.format(i.net), totalF: CUR.format(i.total), balF: i.status === 'Draft' ? '—' : CUR.format(i.balance),
            pill: 'pill ' + (i.status === 'Draft' ? 'pill-warn' : i.balance > 0.005 ? 'pill-bad' : 'pill-ok'), statusLabel: i.status === 'Draft' ? 'Draft' : i.balance > 0.005 ? 'Open' : 'Paid',
            typePills: (i.types || '').split(', ').filter((t) => t).map((t) => ({ key: i.invoiceId + t, label: t, style: `background:${TYPE_COLORS[t] || '#94a3b8'}1f;color:${TYPE_COLORS[t] || '#475569'}` })),
            balCls: 'num' + (i.status !== 'Draft' && i.balance > 0.005 ? ' bad' : '') }));
    }
    get hasInvRows() { return this.invRows.length > 0; }
    get invCards() {
        const f = this.invFiltered;
        const sum = (fn) => f.reduce((a, i) => a + (fn(i) || 0), 0);
        const mixed = f.filter((i) => i.mixedTypes).length;
        const s = this.series;
        return [
            { ...this.card('invCount', 'Invoices', 0, this.invStatus === 'all' ? 'Posted and draft' : this.invStatus, s.billed, COLORS.subscription, null, this.invRangeLabel), value: String(f.length) },
            this.card('billings', 'Billed (net)', sum((i) => i.net), 'Before tax', s.billed, COLORS.subscription, null, this.invRangeLabel),
            this.card('openAr', 'Still open', sum((i) => (i.status === 'Posted' ? i.balance : 0)), 'Balance on these invoices', s.billed, '#ef4444', null, 'As of ' + this.todayLabel),
            { ...this.card('invNext', 'Mixed order types', 0, 'Invoices combining e.g. new business and an amendment', s.billed, COLORS.services, null, this.invRangeLabel), value: String(mixed) }
        ];
    }
    get typeSplit() {
        const tot = {}; ORDER_TYPES.forEach((t) => { tot[t] = 0; });
        this.invFiltered.forEach((i) => { const ts = (i.types || '').split(', ').filter((t) => t); ts.forEach((t) => { tot[t] = (Number(tot[t]) || 0) + (Number(i.net) || 0) / ts.length; }); });
        const max = Object.keys(tot).reduce((m, k) => Math.max(m, Math.abs(Number(tot[k]) || 0)), 1);
        return ORDER_TYPES.filter((t) => tot[t]).map((t) => ({ key: t, label: t, amount: SHORT(tot[t]), style: `width:${Math.max(2, Math.round((Math.abs(tot[t] || 0) / max) * 100))}%;background:${TYPE_COLORS[t]}` }));
    }
    get groupRows() {
        return this.groups.slice().sort((a, b) => (b.invoicesNextRun - a.invoicesNextRun) || ((a.nextBillingDate || '') < (b.nextBillingDate || '') ? -1 : 1)).map((g, i) => ({ ...g, uid: 'g' + i,
            next: fmtDate(g.nextBillingDate), nextF: CUR.format(g.nextAmount || 0), pendF: CUR.format(g.pending || 0),
            due: g.nextBillingDate && g.nextBillingDate <= AdFinanceCockpit_today(), dueCls: 'c-d' + (g.nextBillingDate && g.nextBillingDate <= AdFinanceCockpit_today() ? ' bad' : ''),
            splitCls: 'pill ' + (g.invoicesNextRun > 1 ? 'pill-warn' : 'pill-muted'), splitLabel: g.invoicesNextRun + (g.invoicesNextRun === 1 ? ' invoice' : ' invoices') }));
    }
    get groupSummary() {
        const accts = new Set(this.groups.map((g) => g.accountId)).size;
        const split = new Set(this.groups.filter((g) => g.invoicesNextRun > 1).map((g) => g.accountId)).size;
        return accts + ' accounts with billing ready · ' + this.groups.length + ' invoice groups · ' + split + ' accounts split across more than one invoice';
    }
    downloadInvoices() {
        this.download('invoice-register-' + this.invRange[0] + '-to-' + this.invRange[1] + '.csv', ['Invoice', 'Account', 'Status', 'Invoice date', 'Due date', 'Net', 'Total with tax', 'Balance', 'Lines', 'Invoice group', 'Orders', 'Order types'],
            this.invFiltered.map((i) => [i.invoiceNumber, i.accountName, i.status, i.invoiceDate, i.dueDate, i.net, i.total, i.balance, i.lines, i.invoiceGroup, i.orders, i.types]));
    }
    downloadGroups() {
        this.download('next-invoice-run-' + AdFinanceCockpit_today() + '.csv', ['Account', 'Invoice group', 'Group type', 'Schedules', 'Next billing date', 'Next amount', 'Pending', 'Invoices next run', 'Orders'],
            this.groups.map((g) => [g.accountName, g.invoiceGroup, g.groupType, g.schedules, g.nextBillingDate, g.nextAmount, g.pending, g.invoicesNextRun, g.orders]));
    }

    // ---------- billing forecast ----------
    get fcMonthsOptions() { return [{ label: 'Next 3 months', value: '3' }, { label: 'Next 6 months', value: '6' }, { label: 'Next 12 months', value: '12' }]; }
    get fcByOptions() { return [{ label: 'By account', value: 'account' }, { label: 'By product', value: 'product' }, { label: 'By type', value: 'kind' }]; }
    handleFcMonths(e) { this.fcMonths = e.detail.value; this.loadSection(); }
    handleFcBy(e) { this.fcBy = e.detail.value; }
    handleFcCatchUp(e) { this.fcCatchUp = e.target.checked; }
    get fcLines() { return ((this.fc && this.fc.lines) || []).filter((l) => this.fcCatchUp || l.kind !== 'Catch-up'); }
    get fcMonthKeys() { return (this.fc && this.fc.months) || []; }
    monthLabel(k) { const [y, m] = k.split('-'); return MON[Number(m) - 1] + ' ' + y.slice(2); }
    get fcHeaders() { return this.fcMonthKeys.map((k) => ({ key: k, label: this.monthLabel(k) })); }
    get fcPivot() {
        const by = this.fcBy, keys = this.fcMonthKeys, rows = {};
        this.fcLines.forEach((l) => {
            const k = by === 'account' ? l.accountName : by === 'product' ? (l.productName || '(no product)') : l.kind;
            if (!rows[k]) rows[k] = { key: k, id: by === 'account' ? l.accountId : null, m: {}, total: 0 };
            rows[k].m[l.month] = (rows[k].m[l.month] || 0) + l.amount; rows[k].total += l.amount;
        });
        const list = Object.values(rows).sort((a, b) => b.total - a.total);
        const top = list.slice(0, 20), rest = list.slice(20);
        if (rest.length) { const o = { key: rest.length + ' more', id: null, m: {}, total: 0 }; rest.forEach((r) => { keys.forEach((k) => { o.m[k] = (o.m[k] || 0) + (r.m[k] || 0); }); o.total += r.total; }); top.push(o); }
        return top.map((r) => ({ key: r.key, id: r.id, cells: keys.map((k) => ({ key: r.key + k, v: r.m[k] ? SHORT(r.m[k]) : '—' })), total: SHORT(r.total) }));
    }
    get fcTotals() { return this.fcMonthKeys.map((k) => ({ key: 't' + k, v: SHORT(this.fcLines.filter((l) => l.month === k).reduce((a, l) => a + l.amount, 0)) })); }
    get fcGrand() { return SHORT(this.fcLines.reduce((a, l) => a + l.amount, 0)); }
    get fcChart() {
        const keys = this.fcMonthKeys, kinds = ['Scheduled', 'Catch-up', 'Usage estimate'];
        const H = 170, W = 560, pad = 44, step = (W - pad) / Math.max(keys.length, 1), bw = Math.min(40, step - 14);
        const tot = keys.map((k) => this.fcLines.filter((l) => l.month === k).reduce((a, l) => a + l.amount, 0));
        const max = Math.max(1, ...tot);
        const bars = keys.map((k, i) => {
            const x = pad + i * step + (step - bw) / 2; let y = H;
            const segs = kinds.map((kd) => {
                const v = this.fcLines.filter((l) => l.month === k && l.kind === kd).reduce((a, l) => a + l.amount, 0);
                const h = (v / max) * (H - 12); y -= h;
                return { key: k + kd, x: x.toFixed(1), y: y.toFixed(1), w: bw.toFixed(1), h: Math.max(h, 0).toFixed(1), style: `fill:${KIND_COLORS[kd]}`, title: this.monthLabel(k) + ' ' + kd + ': ' + CUR.format(v) };
            }).filter((sg) => Number(sg.h) > 0);
            return { key: k, segs, cx: (x + bw / 2).toFixed(1), label: this.monthLabel(k), total: SHORT(tot[i]), totalY: Math.max(y - 5, 10).toFixed(1) };
        });
        const grid = [0.25, 0.5, 0.75, 1].map((f) => ({ key: 'fg' + f, y: (H - f * (H - 12)).toFixed(1), label: SHORT(max * f) }));
        return { bars, grid, viewBox: `0 0 ${W} ${H + 24}`, labelY: H + 16 };
    }
    get fcLegend() { return Object.keys(KIND_COLORS).filter((k) => this.fcCatchUp || k !== 'Catch-up').map((k) => ({ key: k, label: k, style: `background:${KIND_COLORS[k]}` })); }
    get fcCards() {
        const keys = this.fcMonthKeys, L = this.fcLines, sumM = (ks) => L.filter((l) => ks.includes(l.month)).reduce((a, l) => a + l.amount, 0);
        const all = (this.fc && this.fc.lines) || [];
        const catchUp = all.filter((l) => l.kind === 'Catch-up').reduce((a, l) => a + l.amount, 0);
        const s = this.series;
        const per = keys.length ? this.monthLabel(keys[0]) + ' – ' + this.monthLabel(keys[keys.length - 1]) : '';
        return [
            this.card('fcNext', 'Rest of this month', sumM(keys.slice(0, 1)), 'Scheduled' + (this.fcCatchUp ? ' + catch-up' : '') + ' + usage estimate', s.billed, COLORS.subscription, null, keys.length ? this.monthLabel(keys[0]) : ''),
            this.card('fcNext', 'Next 3 months', sumM(keys.slice(0, 3)), 'Expected billing', s.billed, COLORS.bookings, null, keys.length ? this.monthLabel(keys[0]) + ' – ' + this.monthLabel(keys[Math.min(2, keys.length - 1)]) : ''),
            this.card('fcHorizon', 'Forecast horizon', sumM(keys), keys.length + ' months', s.billed, COLORS.arr, null, per),
            this.card('fcCatch', 'Catch-up (past billing date)', catchUp, this.fcCatchUp ? 'Included in the forecast' : 'Not included: toggle to add', s.billed, COLORS.services, null, 'As of ' + fmtDate((this.fc && this.fc.asOf) || this.asOf))
        ];
    }
    downloadForecast() {
        this.download('billing-forecast-' + ((this.fc && this.fc.asOf) || this.asOf) + '.csv', ['Month', 'Bill date', 'Account', 'Product', 'Type', 'Amount', 'Invoice group', 'Order'],
            this.fcLines.map((l) => [l.month, l.billDate, l.accountName, l.productName, l.kind, l.amount, l.invoiceGroup, l.orderNumber]));
    }

    // ---------- credits & adjustments ----------
    get creditCards() {
        const s = this.series;
        return [
            this.card('creditsPending', 'Credits to process', this.kpi('creditsPending').value, 'Draft credits and credits on billed periods', s.billed, COLORS.trueup),
            this.card('credits', 'Credit memos issued', this.kpi('credits').value, 'Posted credit memos', s.billed, COLORS.services),
            this.card('writeoffs', 'Write-offs', this.kpi('writeoffs').value, 'Bad debt written off', s.billed, '#ef4444')
        ];
    }
    downloadCredits() {
        this.download('credits-to-process-' + AdFinanceCockpit_today() + '.csv', ['Account', 'Schedule', 'Starts', 'Next billing', 'Amount', 'Status'],
            this.pendingCredits.map((r) => [r.label, r.sublabel, r.dt, r.dt2, r.value, r.status]));
    }

    // ---------- bookings by order type ----------
    handleBookingType(e) { this.bookingType = e.detail.value; }
    get bookingTypeSplit() {
        const tot = {}, cnt = {};
        this.bookings.forEach((b) => { const t = b.type || 'New business'; tot[t] = (Number(tot[t]) || 0) + (Number(b.value) || 0); cnt[t] = (cnt[t] || 0) + 1; });
        const max = Object.keys(tot).reduce((m, k) => Math.max(m, Math.abs(Number(tot[k]) || 0)), 1);
        return ORDER_TYPES.filter((t) => cnt[t]).map((t) => ({ key: t, label: t, amount: SHORT(tot[t]), count: cnt[t] + (cnt[t] === 1 ? ' order' : ' orders'), style: `width:${Math.max(2, Math.round((Math.abs(tot[t] || 0) / max) * 100))}%;background:${TYPE_COLORS[t]}` }));
    }
    downloadBookings() {
        this.download('bookings-' + AdFinanceCockpit_today() + '.csv', ['Order', 'Account', 'Order type', 'Start', 'Booked', 'Invoiced', 'First invoice', 'Lag (days)', 'Status'],
            this.bookingRows.map((b) => [b.label, b.sublabel, b.type, b.dt, b.value, b.value2, b.dt2, b.days, b.status]));
    }
    downloadPlan() {
        this.download('cash-plan-' + this.asOf + '.csv', ['Month', 'Source', 'Billings', 'Billings budget', 'Cash', 'Cash budget', 'Cash last year', 'AR month-end'],
            this.cashMonths.map((m) => [m.label, m.source, m.isFuture ? m.billingsForecast : m.billings, m.billingsBudget, m.isFuture ? m.cashForecast : m.cash + (m.isCurrent ? m.cashForecast : 0), m.cashBudget, m.cashPriorYear, m.isFuture ? '' : m.ar]));
    }

    // ---------- account drawer ----------
    openAccountFromRow(e) { const { id, label } = e.currentTarget.dataset; if (id) this.openAccount(id, label); }
    openAccount(id, label) {
        this.drawerAccountId = id; this.drawerLabel = label; this.creditCheck = undefined;
        getCreditCheck({ accountId: id }).then((r) => { if (this.drawerAccountId === id) this.creditCheck = r; }).catch(() => {});
        // the drawer sits in the dashboard container; bring it into view if the page is scrolled
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        setTimeout(() => { const d = this.template.querySelector('.drawer'); if (d) d.scrollIntoView({ behavior: 'smooth', block: 'start' }); }, 50);
    }
    closeDrawer() { this.drawerAccountId = undefined; this.creditCheck = undefined; }
    creditCheck;
    get hasCreditCheck() { return this.creditCheck && this.creditCheck.rows && this.creditCheck.rows.length > 0; }
    get creditCheckRows() {
        return (this.creditCheck?.rows || []).map((c) => ({
            ...c, amount: CUR.format(c.value || 0),
            cls: 'cc-row ' + (c.key === 'credit' ? 'cc-credit' : 'cc-future'),
            pill: 'pill ' + (c.key === 'credit' ? 'pill-warn' : 'pill-ok')
        }));
    }
    get hasNextInvoice() { return this.creditCheck && this.creditCheck.nextDate && (this.creditCheck.nextLines || []).length > 0; }
    get nextInvoiceDate() { return this.creditCheck ? fmtDate(this.creditCheck.nextDate) : ''; }
    get nextInvoiceLines() { return (this.creditCheck?.nextLines || []).map((n) => ({ ...n, amount: CUR.format(n.value || 0), cls: n.key === 'neg' ? 'bad' : '' })).sort((a, b) => b.value - a.value); }
    get nextInvoiceTotal() { return this.creditCheck ? CUR.format(this.creditCheck.nextTotal || 0) : ''; }
    get drawerOpen() { return !!this.drawerAccountId; }

    openReport(e) {
        e.stopPropagation();
        const name = e.currentTarget.dataset.report;
        const id = this.reportIds[name];
        if (id) this[NavigationMixin.Navigate]({ type: 'standard__recordPage', attributes: { recordId: id, objectApiName: 'Report', actionName: 'view' } });
        else this[NavigationMixin.Navigate]({ type: 'standard__objectPage', attributes: { objectApiName: 'Report', actionName: 'home' } });
    }

    navigate(e) {
        e.stopPropagation();
        const id = e.currentTarget.dataset.id;
        if (id) this[NavigationMixin.Navigate]({ type: 'standard__recordPage', attributes: { recordId: id, actionName: 'view' } });
    }
}