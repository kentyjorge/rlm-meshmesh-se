import { LightningElement, api, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import { NavigationMixin } from 'lightning/navigation';
import getFilterOptions from '@salesforce/apex/RI_RevenueInsightsController.getFilterOptions';
import getRevenue from '@salesforce/apex/RI_RevenueInsightsController.getRevenue';
import getPipeline from '@salesforce/apex/RI_RevenueInsightsController.getPipeline';

const NO_PRODUCTS = 'No products yet';
const MOTIONS = [
    { key: 'newBusiness', label: 'New business', cls: 'kp-c-new', sign: 1 },
    { key: 'newProduct', label: 'New product', cls: 'kp-c-cross', sign: 1 },
    { key: 'expansion', label: 'More seats', cls: 'kp-c-exp', sign: 1 },
    { key: 'contraction', label: 'Contraction', cls: 'kp-c-contr', sign: -1 },
    { key: 'churn', label: 'Churn', cls: 'kp-c-churn', sign: -1 }
];
const CATEGORY_CLS = {
    'Initial Sale': 'kp-badge kp-badge-new',
    'Upsells': 'kp-badge kp-badge-exp',
    'Cross-Sells': 'kp-badge kp-badge-cross',
    'Downsells': 'kp-badge kp-badge-contr',
    'Cancellations': 'kp-badge kp-badge-churn'
};

const HEX = /^#?([0-9a-f]{6})$/i;
function hexToRgb(h) {
    const m = HEX.exec((h || '').trim());
    if (!m) return null;
    const v = parseInt(m[1], 16);
    return [(v >> 16) & 255, (v >> 8) & 255, v & 255];
}

function n(v) {
    return v === null || v === undefined || isNaN(v) ? 0 : Number(v);
}
export function fmtShort(v) {
    const x = n(v);
    const a = Math.abs(x);
    const sign = x < 0 ? '−' : '';
    if (a >= 1e9) return `${sign}$${(a / 1e9).toFixed(1)}B`;
    if (a >= 1e6) return `${sign}$${(a / 1e6).toFixed(2)}M`;
    if (a >= 1e3) return `${sign}$${(a / 1e3).toFixed(a >= 1e5 ? 0 : 1)}K`;
    return `${sign}$${a.toFixed(0)}`;
}
function signed(v) {
    return (n(v) > 0 ? '+' : '') + fmtShort(v);
}

export default class RiRevenueInsights extends NavigationMixin(LightningElement) {
    // ------------------------------------------------------------ brand (App Builder properties)
    @api dashboardTitle = 'ARR & SKU Insights';
    @api eyebrow = 'Revenue Cloud · Recurring revenue';
    @api subtitle = 'ARR and MRR from asset state periods · growth from asset actions · open pipeline';
    @api logoResourceName = '';      // static resource name, e.g. Acme_Logo (blank = no logo)
    @api accentColor = '';           // hex, e.g. #FEC62E (blank = neutral blue)
    @api darkColor = '';             // hex, e.g. #111111 (header band and headline text)
    @api productPanelSubtitle = 'Products on open quotes and opportunities';

    get logoUrl() {
        return this.logoResourceName ? `/resource/${this.logoResourceName}` : null;
    }
    get hasLogo() {
        return !!this.logoResourceName;
    }
    get brandStyle() {
        const s = [];
        const a = hexToRgb(this.accentColor);
        if (a) {
            s.push(`--ri-accent: rgb(${a.join(',')})`);
            s.push(`--ri-accent-soft: rgba(${a.join(',')}, 0.2)`);
            s.push(`--ri-accent-tint: rgba(${a.join(',')}, 0.1)`);
        }
        const d = hexToRgb(this.darkColor);
        if (d) s.push(`--ri-dark: rgb(${d.join(',')})`);
        return s.join('; ');
    }
    productCode = '';
    family = '';
    months = 12;
    metric = 'arr';

    filters;
    revenue;
    pipeline;
    error;
    wiredRevenue;
    wiredPipeline;

    monthOptions = [
        { label: 'Last 6 months', value: '6' },
        { label: 'Last 12 months', value: '12' },
        { label: 'Last 18 months', value: '18' },
        { label: 'Last 24 months', value: '24' }
    ];

    // ------------------------------------------------------------ data
    @wire(getFilterOptions)
    wiredFilters({ data, error }) {
        if (data) this.filters = data;
        if (error) this.error = this.msg(error);
    }

    @wire(getRevenue, { productCode: '$productCode', family: '$family', months: '$months' })
    wiredRev(result) {
        this.wiredRevenue = result;
        if (result.data) { this.revenue = result.data; this.error = undefined; }
        if (result.error) this.error = this.msg(result.error);
    }

    @wire(getPipeline, { productCode: '$productCode', family: '$family' })
    wiredPipe(result) {
        this.wiredPipeline = result;
        if (result.data) this.pipeline = result.data;
        if (result.error) this.error = this.msg(result.error);
    }

    msg(e) {
        return (e && e.body && e.body.message) || (e && e.message) || 'Unknown error';
    }

    get isLoading() {
        return !this.revenue || !this.pipeline;
    }

    // ------------------------------------------------------------ filters
    get productOptions() {
        const opts = [{ label: 'All products', value: '' }];
        (this.filters ? this.filters.products : []).forEach((o) => opts.push({ label: o.label, value: o.value }));
        return opts;
    }
    get familyOptions() {
        const opts = [{ label: 'All families', value: '' }];
        (this.filters ? this.filters.families : []).forEach((o) => opts.push({ label: o.label, value: o.value }));
        return opts;
    }
    get monthsValue() {
        return String(this.months);
    }
    get isArr() {
        return this.metric === 'arr';
    }
    get arrVariant() {
        return this.metric === 'arr' ? 'brand' : 'neutral';
    }
    get mrrVariant() {
        return this.metric === 'mrr' ? 'brand' : 'neutral';
    }
    get filterLabel() {
        const parts = [];
        if (this.productCode) {
            const p = this.productOptions.find((o) => o.value === this.productCode);
            parts.push(p ? p.label : this.productCode);
        }
        if (this.family) parts.push(this.family);
        return parts.length ? parts.join(' · ') : 'All products';
    }
    get hasFilter() {
        return !!(this.productCode || this.family);
    }
    handleProduct(e) { this.productCode = e.detail.value; }
    handleFamily(e) { this.family = e.detail.value; }
    handleMonths(e) { this.months = parseInt(e.detail.value, 10); }
    showArr() { this.metric = 'arr'; }
    showMrr() { this.metric = 'mrr'; }
    clearFilters() { this.productCode = ''; this.family = ''; }
    handleRefresh() {
        refreshApex(this.wiredRevenue);
        refreshApex(this.wiredPipeline);
    }
    handleProductClick(e) {
        const code = e.currentTarget.dataset.code;
        if (code) this.productCode = code === this.productCode ? '' : code;
    }
    openRecord(e) {
        const id = e.currentTarget.dataset.id;
        if (!id) return;
        this[NavigationMixin.Navigate]({ type: 'standard__recordPage', attributes: { recordId: id, actionName: 'view' } });
    }

    // ------------------------------------------------------------ KPIs
    get asOfLabel() {
        return this.revenue && this.revenue.asOf ? new Date(this.revenue.asOf + 'T00:00:00').toLocaleDateString(undefined, { day: 'numeric', month: 'short', year: 'numeric' }) : '';
    }
    get kpis() {
        const r = this.revenue || {};
        const p = this.pipeline || {};
        const yoy = r.yoyPct;
        return [
            { key: 'arr', label: 'Annual recurring revenue', value: fmtShort(r.arrNow), sub: `as of ${this.asOfLabel}`, cls: 'kp-kpi kp-kpi-hero' },
            { key: 'mrr', label: 'Monthly recurring revenue', value: fmtShort(r.mrrNow), sub: 'software subscriptions', cls: 'kp-kpi' },
            {
                key: 'yoy', label: 'ARR growth (YoY)',
                value: yoy === null || yoy === undefined ? 'New' : `${yoy > 0 ? '+' : ''}${yoy}%`,
                sub: `vs ${fmtShort(r.arrYearAgo)} a year ago`,
                cls: 'kp-kpi ' + (n(yoy) >= 0 ? 'kp-kpi-up' : 'kp-kpi-down')
            },
            { key: 'net', label: `Net new ARR (${this.months} mo)`, value: signed(r.netNewArr), sub: `from ${fmtShort(r.arrWindowStart)}`, cls: 'kp-kpi ' + (n(r.netNewArr) >= 0 ? 'kp-kpi-up' : 'kp-kpi-down') },
            { key: 'cust', label: 'Active customers', value: String(n(r.customers)), sub: 'with recurring revenue', cls: 'kp-kpi' },
            { key: 'pipe', label: 'Open pipeline', value: fmtShort(p.total), sub: `${n(p.openCount)} opps · ${fmtShort(p.weighted)} weighted`, cls: 'kp-kpi' }
        ];
    }

    // ------------------------------------------------------------ ARR trend (SVG)
    get trend() {
        const W = 640, H = 230, L = 58, R = 14, T = 18, B = 30;
        const s = (this.revenue && this.revenue.series) || [];
        const factor = this.isArr ? 1 : 1 / 12;
        const vals = s.map((p) => n(p.arr) * factor);
        const max = Math.max(1, ...vals) * 1.12;
        const pw = W - L - R, ph = H - T - B;
        const x = (i) => L + (s.length <= 1 ? pw / 2 : (pw * i) / (s.length - 1));
        const y = (v) => T + ph * (1 - v / max);
        const pts = vals.map((v, i) => `${x(i).toFixed(1)},${y(v).toFixed(1)}`);
        const line = pts.length ? 'M' + pts.join(' L') : '';
        const area = pts.length ? `${line} L${x(vals.length - 1).toFixed(1)},${(T + ph).toFixed(1)} L${x(0).toFixed(1)},${(T + ph).toFixed(1)} Z` : '';
        const grid = [0, 0.25, 0.5, 0.75, 1].map((f, i) => ({
            key: 'g' + i, y: (T + ph * (1 - f)).toFixed(1), label: fmtShort(max * f), ly: (T + ph * (1 - f) + 4).toFixed(1)
        }));
        const step = Math.max(1, Math.ceil(s.length / 7));
        const labels = s.map((p, i) => ({ key: 'l' + i, x: x(i).toFixed(1), label: p.label, show: i % step === 0 || i === s.length - 1 }))
            .filter((l) => l.show);
        const dots = vals.map((v, i) => ({
            key: 'd' + i, cx: x(i).toFixed(1), cy: y(v).toFixed(1),
            title: `${s[i].label}: ${fmtShort(v)} ${this.isArr ? 'ARR' : 'MRR'}`,
            last: i === vals.length - 1
        }));
        const lastV = vals.length ? vals[vals.length - 1] : 0;
        return {
            viewBox: `0 0 ${W} ${H}`, line, area, grid, labels, dots, left: L, right: W - R, baseY: (T + ph).toFixed(1),
            endLabel: fmtShort(lastV), endX: (x(vals.length - 1) - 6).toFixed(1), endY: (y(lastV) - 10).toFixed(1)
        };
    }

    // ------------------------------------------------------------ growth by motion (stacked SVG)
    get growth() {
        const W = 640, H = 240, L = 58, R = 14, T = 16, B = 30;
        const s = ((this.revenue && this.revenue.series) || []).slice(1);
        const factor = this.isArr ? 12 : 1;
        let maxPos = 1, maxNeg = 0;
        s.forEach((p) => {
            const pos = n(p.newBusiness) + n(p.newProduct) + n(p.expansion);
            const neg = n(p.contraction) + n(p.churn);
            maxPos = Math.max(maxPos, pos * factor);
            maxNeg = Math.min(maxNeg, neg * factor);
        });
        maxPos *= 1.1; maxNeg *= 1.1;
        const pw = W - L - R, ph = H - T - B;
        const span = maxPos - maxNeg;
        const zeroY = T + ph * (maxPos / span);
        const scale = (v) => (ph * Math.abs(v)) / span;
        const slot = s.length ? pw / s.length : pw;
        const bw = Math.max(6, slot * 0.6);
        const bars = [];
        const step = Math.max(1, Math.ceil(s.length / 7));
        s.forEach((p, i) => {
            const x0 = L + slot * i + (slot - bw) / 2;
            let up = zeroY, down = zeroY;
            MOTIONS.forEach((m) => {
                const v = n(p[m.key]) * factor;
                if (!v) return;
                const h = Math.max(1.5, scale(v));
                let y;
                if (m.sign > 0) { up -= h; y = up; } else { y = down; down += h; }
                bars.push({ key: `${i}-${m.key}`, x: x0.toFixed(1), y: y.toFixed(1), w: bw.toFixed(1), h: h.toFixed(1), cls: m.cls, title: `${p.label} · ${m.label}: ${signed(v)}` });
            });
        });
        const labels = s.map((p, i) => ({ key: 'gl' + i, x: (L + slot * i + slot / 2).toFixed(1), label: p.label, show: i % step === 0 || i === s.length - 1 }))
            .filter((l) => l.show);
        const ticks = [];
        [maxPos, maxPos / 2, 0, maxNeg / 2, maxNeg].forEach((v) => {
            const ty = zeroY - (v >= 0 ? scale(v) : -scale(v));
            if (ticks.some((t) => Math.abs(t.yNum - ty) < 14)) return;   // keep labels readable
            ticks.push({ key: 'gt' + ticks.length, yNum: ty, y: ty.toFixed(1), ly: (ty + 4).toFixed(1), label: fmtShort(v) });
        });
        return { viewBox: `0 0 ${W} ${H}`, bars, labels, ticks, zeroY: zeroY.toFixed(1), left: L, right: W - R, hasData: bars.length > 0 };
    }
    get legend() {
        return MOTIONS.map((m) => ({ key: m.key, label: m.label, cls: 'kp-swatch ' + m.cls }));
    }

    // ------------------------------------------------------------ ARR bridge (waterfall, CSS)
    get bridge() {
        const r = this.revenue || {};
        const start = n(r.arrWindowStart);
        const steps = [
            { key: 'nb', label: 'New business', v: n(r.bridgeNewBusiness), cls: 'kp-wf-bar kp-c-new' },
            { key: 'np', label: 'New product', v: n(r.bridgeNewProduct), cls: 'kp-wf-bar kp-c-cross' },
            { key: 'ex', label: 'More seats', v: n(r.bridgeExpansion), cls: 'kp-wf-bar kp-c-exp' },
            { key: 'co', label: 'Contraction', v: n(r.bridgeContraction), cls: 'kp-wf-bar kp-c-contr' },
            { key: 'ch', label: 'Churn', v: n(r.bridgeChurn), cls: 'kp-wf-bar kp-c-churn' }
        ];
        let running = start;
        const rows = [{ key: 'start', label: `Starting ARR`, from: 0, to: start, value: fmtShort(start), cls: 'kp-wf-bar kp-c-total' }];
        steps.forEach((st) => {
            rows.push({ key: st.key, label: st.label, from: running, to: running + st.v, value: signed(st.v), cls: st.cls });
            running += st.v;
        });
        rows.push({ key: 'end', label: 'Ending ARR', from: 0, to: running, value: fmtShort(running), cls: 'kp-wf-bar kp-c-end' });
        const max = Math.max(1, ...rows.map((x) => Math.max(x.from, x.to)));
        return rows.map((x) => {
            const lo = Math.min(x.from, x.to), hi = Math.max(x.from, x.to);
            const width = hi > lo ? Math.max(0.6, ((hi - lo) / max) * 100) : 0;
            return { ...x, style: `left:${((lo / max) * 100).toFixed(2)}%;width:${width.toFixed(2)}%` };
        });
    }

    // ------------------------------------------------------------ products with most growth
    get topProducts() {
        const list = (this.revenue && this.revenue.topProducts) || [];
        const max = Math.max(1, ...list.map((p) => Math.abs(n(p.changeArr))));
        return list.map((p) => ({
            key: p.productCode,
            code: p.productCode,
            name: p.productName,
            change: signed(p.changeArr),
            pct: p.growthPct === null || p.growthPct === undefined ? 'New' : `${p.growthPct > 0 ? '+' : ''}${p.growthPct}%`,
            endArr: fmtShort(p.endArr),
            style: `width:${Math.max(2, (Math.abs(n(p.changeArr)) / max) * 100).toFixed(1)}%`,
            barCls: n(p.changeArr) >= 0 ? 'kp-hbar-fill kp-up' : 'kp-hbar-fill kp-down',
            rowCls: 'kp-hbar-row kp-clickable' + (p.productCode === this.productCode ? ' kp-selected' : '')
        }));
    }
    get hasTopProducts() {
        return this.topProducts.length > 0;
    }

    // ------------------------------------------------------------ pipeline
    get stageBars() {
        const list = (this.pipeline && this.pipeline.byStage) || [];
        const max = Math.max(1, ...list.map((b) => n(b.amount)));
        return list.map((b, i) => ({
            key: 's' + i, label: b.label, value: fmtShort(b.amount), count: `${b.count} opp${b.count === 1 ? '' : 's'}`,
            style: `width:${Math.max(2, (n(b.amount) / max) * 100).toFixed(1)}%`
        }));
    }
    get productPipeBars() {
        const list = ((this.pipeline && this.pipeline.byProduct) || []).filter((b) => b.label !== NO_PRODUCTS);
        const max = Math.max(1, ...list.map((b) => n(b.amount)));
        return list.slice(0, 10).map((b, i) => ({
            key: 'p' + i, label: b.label, value: fmtShort(b.amount),
            style: `width:${Math.max(2, (n(b.amount) / max) * 100).toFixed(1)}%`
        }));
    }
    get hasProductPipe() {
        return this.productPipeBars.length > 0;
    }
    get productPipeTotal() {
        return fmtShort(((this.pipeline && this.pipeline.byProduct) || []).filter((b) => b.label !== NO_PRODUCTS).reduce((t, b) => t + n(b.amount), 0));
    }
    get noProductsNote() {
        const b = ((this.pipeline && this.pipeline.byProduct) || []).find((x) => x.label === NO_PRODUCTS);
        return b ? `${fmtShort(b.amount)} of open pipeline has no products yet` : null;
    }
    get topOpps() {
        return ((this.pipeline && this.pipeline.topOpps) || []).map((o) => ({
            ...o, value: fmtShort(o.amount), close: o.closeDate ? new Date(o.closeDate + 'T00:00:00').toLocaleDateString(undefined, { month: 'short', year: 'numeric' }) : ''
        }));
    }

    // ------------------------------------------------------------ asset actions
    get actions() {
        return ((this.revenue && this.revenue.actions) || []).map((a) => ({
            ...a,
            arr: signed(a.arrChange),
            qty: a.quantityChange === null || a.quantityChange === undefined ? '' : (a.quantityChange > 0 ? '+' : '') + a.quantityChange,
            badge: CATEGORY_CLS[a.category] || 'kp-badge',
            motionLabel: a.category === 'Cancellations' ? 'Churn' : (a.motion && a.motion !== 'Other' ? a.motion : a.category),
            arrCls: n(a.arrChange) >= 0 ? 'kp-num kp-up' : 'kp-num kp-down'
        }));
    }
    get hasActions() {
        return this.actions.length > 0;
    }
    get actionSummary() {
        const m = (this.revenue && this.revenue.actionArrByCategory) || {};
        return Object.keys(m).map((k) => ({ key: k, label: k, value: signed(m[k]), cls: CATEGORY_CLS[k] || 'kp-badge' }));
    }
}
