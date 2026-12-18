import { LightningElement, api } from 'lwc';
import getWorkspace from '@salesforce/apex/QuoteGroupWorkspaceController.getWorkspace';
import createGroups from '@salesforce/apex/QuoteGroupWorkspaceController.createGroups';
import saveGroupLinkedRecords from '@salesforce/apex/QuoteGroupWorkspaceController.saveGroupLinkedRecords';
import assignNewLines from '@salesforce/apex/QuoteGroupWorkspaceController.assignNewLines';
import deleteGroup from '@salesforce/apex/QuoteGroupWorkspaceController.deleteGroup';
import getDefaultCatalogId from '@salesforce/apex/QuoteGroupWorkspaceController.getDefaultCatalogId';
import updateLines from '@salesforce/apex/QuoteGroupWorkspaceController.updateLines';
import recalc from '@salesforce/apex/QuoteGroupWorkspaceController.recalc';
import getReconfigureLaunch from '@salesforce/apex/QuoteGroupWorkspaceController.getReconfigureLaunch';
import commitReconfigured from '@salesforce/apex/QuoteGroupWorkspaceController.commitReconfigured';
import deleteLine from '@salesforce/apex/QuoteGroupWorkspaceController.deleteLine';
import RlmConfiguratorModal from 'c/rlmConfiguratorModal';
import LightningConfirm from 'lightning/confirm';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import { RefreshEvent } from 'lightning/refresh';

const ALL_LINES = 'all';
const UNGROUPED_SECTION = 'ungrouped';
const NUMBER_FIELDS = new Set(['quantity', 'salesPrice', 'discount']);

export default class QuoteGroupWorkspace extends LightningElement {
    @api recordId;

    groups = [];
    lines = [];
    linkedRecords = [];
    hasAccount = false;
    groupQuery = '';
    selectedKey = null;
    error;
    isLoading = true;
    isSaving = false;
    showAddModal = false;
    showEditModal = false;
    showCatalog = false;
    showDeleteConfirm = false;
    catalogInputs = [];
    existingLineIds = [];
    catalogClosing = false;
    addNames = '';
    addLinkedRecordIds = [];
    editLinkedRecordIds = [];
    _dirtyRows = {};
    _collapsedGroups = {};
    _onKeyDown;

    connectedCallback() {
        this._onKeyDown = this.handleKeyDown.bind(this);
        window.addEventListener('keydown', this._onKeyDown);
        this.loadWorkspace();
    }

    disconnectedCallback() {
        window.removeEventListener('keydown', this._onKeyDown);
    }

    get visibleGroups() {
        const query = (this.groupQuery || '').trim().toLowerCase();
        return this.groups
            .filter((group) => !query || (group.name || '').toLowerCase().includes(query))
            .map((group) => ({
                ...group,
                selected: group.id === this.selectedKey,
                rowClass:
                    group.id === this.selectedKey
                        ? 'group-button group-button_selected'
                        : 'group-button'
            }));
    }

    get visibleLines() {
        return this.visibleLinesFrom(this.filteredLines());
    }

    get hasVisibleLines() {
        return this.visibleLineCount > 0;
    }

    get hasPendingEdits() {
        return Object.keys(this._dirtyRows).length > 0;
    }

    get recalculateDisabled() {
        return this.isSaving;
    }

    get groupNetTotal() {
        const lines = this.filteredLines();
        if (!lines.length) {
            return '—';
        }
        const total = lines.reduce((sum, line) => sum + (Number(line.netTotalPrice) || 0), 0);
        return formatMoney(total, lines[0].currencyCode);
    }

    get visibleLineCount() {
        return this.filteredLines().length;
    }

    get allLineCount() {
        return this.lines.length;
    }

    get allLinesSelected() {
        return this.selectedKey === ALL_LINES;
    }

    get allLinesClass() {
        return this.allLinesSelected ? 'group-button group-button_selected' : 'group-button';
    }

    get lineSections() {
        if (!this.selectedKey) {
            return [];
        }
        if (this.selectedKey !== ALL_LINES) {
            return [
                {
                    key: 'flat',
                    showHeader: false,
                    showLines: true,
                    lines: this.visibleLines
                }
            ];
        }
        const sections = this.groups.map((group) =>
            this.sectionFor(
                group.id,
                group.name,
                this.lines.filter((line) => line.groupId === group.id)
            )
        );
        const ungrouped = this.lines.filter((line) => !line.groupId);
        if (ungrouped.length) {
            sections.push(this.sectionFor(UNGROUPED_SECTION, 'Ungrouped', ungrouped));
        }
        return sections;
    }

    get emptyMessage() {
        return this.allLinesSelected ? 'No quote lines on this quote.' : 'No quote lines in this group.';
    }

    get showPrompt() {
        return !this.isLoading && !this.selectedKey;
    }

    get showGrid() {
        return !this.isLoading && !!this.selectedKey;
    }

    get selectedGroup() {
        return this.groups.find((group) => group.id === this.selectedKey);
    }

    get selectedTitle() {
        if (this.selectedKey === ALL_LINES) {
            return 'All lines';
        }
        return this.selectedGroup ? this.selectedGroup.name : 'Group';
    }

    get showLinkedRecords() {
        return !!this.selectedGroup;
    }

    get showEditLinkedRecords() {
        return !!this.selectedGroup;
    }

    get showAddProducts() {
        return !!this.selectedGroup;
    }

    get linkedRecordSummary() {
        const names = (this.selectedGroup?.linkedRecords || []).map((linkedRecord) => linkedRecord.name);
        return names.length ? `LinkedRecords: ${names.join(', ')}` : 'No linked records.';
    }

    get linkedRecordOptions() {
        return this.linkedRecords.map((linkedRecord) => ({
            label: linkedRecord.name,
            value: linkedRecord.id
        }));
    }

    handleGroupQuery(event) {
        this.groupQuery = event.detail.value;
    }

    handleSelectGroup(event) {
        this.selectedKey = event.currentTarget.dataset.groupId;
    }

    handleGroupToggle(event) {
        const groupKey = event.currentTarget.dataset.group;
        this._collapsedGroups = {
            ...this._collapsedGroups,
            [groupKey]: !this._collapsedGroups[groupKey]
        };
    }

    handleCellEdit(event) {
        const lineId = event.target.dataset.line;
        const field = event.target.dataset.field;
        const line = this.lines.find((item) => item.id === lineId);
        if (!line || !field) {
            return;
        }
        const raw = event.detail && Object.hasOwn(event.detail, 'value') ? event.detail.value : event.target.value;
        const value = NUMBER_FIELDS.has(field) ? parseNumber(raw) : raw || null;
        const next = { ...(this._dirtyRows[lineId] || {}) };
        if (sameValue(line[field], value, field)) {
            delete next[field];
        } else {
            next[field] = value;
        }
        const dirtyRows = { ...this._dirtyRows };
        if (Object.keys(next).length === 0) {
            delete dirtyRows[lineId];
        } else {
            dirtyRows[lineId] = next;
        }
        this._dirtyRows = dirtyRows;
    }

    cancelEdits() {
        this._dirtyRows = {};
    }

    async saveEdits() {
        const edits = Object.entries(this._dirtyRows).map(([id, fields]) => ({
            id,
            ...fields
        }));
        this.isSaving = true;
        this.error = undefined;
        try {
            const workspace = await updateLines({
                quoteId: this.recordId,
                linesJson: JSON.stringify(edits)
            });
            this._dirtyRows = {};
            this.applyWorkspace(workspace, true);
        } catch (error) {
            this.error = reduceError(error);
        } finally {
            this.isSaving = false;
        }
    }

    async recalculate() {
        const edits = Object.entries(this._dirtyRows).map(([id, fields]) => ({
            id,
            ...fields
        }));
        this.isSaving = true;
        this.error = undefined;
        try {
            const workspace = edits.length
                ? await updateLines({
                      quoteId: this.recordId,
                      linesJson: JSON.stringify(edits)
                  })
                : await recalc({ quoteId: this.recordId });
            this._dirtyRows = {};
            this.applyWorkspace(workspace, true);
        } catch (error) {
            this.error = reduceError(error);
        } finally {
            this.isSaving = false;
        }
    }

    async handleRowAction(event) {
        const action = event.detail.value;
        const lineId = event.currentTarget.dataset.line;
        if (!lineId || this.isSaving) {
            return;
        }
        if (this.hasPendingEdits) {
            this.error = 'Save or cancel your line edits first.';
            return;
        }
        if (action === 'configure') {
            await this.configureLine(lineId);
        } else if (action === 'delete') {
            await this.deleteLineWithConfirm(lineId);
        }
    }

    async deleteLineWithConfirm(lineId) {
        const line = this.lines.find((item) => item.id === lineId);
        const name = (line && line.productName) || 'this line';
        const confirmed = await LightningConfirm.open({
            label: 'Delete Line',
            message: `Delete ${name} and any options configured under it?`,
            variant: 'header',
            theme: 'warning'
        });
        if (!confirmed) {
            return;
        }
        this.isSaving = true;
        this.error = undefined;
        try {
            const workspace = await deleteLine({ quoteId: this.recordId, lineId });
            this.applyWorkspace(workspace, true);
            this.dispatchEvent(
                new ShowToastEvent({ title: 'Line deleted', message: `${name} was removed.`, variant: 'success' })
            );
        } catch (error) {
            this.error = reduceError(error);
        } finally {
            this.isSaving = false;
        }
    }

    async configureLine(lineId) {
        this.isSaving = true;
        this.error = undefined;
        try {
            const launch = JSON.parse(await getReconfigureLaunch({ quoteId: this.recordId, lineId }));
            const result = await RlmConfiguratorModal.open({
                size: 'full',
                label: 'Product configurator',
                description: 'Product configurator',
                flowApiName: launch.flowApiName,
                configuratorContext: launch.configuratorContext
            });
            if (result && result.status === 'finished' && result.transactionContext) {
                const workspace = await commitReconfigured({
                    quoteId: this.recordId,
                    lineId,
                    transactionContextJson: JSON.stringify(result.transactionContext)
                });
                this.applyWorkspace(workspace, true);
            }
        } catch (error) {
            this.error = reduceError(error);
        } finally {
            this.isSaving = false;
        }
    }

    openAddModal() {
        this.addNames = '';
        this.addLinkedRecordIds = [];
        this.showEditModal = false;
        this.showAddModal = true;
    }

    openEditModal() {
        this.editLinkedRecordIds = (this.selectedGroup?.linkedRecords || []).map((linkedRecord) => linkedRecord.id);
        this.showAddModal = false;
        this.showEditModal = true;
    }

    closeModals() {
        this.showAddModal = false;
        this.showEditModal = false;
        this.showDeleteConfirm = false;
    }

    openDeleteConfirm() {
        this.showAddModal = false;
        this.showEditModal = false;
        this.showDeleteConfirm = true;
    }

    handleAddNames(event) {
        this.addNames = event.detail.value;
    }

    handleAddLinkedRecords(event) {
        this.addLinkedRecordIds = event.detail.value;
    }

    handleEditLinkedRecords(event) {
        this.editLinkedRecordIds = event.detail.value;
    }

    handleKeyDown(event) {
        if (event.key !== 'Escape') {
            return;
        }
        if (this.showCatalog) {
            this.finishCatalog();
            return;
        }
        this.closeModals();
    }

    async openCatalog() {
        this.existingLineIds = this.lines.map((line) => line.id);
        this.showAddModal = false;
        this.showEditModal = false;
        let defaultCatalogId;
        try {
            defaultCatalogId = await getDefaultCatalogId();
        } catch {
            defaultCatalogId = null;
        }
        const inputs = [
            { name: 'recordId', type: 'String', value: this.recordId },
            { name: 'objectApiName', type: 'String', value: 'Quote' },
            {
                name: 'discoverProductsContext',
                type: 'Apex',
                value: {
                    groupId: this.selectedKey,
                    groupName: this.selectedGroup ? this.selectedGroup.name : null,
                    groupIsRamped: false
                }
            }
        ];
        if (defaultCatalogId) {
            inputs.push({ name: 'defaultCatalog', type: 'String', value: defaultCatalogId });
        }
        this.catalogInputs = inputs;
        this.showCatalog = true;
    }

    handleCatalogStatus(event) {
        if (event.detail.status === 'FINISHED') {
            this.finishCatalog();
        }
    }

    async finishCatalog() {
        if (!this.showCatalog || this.catalogClosing) {
            return;
        }
        this.catalogClosing = true;
        this.showCatalog = false;
        this.error = undefined;
        try {
            const workspace = await assignNewLines({
                quoteId: this.recordId,
                groupId: this.selectedKey,
                existingLineIds: this.existingLineIds
            });
            this.applyWorkspace(workspace, true);
        } catch (error) {
            this.error = reduceError(error);
        } finally {
            this.catalogClosing = false;
        }
    }

    async handleCreateGroups() {
        const names = (this.addNames || '').split(/\r?\n/);
        const previousIds = new Set(this.groups.map((group) => group.id));
        this.isSaving = true;
        this.error = undefined;
        try {
            const workspace = await createGroups({
                quoteId: this.recordId,
                names,
                linkedRecordIds: this.addLinkedRecordIds
            });
            this.applyWorkspace(workspace, true);
            const created = (workspace.groups || []).find((group) => !previousIds.has(group.id));
            if (created) {
                this.selectedKey = created.id;
            }
            this.closeModals();
        } catch (error) {
            this.error = reduceError(error);
        } finally {
            this.isSaving = false;
        }
    }

    async handleDeleteGroup() {
        const groupId = this.selectedKey;
        this.isSaving = true;
        this.error = undefined;
        try {
            const workspace = await deleteGroup({ groupId });
            this.selectedKey = null;
            this.applyWorkspace(workspace, true);
            this.closeModals();
        } catch (error) {
            this.error = reduceError(error);
        } finally {
            this.isSaving = false;
        }
    }

    async handleSaveLinkedRecords() {
        this.isSaving = true;
        this.error = undefined;
        try {
            const workspace = await saveGroupLinkedRecords({
                groupId: this.selectedKey,
                linkedRecordIds: this.editLinkedRecordIds
            });
            this.applyWorkspace(workspace, true);
            this.closeModals();
        } catch (error) {
            this.error = reduceError(error);
        } finally {
            this.isSaving = false;
        }
    }

    async loadWorkspace() {
        this.isLoading = true;
        this.error = undefined;
        try {
            this.applyWorkspace(await getWorkspace({ quoteId: this.recordId }));
        } catch (error) {
            this.error = reduceError(error);
        } finally {
            this.isLoading = false;
        }
    }

    applyWorkspace(workspace, changed = false) {
        this.groups = workspace?.groups || [];
        this.lines = workspace?.lines || [];
        this.linkedRecords = workspace?.linkedRecords || [];
        this.hasAccount = workspace?.hasAccount === true;
        if (changed && this.recordId) {
            // Refresh the record header (Grand Total etc.) after a save; failures are non-fatal.
            notifyRecordUpdateAvailable([{ recordId: this.recordId }]).catch(() => {});
            this.dispatchEvent(new RefreshEvent());
        }
    }

    filteredLines() {
        if (!this.selectedKey) {
            return [];
        }
        if (this.selectedKey === ALL_LINES) {
            return this.lines;
        }
        return this.lines.filter((line) => line.groupId === this.selectedKey);
    }

    sectionFor(key, name, sourceLines) {
        const lines = this.visibleLinesFrom(sourceLines);
        const collapsed = this._collapsedGroups[key] === true;
        return {
            key,
            name,
            showHeader: true,
            showLines: !collapsed,
            lineCount: lines.length,
            netTotal: moneyForLines(lines),
            chevronIcon: collapsed ? 'utility:chevronright' : 'utility:chevrondown',
            lines
        };
    }

    visibleLinesFrom(sourceLines) {
        return sourceLines.map((line) => decorateLine(line, this._dirtyRows[line.id]));
    }
}

function decorateLine(line, dirtyFields) {
    const dirty = dirtyFields || {};
    const isDirty = Object.keys(dirty).length > 0;
    return {
        ...line,
        startDateVal: inputDate(valueOrOriginal('startDate', dirty, line)),
        endDateVal: inputDate(valueOrOriginal('endDate', dirty, line)),
        quantityVal: inputNumber(valueOrOriginal('quantity', dirty, line)),
        discountVal: inputNumber(valueOrOriginal('discount', dirty, line)),
        listPriceDisplay: formatMoney(line.listPrice, line.currencyCode),
        netUnitPriceDisplay: formatMoney(line.netUnitPrice, line.currencyCode),
        netTotalPriceDisplay: formatMoney(line.netTotalPrice, line.currencyCode),
        showActions: !line.isComponent,
        actionsLabel: `Actions for ${line.productName || 'line'}`,
        productClass: line.isComponent ? 'product product_component' : 'product',
        rowClass: isDirty ? 'line-row line-row_dirty' : 'line-row'
    };
}

function moneyForLines(lines) {
    if (!lines.length) {
        return '';
    }
    const total = lines.reduce((sum, line) => sum + (Number(line.netTotalPrice) || 0), 0);
    return formatMoney(total, lines[0].currencyCode);
}

function valueOrOriginal(field, dirty, line) {
    return Object.hasOwn(dirty, field) ? dirty[field] : line[field];
}

function inputDate(value) {
    if (!value) {
        return '';
    }
    return String(value).slice(0, 10);
}

function inputNumber(value) {
    if (value === null || value === undefined || value === '') {
        return null;
    }
    return value;
}

function parseNumber(value) {
    if (value === '' || value === null || value === undefined) {
        return null;
    }
    const parsed = Number(value);
    return Number.isNaN(parsed) ? null : parsed;
}

function sameValue(original, value, field) {
    if (NUMBER_FIELDS.has(field)) {
        if (original === null || original === undefined || original === '') {
            return value === null;
        }
        return Number(original) === value;
    }
    return inputDate(original) === inputDate(value);
}

function formatMoney(amount, currencyCode) {
    if (amount === null || amount === undefined || amount === '') {
        return '';
    }
    return new Intl.NumberFormat(undefined, {
        style: 'currency',
        currency: currencyCode || 'USD'
    }).format(amount);
}

function reduceError(error) {
    if (Array.isArray(error?.body)) {
        return error.body.map((item) => item.message).join(', ');
    }
    if (typeof error?.body?.message === 'string') {
        return error.body.message;
    }
    return error?.message || 'Something went wrong.';
}