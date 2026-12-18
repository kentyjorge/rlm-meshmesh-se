/**
 * Contract "Amend Contract" (amend_assets_all): amends every eligible asset on a contract
 * by running the standard initiateAmendment action into a new amendment quote.
 *
 * Eligible assets: linked to the contract (AssetContractRelationship), top level, lifecycle-managed,
 * not cancelled and not already ended. No asset-group dependency.
 */
public with sharing class AmendAllAssetsController {

    private static final Integer MAX_ASSETS = 500;
    private static final Integer SAMPLE_PRODUCTS = 5;

    public class AmendException extends Exception {}

    // ---------------------------------------------------------------- seams

    /** Runs the standard amendment. Returns the new quote id; throws AmendException on failure. */
    public virtual class Amender {
        public virtual Id amend(Id contractId, List<String> assetIds, Date amendDate) {
            Invocable.Action act = Invocable.Action.createStandardAction('initiateAmendment');
            act.setInvocationParameter('amendAssetIds', assetIds);
            act.setInvocationParameter('amendStartDate', amendDateText(amendDate));
            act.setInvocationParameter('quantityChange', 0);
            act.setInvocationParameter('amendOutputType', 'Quote');
            // Record ids must be passed as String; an Id fails with "expected String".
            act.setInvocationParameter('amendContractId', String.valueOf(contractId));
            List<Invocable.Action.Result> results = act.invoke();
            List<String> errors = new List<String>();
            Id quoteId;
            for (Invocable.Action.Result r : results) {
                if (!r.isSuccess()) {
                    for (Invocable.Action.Error e : r.getErrors()) {
                        errors.add(e.getMessage());
                    }
                    continue;
                }
                Map<String, Object> out = r.getOutputParameters();
                Object rid = out == null ? null : out.get('amendRecordId');
                if (rid != null && String.isNotBlank(String.valueOf(rid))) {
                    quoteId = Id.valueOf(String.valueOf(rid));
                }
            }
            if (!errors.isEmpty()) {
                throw new AmendException(String.join(errors, ' '));
            }
            if (quoteId == null) {
                throw new AmendException('The amendment did not return a quote.');
            }
            return quoteId;
        }
    }

    /** Loads the contract's amendable assets. Tests swap in in-memory assets. */
    public virtual class AssetSource {
        public virtual List<Asset> eligible(Id contractId) {
            Set<Id> assetIds = new Set<Id>();
            for (AssetContractRelationship rel : [
                SELECT AssetId FROM AssetContractRelationship WHERE ContractId = :contractId WITH USER_MODE
            ]) {
                assetIds.add(rel.AssetId);
            }
            List<Asset> out = new List<Asset>();
            if (assetIds.isEmpty()) {
                return out;
            }
            for (Asset a : [
                SELECT Id, Name, Product2.Name, LifecycleStartDate, LifecycleEndDate
                FROM Asset
                WHERE Id IN :assetIds AND ParentId = null AND HasLifecycleManagement = true
                  AND Status != 'Cancelled'
                WITH USER_MODE
                ORDER BY Name
            ]) {
                if (a.LifecycleEndDate != null && a.LifecycleEndDate < Datetime.now()) {
                    continue;
                }
                out.add(a);
            }
            return out;
        }

        public virtual Datetime latestActionDate(Set<Id> assetIds) {
            Datetime latest;
            for (AggregateResult ar : [
                SELECT MAX(ActionDate) d FROM AssetAction WHERE AssetId IN :assetIds WITH USER_MODE
            ]) {
                latest = (Datetime) ar.get('d');
            }
            return latest;
        }
    }

    @TestVisible private static Amender amender = new Amender();
    @TestVisible private static AssetSource assetSource = new AssetSource();

    // ---------------------------------------------------------------- payloads

    public class AmendContext {
        @AuraEnabled public Id contractId;
        @AuraEnabled public String contractNumber;
        @AuraEnabled public String accountName;
        @AuraEnabled public Date contractStart;
        @AuraEnabled public Date contractEnd;
        @AuraEnabled public Integer totalAssets = 0;
        @AuraEnabled public List<String> sampleProducts = new List<String>();
        @AuraEnabled public Date minDate;
        @AuraEnabled public Date maxDate;
        @AuraEnabled public String reason;
    }

    public class CreateResult {
        @AuraEnabled public Id quoteId;
        @AuraEnabled public Integer assetCount;
    }

    public class FinishResult {
        @AuraEnabled public Id quoteId;
        @AuraEnabled public Integer lineCount;
    }

    // ---------------------------------------------------------------- API

    /** Contract summary, eligible asset count and the allowed amendment date window. */
    @AuraEnabled
    public static AmendContext getAmendContext(Id contractId) {
        try {
            return buildContext(contractId).ctx;
        } catch (AuraHandledException ex) {
            throw ex;
        } catch (Exception ex) {
            throw handled(ex.getMessage());
        }
    }

    /**
     * Amends every eligible asset on the contract into a new quote.
     * @param contractId Contract to amend
     * @param amendDate Amendment start date (must be inside the context's date window)
     */
    @AuraEnabled
    public static CreateResult createAmendment(Id contractId, Date amendDate) {
        Plan p;
        try {
            p = buildContext(contractId);
        } catch (AuraHandledException ex) {
            throw ex;
        } catch (Exception ex) {
            throw handled(ex.getMessage());
        }
        if (p.ctx.reason != null) {
            throw handled(p.ctx.reason);
        }
        if (amendDate == null) {
            throw handled('Choose an amendment start date.');
        }
        if (amendDate < p.ctx.minDate || amendDate > p.ctx.maxDate) {
            throw handled('Choose a start date between ' + p.ctx.minDate.format() + ' and ' + p.ctx.maxDate.format() + '.');
        }
        if (p.assets.size() > MAX_ASSETS) {
            throw handled('Too many assets for one amendment (max ' + MAX_ASSETS + ').');
        }
        List<String> ids = new List<String>();
        for (Asset a : p.assets) {
            ids.add(String.valueOf(a.Id));
        }
        CreateResult res = new CreateResult();
        try {
            res.quoteId = amender.amend(contractId, ids, amendDate);
        } catch (AmendException ex) {
            throw handled(ex.getMessage());
        } catch (Exception ex) {
            throw handled('The amendment could not be created: ' + ex.getMessage());
        }
        res.assetCount = ids.size();
        return res;
    }

    /** Sets the quote start date after the amend and returns the line count. */
    @AuraEnabled
    public static FinishResult finishAmendment(Id quoteId, Date amendDate) {
        if (quoteId == null) {
            throw handled('The amendment quote is missing.');
        }
        try {
            if (amendDate != null) {
                update as user new Quote(Id = quoteId, StartDate = amendDate);
            }
            FinishResult res = new FinishResult();
            res.quoteId = quoteId;
            res.lineCount = [SELECT COUNT() FROM QuoteLineItem WHERE QuoteId = :quoteId WITH USER_MODE];
            return res;
        } catch (DmlException ex) {
            throw handled(ex.getDmlMessage(0));
        }
    }

    // ---------------------------------------------------------------- internals

    @TestVisible
    private class Plan {
        AmendContext ctx = new AmendContext();
        List<Asset> assets = new List<Asset>();
    }

    @TestVisible
    private static Plan buildContext(Id contractId) {
        if (contractId == null) {
            throw handled('A contract is required.');
        }
        List<Contract> contracts = [
            SELECT Id, ContractNumber, Account.Name, StartDate, EndDate
            FROM Contract WHERE Id = :contractId WITH USER_MODE LIMIT 1
        ];
        if (contracts.isEmpty()) {
            throw handled('That contract was not found.');
        }
        Contract c = contracts[0];
        Plan p = new Plan();
        p.ctx.contractId = c.Id;
        p.ctx.contractNumber = c.ContractNumber;
        p.ctx.accountName = c.Account == null ? null : c.Account.Name;
        p.ctx.contractStart = c.StartDate;
        p.ctx.contractEnd = c.EndDate;

        p.assets = assetSource.eligible(contractId);
        p.ctx.totalAssets = p.assets.size();
        if (p.assets.isEmpty()) {
            p.ctx.reason = 'This contract has no active assets to amend.';
            return p;
        }

        // Sample product names for the confirmation screen.
        Set<String> names = new Set<String>();
        for (Asset a : p.assets) {
            String n = a.Product2 != null && String.isNotBlank(a.Product2.Name) ? a.Product2.Name : a.Name;
            if (names.size() < SAMPLE_PRODUCTS && String.isNotBlank(n)) {
                names.add(n);
            }
        }
        p.ctx.sampleProducts = new List<String>(names);

        // Date window: after the latest start / action on these assets, before the first asset ends.
        Date latest;
        Date earliestEnd;
        Set<Id> ids = new Set<Id>();
        for (Asset a : p.assets) {
            ids.add(a.Id);
            if (a.LifecycleStartDate != null) {
                latest = maxDate(latest, a.LifecycleStartDate.dateGmt());
            }
            if (a.LifecycleEndDate != null) {
                earliestEnd = minDate(earliestEnd, a.LifecycleEndDate.dateGmt());
            }
        }
        Datetime lastAction = assetSource.latestActionDate(ids);
        if (lastAction != null) {
            latest = maxDate(latest, lastAction.dateGmt());
        }
        p.ctx.minDate = latest == null ? Date.today() : latest.addDays(1);
        p.ctx.maxDate = earliestEnd == null ? p.ctx.minDate.addYears(1) : earliestEnd.addDays(-1);
        if (p.ctx.minDate > p.ctx.maxDate) {
            p.ctx.reason = 'There is no valid amendment date left before the assets end on ' + earliestEnd.format() + '.';
        }
        return p;
    }

    @TestVisible
    private static String amendDateText(Date d) {
        return Datetime.newInstanceGmt(d, Time.newInstance(0, 0, 0, 0)).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss');
    }

    private static Date maxDate(Date a, Date b) {
        return a == null ? b : (b == null ? a : (a > b ? a : b));
    }

    private static Date minDate(Date a, Date b) {
        return a == null ? b : (b == null ? a : (a < b ? a : b));
    }

    private static AuraHandledException handled(String message) {
        AuraHandledException ex = new AuraHandledException(message);
        ex.setMessage(message);
        return ex;
    }
}
