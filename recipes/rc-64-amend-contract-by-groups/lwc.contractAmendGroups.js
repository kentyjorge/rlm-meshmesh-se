import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { CloseActionScreenEvent } from 'lightning/actions';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getAmendContext from '@salesforce/apex/ContractAmendController.getAmendContext';
import createAmendment from '@salesforce/apex/ContractAmendController.createAmendment';
import finishAmendment from '@salesforce/apex/ContractAmendController.finishAmendment';

const ALL = 'ALL';
const GROUPS = 'GROUPS';

export default class ContractAmendGroups extends NavigationMixin(LightningElement) {
    _recordId;
    ctx;
    scope = ALL;
    step = 'scope';
    selectedGroupIds = [];
    groupQuery = '';
    amendDate;
    isLoading = true;
    isCreating = false;
    progressText = '';
    error;

    @api
    get recordId() {
        return this._recordId;
    }
    set recordId(value) {
        const changed = value && value !== this._recordId;
        this._recordId = value;
        if (changed) {
            this.load();
        }
    }

    async load() {
        this.isLoading = true;
        this.error = undefined;
        try {
            this.ctx = await getAmendContext({ contractId: this._recordId });
            this.amendDate = this.ctx.minDate;
            if (!this.ctx.groups || this.ctx.groups.length === 0) {
                this.scope = ALL;
            }
        } catch (e) {
            this.error = reduceError(e);
        } finally {
            this.isLoading = false;
        }
    }

    // ---------- step state ----------

    get currentStep() {
        return this.step;
    }
    get isScopeStep() {
        return this.step === 'scope';
    }
    get isGroupStep() {
        return this.step === 'groups';
    }
    get isReviewStep() {
        return this.step === 'review' && !this.isLoading && !this.isCreating && !this.blockedReason;
    }
    get isAllScope() {
        return this.scope === ALL;
    }
    get isGroupScope() {
        return this.scope === GROUPS;
    }
    get blockedReason() {
        return this.ctx && this.ctx.reason ? this.ctx.reason : null;
    }
    get noGroups() {
        return !this.ctx || !this.ctx.groups || this.ctx.groups.length === 0;
    }
    get showBack() {
        return !this.isScopeStep && !this.isLoading && !this.blockedReason;
    }
    get showNext() {
        return !this.isReviewStep && this.step !== 'review' && !this.isLoading && !this.blockedReason && !!this.ctx;
    }
    get nextDisabled() {
        return this.isGroupStep && this.selectedGroupIds.length === 0;
    }
    get createDisabled() {
        return this.isCreating || !this.amendDate;
    }

    handleScope(event) {
        this.scope = event.currentTarget.dataset.scope;
    }

    handleNext() {
        this.error = undefined;
        if (this.isScopeStep) {
            this.step = this.isGroupScope ? 'groups' : 'review';
        } else if (this.isGroupStep) {
            this.step = 'review';
        }
    }

    handleBack() {
        this.error = undefined;
        if (this.step === 'review') {
            this.step = this.isGroupScope ? 'groups' : 'scope';
        } else if (this.isGroupStep) {
            this.step = 'scope';
        }
    }

    handleCancel() {
        this.dispatchEvent(new CloseActionScreenEvent());
    }

    // ---------- scope cards ----------

    get allCardClass() {
        return this.isAllScope ? 'option option_selected' : 'option';
    }
    get groupsCardClass() {
        return this.isGroupScope ? 'option option_selected' : 'option';
    }
    get allSummary() {
        if (!this.ctx) {
            return '';
        }
        const assets = plural(this.ctx.totalAssets, 'asset');
        const groups = plural((this.ctx.groups || []).length, 'group');
        const extra = this.ctx.ungroupedAssets ? `, plus ${plural(this.ctx.ungroupedAssets, 'asset')} not in a group` : '';
        return `${assets} in ${groups}${extra}. Everything on the contract is included.`;
    }
    get groupsSummary() {
        return this.noGroups ? 'This contract has no asset groups.' : 'Choose which asset groups to include.';
    }

    // ---------- groups ----------

    get groupRows() {
        const q = (this.groupQuery || '').trim().toLowerCase();
        const chosen = new Set(this.selectedGroupIds);
        return (this.ctx?.groups || [])
            .filter((g) => !q || (g.name || '').toLowerCase().includes(q))
            .map((g) => {
                const on = chosen.has(g.id);
                const props = g.properties || [];
                return {
                    ...g,
                    rowClass: on ? 'group-row group-row_selected' : 'group-row',
                    icon: on ? 'utility:check' : 'utility:add',
                    assetLabel: `· ${plural(g.assetCount, 'asset')}`,
                    propertyLabel: props.length
                        ? `Linked: ${props.slice(0, 3).join(', ')}${props.length > 3 ? '…' : ''}`
                        : '',
                    productLabel: (g.productNames || []).length ? `Includes ${g.productNames.join(', ')}${g.assetCount > 3 ? '…' : ''}` : ''
                };
            });
    }

    handleGroupQuery(event) {
        this.groupQuery = event.target.value || '';
    }

    handleToggleGroup(event) {
        const id = event.currentTarget.dataset.id;
        const set = new Set(this.selectedGroupIds);
        if (set.has(id)) {
            set.delete(id);
        } else {
            set.add(id);
        }
        this.selectedGroupIds = [...set];
    }

    handleSelectAll() {
        const set = new Set(this.selectedGroupIds);
        this.groupRows.forEach((g) => set.add(g.id));
        this.selectedGroupIds = [...set];
    }

    handleClear() {
        this.selectedGroupIds = [];
    }

    get selectedGroups() {
        const chosen = new Set(this.selectedGroupIds);
        return (this.ctx?.groups || []).filter((g) => chosen.has(g.id));
    }

    get selectedAssetCount() {
        return this.selectedGroups.reduce((sum, g) => sum + (g.assetCount || 0), 0);
    }

    get groupSelectionSummary() {
        const n = this.selectedGroupIds.length;
        return n ? `${plural(n, 'group')} · ${plural(this.selectedAssetCount, 'asset')} selected` : 'Select at least one group.';
    }

    get hasUngrouped() {
        return !!(this.ctx && this.ctx.ungroupedAssets);
    }

    get ungroupedNote() {
        return `${plural(this.ctx.ungroupedAssets, 'asset')} ${this.ctx.ungroupedAssets === 1 ? "isn't" : "aren't"} in a group and ${this.ctx.ungroupedAssets === 1 ? 'is' : 'are'} only included with All related assets.`;
    }

    // ---------- review ----------

    handleDate(event) {
        this.amendDate = event.target.value;
    }

    get dateRangeMessage() {
        if (!this.ctx) {
            return '';
        }
        return `Choose a date between ${formatDate(this.ctx.minDate)} and ${formatDate(this.ctx.maxDate)}.`;
    }

    get reviewTitle() {
        if (this.isAllScope) {
            return `All related assets: ${plural(this.ctx.totalAssets, 'asset')}`;
        }
        return `${plural(this.selectedGroupIds.length, 'asset group')}: ${plural(this.selectedAssetCount, 'asset')}`;
    }

    get reviewSub() {
        const groups = this.isAllScope ? (this.ctx.groups || []).length : this.selectedGroupIds.length;
        return `A new amendment quote is created for contract ${this.ctx.contractNumber} with ${plural(groups, 'group')} rebuilt from the contract.`;
    }

    get reviewGroupNames() {
        if (!this.isGroupScope) {
            return '';
        }
        return this.selectedGroups.map((g) => g.name).join(', ');
    }

    // ---------- create ----------

    async handleCreate() {
        if (this.createDisabled) {
            return;
        }
        const input = this.template.querySelector('lightning-input[type="date"]');
        if (input && !input.reportValidity()) {
            return;
        }
        const amendDate = this.amendDate;
        this.error = undefined;
        this.isCreating = true;
        this.progressText = 'Creating the amendment… this usually takes about 10 seconds.';
        try {
            const created = await createAmendment({
                contractId: this._recordId,
                scope: this.scope,
                groupIds: this.isGroupScope ? this.selectedGroupIds : [],
                amendDate
            });
            this.progressText = 'Rebuilding asset groups on the quote…';
            let finished;
            try {
                finished = await finishAmendment({ quoteId: created.quoteId, amendDate });
            } catch (e) {
                finished = null;
            }
            const lines = finished ? finished.lineCount : created.assetCount;
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Amendment created',
                    message: `${plural(created.assetCount, 'asset')} in ${plural(finished ? finished.groupCount : created.groupCount, 'group')} (${plural(lines, 'line')}).`,
                    variant: 'success'
                })
            );
            this.dispatchEvent(new CloseActionScreenEvent());
            this[NavigationMixin.Navigate]({
                type: 'standard__recordPage',
                attributes: { recordId: created.quoteId, objectApiName: 'Quote', actionName: 'view' }
            });
        } catch (e) {
            this.error = reduceError(e);
            this.isCreating = false;
        }
    }
}

function plural(n, one, many) {
    const count = n || 0;
    return `${count} ${count === 1 ? one : many || `${one}s`}`;
}

function formatDate(value) {
    if (!value) {
        return '';
    }
    const [y, m, d] = String(value).split('-').map(Number);
    return new Intl.DateTimeFormat('en-US', { month: 'short', day: 'numeric', year: 'numeric', timeZone: 'UTC' }).format(
        new Date(Date.UTC(y, m - 1, d))
    );
}

function reduceError(error) {
    if (!error) {
        return 'Something went wrong.';
    }
    if (Array.isArray(error.body)) {
        return error.body.map((e) => e.message).join(', ');
    }
    if (error.body && error.body.message) {
        return error.body.message;
    }
    return error.message || 'Something went wrong.';
}