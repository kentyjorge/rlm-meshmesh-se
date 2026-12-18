/**
 * In-org Place Sales Transaction for the QuantumBit Guided Quote (RC-30, the source demo org variant).
 *
 * Takes the same request body the recipe sends to POST /connect/rev/sales-transaction/actions/place
 * (pricingPref, catalogRatesPref, configurationPref{configurationMethod, configurationOptions}, graph{graphId, records})
 * and runs it in the same Apex transaction through RevSalesTrxn.PlaceSalesTransactionExecutor.
 * No HTTP callout, Named Credential or OAuth principal is involved.
 *
 * Fallback: Custom Label QB_Pricing_Use_Callout = 'true' sends the identical JSON through
 * RevConnectCallout / callout:SelfOrgNC instead (the original recipe behaviour).
 *
 * Confirmed signature (org API 68, Dec 2026):
 *   PlaceSalesTransactionResponse execute(GraphRequest, PricingPreferenceEnum, ConfigurationExecutionEnum,
 *                                         ConfigurationOptionsInput, String [, CatalogRatesPreferenceEnum])
 *   RecordResource(SObjectType, String method[, Id]) with Map<String,Object> fieldValues
 */
public with sharing class QB_SalesTransactionService {

    public class Result {
        public Boolean isSuccess = false;
        public Id salesTransactionId;
        public String errorText;
        public String mode;
    }

    /** Test seam: real Place Sales Transaction can't run in tests. */
    @TestVisible static Result stubResult;
    @TestVisible static Map<String, Object> lastBody;

    @TestVisible
    static Boolean useCallout() {
        try {
            return String.valueOf(System.Label.QB_Pricing_Use_Callout).trim().equalsIgnoreCase('true');
        } catch (Exception e) {
            return false;
        }
    }

    public static Result place(Map<String, Object> body) {
        lastBody = body;
        if (Test.isRunningTest() && stubResult != null) return stubResult;
        return useCallout() ? viaCallout(body) : inOrg(body);
    }

    // ---------------------------------------------------------------- in-org
    @TestVisible
    static Result inOrg(Map<String, Object> body) {
        Result r = new Result();
        r.mode = 'in-org';
        try {
            RevSalesTrxn.GraphRequest graph = toGraph((Map<String, Object>) body.get('graph'));
            Map<String, Object> cfg = (Map<String, Object>) body.get('configurationPref');
            RevSalesTrxn.PlaceSalesTransactionResponse resp = RevSalesTrxn.PlaceSalesTransactionExecutor.execute(
                graph,
                pricingPref((String) body.get('pricingPref')),
                configMethod(cfg == null ? null : (String) cfg.get('configurationMethod')),
                configOptions(cfg == null ? null : (Map<String, Object>) cfg.get('configurationOptions')),
                null,
                catalogRates((String) body.get('catalogRatesPref')));
            r.isSuccess = resp.isSuccess == true;
            r.salesTransactionId = String.isBlank(resp.salesTransactionId) ? null : (Id) resp.salesTransactionId;
            if (!r.isSuccess) r.errorText = describeErrors(resp);
        } catch (Exception e) {
            r.isSuccess = false;
            r.errorText = e.getTypeName() + ': ' + e.getMessage();
        }
        return r;
    }

    static String describeErrors(RevSalesTrxn.PlaceSalesTransactionResponse resp) {
        List<String> parts = new List<String>();
        if (resp.errorResponse != null) {
            for (Integer i = 0; i < resp.errorResponse.size(); i++) {
                parts.add((resp.errorResponse[i].referenceId == null ? '' : resp.errorResponse[i].referenceId + ': ')
                    + resp.errorResponse[i].errorCode + ' ' + resp.errorResponse[i].message);
            }
        }
        return parts.isEmpty() ? 'Place Sales Transaction returned isSuccess=false.' : String.join(parts, '; ').left(1500);
    }

    @TestVisible
    static RevSalesTrxn.GraphRequest toGraph(Map<String, Object> graph) {
        List<RevSalesTrxn.RecordWithReferenceRequest> reqs = new List<RevSalesTrxn.RecordWithReferenceRequest>();
        for (Object o : (List<Object>) graph.get('records')) {
            Map<String, Object> wrapper = (Map<String, Object>) o;
            reqs.add(new RevSalesTrxn.RecordWithReferenceRequest(
                (String) wrapper.get('referenceId'), toResource((Map<String, Object>) wrapper.get('record'))));
        }
        return new RevSalesTrxn.GraphRequest((String) graph.get('graphId'), reqs);
    }

    @TestVisible
    static RevSalesTrxn.RecordResource toResource(Map<String, Object> record) {
        Map<String, Object> attrs = (Map<String, Object>) record.get('attributes');
        String typeName = (String) attrs.get('type');
        String method = (String) attrs.get('method');
        String recId = (String) attrs.get('id');
        Schema.SObjectType t = Schema.getGlobalDescribe().get(typeName);
        if (t == null) throw new SalesTransactionException('Unknown object type ' + typeName);
        RevSalesTrxn.RecordResource rr = String.isBlank(recId)
            ? new RevSalesTrxn.RecordResource(t, method)
            : new RevSalesTrxn.RecordResource(t, method, (Id) recId);
        rr.fieldValues = coerceFields(t, record);
        return rr;
    }

    /**
     * Copies fields (except attributes/Id) unchanged. Dates must stay ISO strings ("2027-01-01"):
     * the executor serializes Apex Date values as "2027-01-01 00:00:00" and rejects them.
     */
    @TestVisible
    static Map<String, Object> coerceFields(Schema.SObjectType t, Map<String, Object> record) {
        Map<String, Object> out = new Map<String, Object>();
        for (String k : record.keySet()) {
            if (k == 'attributes' || k == 'Id') continue;
            Object v = record.get(k);
            if (v instanceof Date) v = String.valueOf((Date) v);
            out.put(k, v);
        }
        return out;
    }

    @TestVisible
    static RevSalesTrxn.PricingPreferenceEnum pricingPref(String v) {
        if (v == 'Skip') return RevSalesTrxn.PricingPreferenceEnum.Skip;
        if (v == 'System') return RevSalesTrxn.PricingPreferenceEnum.System;
        return RevSalesTrxn.PricingPreferenceEnum.Force;
    }

    @TestVisible
    static RevSalesTrxn.ConfigurationExecutionEnum configMethod(String v) {
        if (v == 'System') return RevSalesTrxn.ConfigurationExecutionEnum.System;
        if (v == 'Force') return RevSalesTrxn.ConfigurationExecutionEnum.Force;
        return RevSalesTrxn.ConfigurationExecutionEnum.Skip;
    }

    @TestVisible
    static RevSalesTrxn.CatalogRatesPreferenceEnum catalogRates(String v) {
        return v == 'Fetch' ? RevSalesTrxn.CatalogRatesPreferenceEnum.Fetch : RevSalesTrxn.CatalogRatesPreferenceEnum.Skip;
    }

    @TestVisible
    static RevSalesTrxn.ConfigurationOptionsInput configOptions(Map<String, Object> m) {
        RevSalesTrxn.ConfigurationOptionsInput o = new RevSalesTrxn.ConfigurationOptionsInput();
        if (m == null) return o;
        o.validateProductCatalog = m.get('validateProductCatalog') == true;
        o.validateAmendRenewCancel = m.get('validateAmendRenewCancel') == true;
        o.executeConfigurationRules = m.get('executeConfigurationRules') == true;
        o.addDefaultConfiguration = m.get('addDefaultConfiguration') == true;
        return o;
    }

    // ---------------------------------------------------------------- fallback
    @TestVisible
    static Result viaCallout(Map<String, Object> body) {
        Result r = new Result();
        r.mode = 'callout';
        try {
            HttpResponse http = RevConnectCallout.postRev('sales-transaction/actions/place', JSON.serialize(body));
            String txt = http.getBody();
            Map<String, Object> resp = String.isBlank(txt) ? new Map<String, Object>() : (Map<String, Object>) JSON.deserializeUntyped(txt);
            r.isSuccess = http.getStatusCode() < 300 && resp.get('isSuccess') == true;
            if (resp.get('salesTransactionId') instanceof String && String.isNotBlank((String) resp.get('salesTransactionId'))) {
                r.salesTransactionId = (Id) resp.get('salesTransactionId');
            }
            if (!r.isSuccess) r.errorText = ('HTTP ' + http.getStatusCode() + ': ' + txt).left(1500);
        } catch (Exception e) {
            r.isSuccess = false;
            r.errorText = e.getTypeName() + ': ' + e.getMessage();
        }
        return r;
    }

    public class SalesTransactionException extends Exception {}
}