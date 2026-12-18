/**
 * Invocable action: forces a Revenue Cloud price recalculation on a quote via the Place Sales Transaction
 * API (pricingPref = Force), run in-org through QB_SalesTransactionService (RevSalesTrxn namespace, no callout).
 * Call after line, discount, or ramp changes so totals are not stale.
 *
 * MCP tool: aa:apex-RepriceQuoteAction
 */
public with sharing class RepriceQuoteAction {

    private static final Set<String> LOCKED_STATUSES = new Set<String>{ 'Approved', 'Presented', 'Accepted', 'Denied', 'Rejected' };

    public class Request {
        @InvocableVariable(
            label='Quote Id'
            description='Salesforce Quote record Id (15 or 18 characters) to reprice.'
            required=true
        )
        public String quoteId;
    }

    public class Result {
        @InvocableVariable(label='Success' description='True if the reprice request was accepted without errors.')
        public Boolean success;
        @InvocableVariable(label='Message' description='Confirmation including totals before and after repricing.')
        public String message;
        @InvocableVariable(label='Grand Total' description='Quote GrandTotal after repricing.')
        public Decimal grandTotal;
        @InvocableVariable(label='Previous Grand Total' description='Quote GrandTotal before repricing.')
        public Decimal previousGrandTotal;
        @InvocableVariable(label='Calculation Status' description='Quote CalculationStatus after the request (for example CompletedWithoutPricing, PriceCalculationQueued, or PriceCalculationInProgress).')
        public String calculationStatus;
        @InvocableVariable(label='Error Message' description='Populated when success is false. Surface this to the user.')
        public String errorMessage;
    }

    @InvocableMethod(
        label='Reprice Quote'
        description='Forces Revenue Cloud to recalculate prices on a quote (Place Sales Transaction, pricing preference Force). Call after adding or changing lines, discounts, or ramp segments, then report the new grand total. The quote must not be locked (Approved, Presented, Accepted).'
    )
    public static List<Result> reprice(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request req : requests) {
            results.add(run(req));
        }
        return results;
    }

    private static Result run(Request req) {
        Result r = new Result();
        try {
            if (req == null || String.isBlank(req.quoteId)) {
                r.success = false;
                r.errorMessage = 'Quote Id is required.';
                return r;
            }
            List<Quote> qs = [SELECT Id, Name, Status, GrandTotal FROM Quote WHERE Id = :req.quoteId LIMIT 1];
            if (qs.isEmpty()) {
                r.success = false;
                r.errorMessage = 'Quote not found or not accessible: ' + req.quoteId;
                return r;
            }
            Quote q = qs[0];
            if (LOCKED_STATUSES.contains(q.Status)) {
                r.success = false;
                r.errorMessage = 'Quote "' + q.Name + '" is ' + q.Status + ' and cannot be repriced. Set it back to Draft first.';
                return r;
            }
            r.previousGrandTotal = q.GrandTotal;

            // In-org Place Sales Transaction (no callout); QB_Pricing_Use_Callout=true restores the SelfOrgNC path.
            QB_SalesTransactionService.Result placed = QB_SalesTransactionService.place(
                (Map<String, Object>) JSON.deserializeUntyped(buildPayload(q.Id)));
            if (placed.isSuccess != true) {
                r.success = false;
                r.errorMessage = 'Repricing failed: ' + placed.errorText;
                return r;
            }

            Quote after = [SELECT GrandTotal, CalculationStatus FROM Quote WHERE Id = :q.Id LIMIT 1];
            r.success = true;
            r.grandTotal = after.GrandTotal;
            r.calculationStatus = after.CalculationStatus;
            r.message = 'Quote "' + q.Name + '" repriced. Grand total: '
                + (r.previousGrandTotal == null ? 'n/a' : r.previousGrandTotal.setScale(2).format())
                + ' -> ' + (r.grandTotal == null ? 'n/a' : r.grandTotal.setScale(2).format())
                + (String.isNotBlank(r.calculationStatus) ? ' (status: ' + r.calculationStatus + ')' : '') + '.';
        } catch (Exception e) {
            r.success = false;
            r.errorMessage = 'Could not reprice the quote: ' + e.getMessage();
        }
        return r;
    }

    /** Payload mirrors QuoteRampController (configurationPref copied from buildConfigurationPrefJson). */
    @TestVisible
    private static String buildPayload(Id quoteId) {
        return '{' +
            '"pricingPref": "Force",' +
            '"catalogRatesPref": "Skip",' +
            '"configurationPref": {' +
                '"configurationMethod": "Skip",' +
                '"configurationOptions": {' +
                    '"validateProductCatalog": true,' +
                    '"validateAmendRenewCancel": true,' +
                    '"executeConfigurationRules": true,' +
                    '"addDefaultConfiguration": true' +
                '}' +
            '},' +
            '"graph": {' +
                '"graphId": "repriceQuote",' +
                '"records": [' +
                    '{ "referenceId": "refQuote", "record": { "attributes": { "type": "Quote", "method": "PATCH", "id": "' + String.valueOf(quoteId) + '" } } }' +
                ']' +
            '}' +
        '}';
    }
}