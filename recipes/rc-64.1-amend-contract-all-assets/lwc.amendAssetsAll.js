import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { CloseActionScreenEvent } from 'lightning/actions';
import getAmendContext from '@salesforce/apex/AmendAllAssetsController.getAmendContext';
import createAmendment from '@salesforce/apex/AmendAllAssetsController.createAmendment';
import finishAmendment from '@salesforce/apex/AmendAllAssetsController.finishAmendment';

/**
 * Contract quick action "Amend Contract" (amend_assets_all): amends every eligible asset on the
 * contract into a new amendment quote, then opens it.
 */
export default class AmendAssetsAll extends NavigationMixin(LightningElement) {
    _recordId;
    ctx;
    amendDate;
    loading = true;
    working = false;
    error;

    @api
    get recordId() {
        return this._recordId;
    }
    set recordId(value) {
        this._recordId = value;
        if (value) {
            this.load();
        }
    }

    async load() {
        this.loading = true;
        this.error = undefined;
        try {
            this.ctx = await getAmendContext({ contractId: this._recordId });
            this.amendDate = this.ctx?.minDate;
        } catch (e) {
            this.error = this.message(e);
        } finally {
            this.loading = false;
        }
    }

    get ready() {
        return !this.loading && !!this.ctx;
    }

    get blockedReason() {
        return this.ctx?.reason;
    }

    get title() {
        return this.ctx?.contractNumber ? `Amend Contract · ${this.ctx.contractNumber}` : 'Amend Contract';
    }

    get assetSummary() {
        const n = this.ctx?.totalAssets || 0;
        return `This amendment will include ${n} ${n === 1 ? 'asset' : 'assets'}.`;
    }

    get productSummary() {
        const names = this.ctx?.sampleProducts || [];
        if (!names.length) {
            return '';
        }
        const more = (this.ctx?.totalAssets || 0) > names.length ? '…' : '';
        return `Includes ${names.join(', ')}${more}`;
    }

    get contractDates() {
        if (!this.ctx?.contractStart && !this.ctx?.contractEnd) {
            return '';
        }
        return `${this.ctx.contractStart || '—'} to ${this.ctx.contractEnd || '—'}`;
    }

    get createDisabled() {
        return this.working || !!this.blockedReason || !this.amendDate;
    }

    handleDate(event) {
        this.amendDate = event.target.value;
    }

    handleCancel() {
        this.dispatchEvent(new CloseActionScreenEvent());
    }

    async handleCreate() {
        const input = this.template.querySelector('lightning-input');
        if (input && !input.reportValidity()) {
            return;
        }
        this.working = true;
        this.error = undefined;
        try {
            const created = await createAmendment({ contractId: this._recordId, amendDate: this.amendDate });
            await finishAmendment({ quoteId: created.quoteId, amendDate: this.amendDate });
            this.dispatchEvent(new CloseActionScreenEvent());
            this[NavigationMixin.Navigate]({
                type: 'standard__recordPage',
                attributes: { recordId: created.quoteId, objectApiName: 'Quote', actionName: 'view' }
            });
        } catch (e) {
            this.error = this.message(e);
        } finally {
            this.working = false;
        }
    }

    message(e) {
        return e?.body?.message || e?.message || 'Something went wrong.';
    }
}
