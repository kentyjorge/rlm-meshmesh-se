/**
 * Quote-or-Order abstraction for the discovery add paths. load(recordId) infers the object from the
 * Id prefix, reads the header (WITH USER_MODE) and returns the facts the graph builder and the
 * configurator launch need, plus the per-object schema map (line/group/attribute/relationship object
 * and field names), so callers never branch on Quote vs Order themselves.
 *
 * Order schema verified live on 264 (OrderItem start = ServiceDate, billing frequency = BillingFrequency2).
 */
public with sharing class RLM_SalesTransactionHeader {
    public class HeaderException extends Exception {}

    /** Per-object schema names used to assemble PST graphs. */
    public class TrxnSchema {
        public String objectApiName;
        public String lineObject;
        public String lineHeaderField;
        public String groupObject;
        public String lineGroupField;
        public String groupParentField;
        public String lineStartField;
        public String lineBillingFrequencyField;
        public String attributeObject;
        public String attributeLineField;
        public String relationshipObject;
        public String relMainField;
        public String relAssociatedField;
        public String relRootField;
        public String relHeaderField;
        public String relTypeField;
        public String relComponentField;
        public String relPricingField;
        public String originType;
        public String businessObjectType;
    }

    public Id recordId;
    public String objectApiName;
    public String name;
    public Id pricebook2Id;
    public Boolean pricebookDefaulted = false;
    public String currencyCode;
    public Id accountId;
    public String status;
    public String calculationStatus;
    public Date defaultStartDate;
    public Boolean isEditable = true;
    public String notEditableReason;
    public TrxnSchema schema;

    /** Calculation states during which the platform is still working on the transaction. */
    private static final Set<String> IN_PROGRESS = new Set<String>{
        'TaxCalculationInProcess', 'PriceCalculationQueued', 'PriceCalculationInProgress', 'Saving',
        'ConfigurationInProgress', 'ReconciliationInProgress', 'QueuedForConfiguration',
        'QueuedForPricingAndSaving', 'QueuedForPricing', 'QueuedForSaving', 'ImportQLIInProgress',
        'ContextHydrationInProgress', 'QueuedForARC', 'ARCInProgress', 'QueuedForClone', 'CloneInProgress',
        'TaxCalculationWaiting'
    };

    public static RLM_SalesTransactionHeader load(Id recordId) {
        if (recordId == null) {
            throw new HeaderException('A Quote or Order id is required.');
        }
        Schema.SObjectType t = recordId.getSobjectType();
        if (t == Quote.getSObjectType()) {
            return loadQuote(recordId);
        }
        if (t == Order.getSObjectType()) {
            return loadOrder(recordId);
        }
        throw new HeaderException('Unsupported object: only Quote and Order are supported.');
    }

    /** True while the platform is calculating/saving the transaction. */
    public static Boolean isInProgress(String calculationStatus) {
        return calculationStatus != null && IN_PROGRESS.contains(calculationStatus);
    }

    public static TrxnSchema schemaFor(String objectApiName) {
        TrxnSchema s = new TrxnSchema();
        s.objectApiName = objectApiName;
        if ('Order'.equals(objectApiName)) {
            s.lineObject = 'OrderItem';
            s.lineHeaderField = 'OrderId';
            s.groupObject = 'OrderItemGroup';
            s.lineGroupField = 'OrderItemGroupId';
            s.groupParentField = 'ParentOrderItemGroupId';
            s.lineStartField = 'ServiceDate';
            s.lineBillingFrequencyField = 'BillingFrequency2';
            s.attributeObject = 'OrderItemAttribute';
            s.attributeLineField = 'OrderItemId';
            s.relationshipObject = 'OrderItemRelationship';
            s.relMainField = 'MainOrderItemId';
            s.relAssociatedField = 'AssociatedOrderItemId';
            s.relRootField = 'RootOrderItemId';
            s.relHeaderField = 'OrderId';
            s.relTypeField = 'ProductRelationshipTypeId';
            s.relComponentField = 'ProductRelatedComponentId';
            s.relPricingField = 'AssociatedOrderItemPricing';
            s.originType = 'Order';
            s.businessObjectType = 'OrderItem';
        } else {
            s.lineObject = 'QuoteLineItem';
            s.lineHeaderField = 'QuoteId';
            s.groupObject = 'QuoteLineGroup';
            s.lineGroupField = 'QuoteLineGroupId';
            s.groupParentField = 'ParentQuoteLineGroupId';
            s.lineStartField = 'StartDate';
            s.lineBillingFrequencyField = 'BillingFrequency';
            s.attributeObject = 'QuoteLineItemAttribute';
            s.attributeLineField = 'QuoteLineItemId';
            s.relationshipObject = 'QuoteLineRelationship';
            s.relMainField = 'MainQuoteLineId';
            s.relAssociatedField = 'AssociatedQuoteLineId';
            s.relRootField = 'RootQuoteLineId';
            s.relHeaderField = 'QuoteId';
            s.relTypeField = 'ProductRelationshipTypeId';
            s.relComponentField = 'ProductRelatedComponentId';
            s.relPricingField = 'AssociatedQuoteLinePricing';
            s.originType = 'Quote';
            s.businessObjectType = 'QuoteLineItem';
        }
        return s;
    }

    // ---------- loaders ----------

    private static RLM_SalesTransactionHeader loadQuote(Id recordId) {
        String soql = 'SELECT Id, Name, Pricebook2Id, AccountId, Status, CalculationStatus, StartDate'
            + (UserInfo.isMultiCurrencyOrganization() ? ', CurrencyIsoCode' : '')
            + ' FROM Quote WHERE Id = :recordId WITH USER_MODE LIMIT 1';
        List<SObject> rows = Database.query(soql);
        if (rows.isEmpty()) {
            throw new HeaderException('Quote not found or not accessible.');
        }
        SObject q = rows[0];
        RLM_SalesTransactionHeader h = base(recordId, 'Quote', (String) q.get('Name'), (Id) q.get('Pricebook2Id'), q);
        h.accountId = (Id) q.get('AccountId');
        h.status = (String) q.get('Status');
        h.calculationStatus = (String) q.get('CalculationStatus');
        h.defaultStartDate = (Date) q.get('StartDate');
        if (isInProgress(h.calculationStatus)) {
            h.isEditable = false;
            h.notEditableReason = 'The quote is still calculating (' + h.calculationStatus + '). Try again shortly.';
        }
        return finish(h);
    }

    private static RLM_SalesTransactionHeader loadOrder(Id recordId) {
        String soql = 'SELECT Id, OrderNumber, Name, Pricebook2Id, AccountId, Status, EffectiveDate, CalculationStatus'
            + (UserInfo.isMultiCurrencyOrganization() ? ', CurrencyIsoCode' : '')
            + ' FROM Order WHERE Id = :recordId WITH USER_MODE LIMIT 1';
        List<SObject> rows = Database.query(soql);
        if (rows.isEmpty()) {
            throw new HeaderException('Order not found or not accessible.');
        }
        SObject o = rows[0];
        String nm = String.isNotBlank((String) o.get('Name')) ? (String) o.get('Name') : (String) o.get('OrderNumber');
        RLM_SalesTransactionHeader h = base(recordId, 'Order', nm, (Id) o.get('Pricebook2Id'), o);
        h.accountId = (Id) o.get('AccountId');
        h.status = (String) o.get('Status');
        h.calculationStatus = (String) o.get('CalculationStatus');
        h.defaultStartDate = (Date) o.get('EffectiveDate');
        if (!'Draft'.equals(h.status)) {
            h.isEditable = false;
            h.notEditableReason = 'Only a Draft order can be changed (status is ' + h.status + ').';
        } else if (isInProgress(h.calculationStatus)) {
            h.isEditable = false;
            h.notEditableReason = 'The order is still calculating (' + h.calculationStatus + '). Try again shortly.';
        }
        return finish(h);
    }

    private static RLM_SalesTransactionHeader base(Id recordId, String objectName, String nm, Id pricebook, SObject row) {
        RLM_SalesTransactionHeader h = new RLM_SalesTransactionHeader();
        h.recordId = recordId;
        h.objectApiName = objectName;
        h.name = nm;
        h.pricebook2Id = pricebook;
        if (UserInfo.isMultiCurrencyOrganization()) {
            h.currencyCode = (String) row.get('CurrencyIsoCode');
        } else {
            h.currencyCode = UserInfo.getDefaultCurrency();
        }
        h.schema = schemaFor(objectName);
        return h;
    }

    private static RLM_SalesTransactionHeader finish(RLM_SalesTransactionHeader h) {
        if (h.pricebook2Id == null) {
            h.pricebook2Id = RLM_DiscoveryPbeService.resolveStandardPricebook2Id();
            h.pricebookDefaulted = true;
        }
        if (h.defaultStartDate == null) {
            h.defaultStartDate = Date.today();
        }
        return h;
    }
}