/**
 * QuantumBit Guided Quote: builds a priced quote on an opportunity from the guided
 * selling answers, using the same rules as the "Guided Quote" button (flow QB_Guided_Quote),
 * so a quote built from Slack matches one built on the Opportunity for the same answers.
 *
 * Rules (mirrors QB_Guided_Quote):
 *   Solution area  Integration (default) | Infrastructure -> not covered, nothing is built
 *   Scope          Holistic adds QuantumBit Complete Solution (QB-COMPLETE); the configurator adds its default components
 *   Automation     Yes adds Additional Flows - QB Starter (QB-FLO-STRT) x 1
 *   API            always added: Additional API (QB-API), or Additional API Gov (QB-API-GOVT) for government;
 *                  quantity defaults from API usage: High 10, Medium 5, Low 1
 *   Term           Term Annual selling model, opportunity price book (Standard if none),
 *                  start defaults to the first of next month, term to 12 months, end = start + term - 1 day
 *   Discount       applied to every line with a list price above 0, then the quote is priced
 */
public with sharing class QB_GuidedQuoteBuilder {
    @TestVisible static final Boolean MULTI_CURRENCY = UserInfo.isMultiCurrencyOrganization();


    public class Request {
        @InvocableVariable(required=true label='Opportunity Id' description='Opportunity to quote. Must be open.')
        public Id opportunityId;
        @InvocableVariable(label='Solution area' description='Integration (default) or Infrastructure. Infrastructure is not covered by the guided quote.')
        public String solutionArea;
        @InvocableVariable(label='Scope' description='Specific (default) or Holistic. Holistic adds QuantumBit Complete Solution with its default components.')
        public String scope;
        @InvocableVariable(label='Automation and workflow' description='True adds Additional Flows - QB Starter. Default false.')
        public Boolean automation;
        @InvocableVariable(label='API usage' description='High, Medium (default) or Low. Sets the default API quantity: 10, 5 or 1.')
        public String apiUsage;
        @InvocableVariable(label='Government client' description='True uses Additional API Gov instead of Additional API. Default false.')
        public Boolean government;
        @InvocableVariable(label='API quantity' description='Optional. Overrides the quantity derived from API usage.')
        public Decimal apiQuantity;
        @InvocableVariable(label='Start date' description='Optional. Defaults to the first day of next month.')
        public Date startDate;
        @InvocableVariable(label='Term (months)' description='Optional. Defaults to 12.')
        public Integer termMonths;
        @InvocableVariable(label='Discount percent' description='Optional target discount (0-100) applied to every priced line. Default 0.')
        public Decimal discountPercent;
    }

    public class Result {
        @InvocableVariable(label='Quote Id') public Id quoteId;
        @InvocableVariable(label='Success') public Boolean success;
        @InvocableVariable(label='Message') public String message;
        @InvocableVariable(label='Grand total') public Decimal grandTotal;
    }

    @TestVisible static final String BUNDLE = 'QB-COMPLETE';
    @TestVisible static final String FLOWS = 'QB-FLO-STRT';
    @TestVisible static final String API = 'QB-API';
    @TestVisible static final String API_GOV = 'QB-API-GOVT';
    @TestVisible static final String TERM_ANNUAL = 'Term Annual';

    @TestVisible
    static Decimal defaultApiQuantity(String usage) {
        if (usage == 'High') return 10;
        if (usage == 'Low') return 1;
        return 5;
    }

    @InvocableMethod(label='Build QuantumBit Guided Quote' description='Creates a priced QuantumBit quote on an open opportunity from the guided selling answers (scope, automation, API usage, government, API quantity, start date, term, discount). Same rules as the Guided Quote button on the Opportunity. Always creates a NEW quote.' category='Quoting')
    public static List<Result> build(List<Request> requests) {
        List<Result> out = new List<Result>();
        for (Request r : requests) out.add(buildOne(r));
        return out;
    }

    @TestVisible
    static Result buildOne(Request r) {
        Result res = new Result();
        res.success = false;
        try {
            if (r.solutionArea == 'Infrastructure') {
                res.message = 'Infrastructure isn\'t covered by the guided quote yet. Build the quote with New Quote and add products from the catalog.';
                return res;
            }
            Id oppId = r.opportunityId;
            // CurrencyIsoCode exists only in multi-currency orgs, so it is read dynamically (the class compiles everywhere).
            Opportunity opp = (Opportunity) Database.query('SELECT Id, Name, IsClosed, Pricebook2Id'
                + (MULTI_CURRENCY ? ', CurrencyIsoCode' : '') + ' FROM Opportunity WHERE Id = :oppId');
            String oppCurrency = MULTI_CURRENCY ? (String) opp.get('CurrencyIsoCode') : null;
            if (opp.IsClosed) { res.message = 'This opportunity is closed. Reopen it before building a quote.'; return res; }

            Boolean holistic = r.scope == 'Holistic';
            Boolean automation = r.automation == true;
            Boolean gov = r.government == true;
            Decimal apiQty = (r.apiQuantity != null && r.apiQuantity > 0) ? r.apiQuantity : defaultApiQuantity(r.apiUsage);
            Integer term = (r.termMonths != null && r.termMonths > 0) ? r.termMonths : 12;
            Date startD = r.startDate != null ? r.startDate : Date.today().addMonths(1).toStartOfMonth();
            Date endD = startD.addMonths(term).addDays(-1);
            Decimal discount = r.discountPercent == null ? 0 : r.discountPercent;
            if (discount < 0 || discount > 100) { res.message = 'Discount must be between 0 and 100.'; return res; }
            String apiCode = gov ? API_GOV : API;

            Id pb = opp.Pricebook2Id != null ? opp.Pricebook2Id
                  : (Test.isRunningTest() ? Test.getStandardPricebookId() : [SELECT Id FROM Pricebook2 WHERE IsStandard = true LIMIT 1].Id);

            Set<String> codes = new Set<String>{ apiCode };
            if (holistic) codes.add(BUNDLE);
            if (automation) codes.add(FLOWS);
            Map<String, PricebookEntry> pbe = termAnnualPrices(codes, pb, oppCurrency);
            for (String c : codes) if (!pbe.containsKey(c)) throw new GuidedQuoteException('No active Term Annual price for ' + c + ' on the opportunity price book.');

            List<Object> records = new List<Object>();
            records.add(rec('refQuote', new Map<String, Object>{
                'attributes' => new Map<String, Object>{ 'type' => 'Quote', 'method' => 'POST' },
                'Name' => (opp.Name + ' - Guided Quote').left(255),
                'OpportunityId' => opp.Id,
                'Pricebook2Id' => pb,
                'StartDate' => String.valueOf(startD),
                'RLM_TermMonths__c' => term,
                'RLM_EndDate__c' => String.valueOf(endD)
            }));
            if (oppCurrency != null) ((Map<String, Object>) ((Map<String, Object>) records[0]).get('record')).put('CurrencyIsoCode', oppCurrency);
            List<String> summary = new List<String>();
            if (holistic) {
                // Default configuration adds the bundle's default components and links, as the configurator does.
                records.add(lineRec('refBundle', pbe.get(BUNDLE), 1, startD, endD));
                summary.add('QuantumBit Complete Solution');
            }
            if (automation) { records.add(lineRec('refFlows', pbe.get(FLOWS), 1, startD, endD)); summary.add('Additional Flows - QB Starter x 1'); }
            records.add(lineRec('refApi', pbe.get(apiCode), apiQty, startD, endD));
            summary.add((gov ? 'Additional API Gov' : 'Additional API') + ' x ' + apiQty.stripTrailingZeros().toPlainString());

            // In-org Place Sales Transaction (no callout); see QB_SalesTransactionService.
            QB_SalesTransactionService.Result placed = QB_SalesTransactionService.place(placeBody('qbGuidedQuote', records, true));
            if (placed.isSuccess != true) {
                res.quoteId = placed.salesTransactionId;
                res.message = 'The quote could not be created: ' + String.valueOf(placed.errorText).left(800);
                return res;
            }
            res.quoteId = placed.salesTransactionId;
            res.success = true;

            String warning = '';
            if (discount > 0) {
                List<QuoteLineItem> priced = [SELECT Id FROM QuoteLineItem WHERE QuoteId = :res.quoteId AND ListPrice > 0];
                if (!priced.isEmpty()) {
                    QB_SalesTransactionService.Result d = QB_SalesTransactionService.place(discountBody(res.quoteId, priced, discount));
                    if (d.isSuccess != true) warning = ' The discount could not be applied: ' + String.valueOf(d.errorText).left(300);
                }
            }
            List<Quote> q = [SELECT GrandTotal FROM Quote WHERE Id = :res.quoteId];
            if (!q.isEmpty()) res.grandTotal = q[0].GrandTotal;
            res.message = 'Quote created: ' + String.join(summary, ', ') + '; ' + String.valueOf(startD) + ' to ' + String.valueOf(endD)
                + (discount > 0 ? '; ' + discount.stripTrailingZeros().toPlainString() + '% off priced lines' : '') + '.' + warning;
        } catch (Exception e) {
            res.message = 'The quote could not be created: ' + e.getMessage();
        }
        return res;
    }

    @TestVisible
    static Map<String, Object> placeBody(String graphId, List<Object> records, Boolean configure) {
        // configure=true runs the configurator (default components, default attributes such as API Type),
        // which the attribute-based volume pricing depends on. Same outcome as the Guided Quote button.
        return new Map<String, Object>{
            'pricingPref' => 'Force',
            'catalogRatesPref' => 'Skip',
            'configurationPref' => new Map<String, Object>{
                'configurationMethod' => configure ? 'System' : 'Skip',
                'configurationOptions' => new Map<String, Object>{
                    'validateProductCatalog' => true, 'validateAmendRenewCancel' => true,
                    'executeConfigurationRules' => true, 'addDefaultConfiguration' => configure }
            },
            'graph' => new Map<String, Object>{ 'graphId' => graphId, 'records' => records }
        };
    }

    @TestVisible
    static Map<String, Object> discountBody(Id quoteId, List<QuoteLineItem> lines, Decimal discount) {
        List<Object> records = new List<Object>();
        records.add(rec('refQuote', new Map<String, Object>{
            'attributes' => new Map<String, Object>{ 'type' => 'Quote', 'method' => 'PATCH', 'id' => quoteId },
            'Id' => quoteId }));
        Integer i = 0;
        for (QuoteLineItem l : lines) {
            i++;
            records.add(rec('refDisc' + i, new Map<String, Object>{
                'attributes' => new Map<String, Object>{ 'type' => 'QuoteLineItem', 'method' => 'PATCH', 'id' => l.Id },
                'Id' => l.Id, 'Discount' => discount }));
        }
        return placeBody('qbGuidedDiscount', records, false);
    }

    /** Price book entry on the Term Annual selling model, falling back to the product's default model. */
    static Map<String, PricebookEntry> termAnnualPrices(Set<String> codes, Id pb, String currencyCode) {
        Map<String, Id> defaultModel = new Map<String, Id>();
        for (ProductSellingModelOption o : [SELECT Product2.ProductCode, ProductSellingModelId FROM ProductSellingModelOption
                                            WHERE Product2.ProductCode IN :codes AND IsDefault = true]) {
            defaultModel.put(o.Product2.ProductCode, o.ProductSellingModelId);
        }
        Map<String, PricebookEntry> annual = new Map<String, PricebookEntry>();
        Map<String, PricebookEntry> fallback = new Map<String, PricebookEntry>();
        String soql = 'SELECT Id, Product2Id, Product2.ProductCode, ProductSellingModelId, ProductSellingModel.Name, '
            + 'ProductSellingModel.SellingModelType FROM PricebookEntry WHERE Pricebook2Id = :pb AND IsActive = true '
            + 'AND Product2.ProductCode IN :codes' + (currencyCode != null ? ' AND CurrencyIsoCode = :currencyCode' : '');
        for (PricebookEntry e : (List<PricebookEntry>) Database.query(soql)) {
            String code = e.Product2.ProductCode;
            if (e.ProductSellingModel != null && e.ProductSellingModel.Name == TERM_ANNUAL) annual.put(code, e);
            else if (defaultModel.get(code) == e.ProductSellingModelId || !fallback.containsKey(code)) fallback.put(code, e);
        }
        for (String c : fallback.keySet()) if (!annual.containsKey(c)) annual.put(c, fallback.get(c));
        return annual;
    }

    static Map<String, Object> rec(String ref, Map<String, Object> record) {
        return new Map<String, Object>{ 'referenceId' => ref, 'record' => record };
    }

    static Map<String, Object> lineRec(String ref, PricebookEntry e, Decimal qty, Date s, Date en) {
        Map<String, Object> f = new Map<String, Object>{
            'attributes' => new Map<String, Object>{ 'type' => 'QuoteLineItem', 'method' => 'POST' },
            'QuoteId' => '@{refQuote.id}',
            'Product2Id' => e.Product2Id,
            'PricebookEntryId' => e.Id,
            'Quantity' => qty,
            'StartDate' => String.valueOf(s)
        };
        if (e.ProductSellingModel == null || e.ProductSellingModel.SellingModelType != 'OneTime') {
            f.put('EndDate', String.valueOf(en));
            f.put('PeriodBoundary', 'Anniversary');
            f.put('BillingFrequency', 'Annual');
        }
        return rec(ref, f);
    }

    public class GuidedQuoteException extends Exception {}
}