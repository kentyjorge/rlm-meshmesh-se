/**
 * "Amend Contract" action: decide up front which assets go into the amendment (all contract assets,
 * or only the assets in selected Asset Groups), then run the standard initiateAmendment into a new quote.
 *
 * Flow from the LWC:
 *  1. getAmendContext(contractId)                       -> counts, groups, valid date window
 *  2. createAmendment(contractId, scope, groupIds, date) -> standard amend (no DML before it), returns quote id
 *  3. finishAmendment(quoteId, date)                     -> Quote.StartDate + synchronous group rebuild
 */
public with sharing class ContractAmendController {
    public static final String SCOPE_ALL = 'ALL';
    public static final String SCOPE_GROUPS = 'GROUPS';
    private static final Integer MAX_ASSETS = 500;

    // ---------------------------------------------------------------- seams

    /** Runs the standard amendment. Returns the new quote id; throws AmendException on failure. */
    public virtual class Amender {
        public virtual Id amend(Id contractId, List<String> assetIds, Date amendDate) {
            Invocable.Action act = Invocable.Action.createStandardAction('initiateAmendment');
            act.setInvocationParameter('amendAssetIds', assetIds);
            act.setInvocationParameter('amendStartDate', amendDateText(amendDate));
            act.setInvocationParameter('quantityChange', 0);
            act.setInvocationParameter('amendOutputType', 'Quote');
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
                SELECT Id, Name, Product2.Name, LifecycleStartDate, LifecycleEndDate,
                       Asset_Group__c, Asset_Group__r.Contract__c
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

    public class AmendException extends Exception {}

    // ---------------------------------------------------------------- payloads

    public class AmendContext {
        @AuraEnabled public Id contractId;
        @AuraEnabled public String contractNumber;
        @AuraEnabled public String accountName;
        @AuraEnabled public Date contractStart;
        @AuraEnabled public Date contractEnd;
        @AuraEnabled public Integer totalAssets = 0;
        @AuraEnabled public Integer ungroupedAssets = 0;
        @AuraEnabled public List<GroupOption> groups = new List<GroupOption>();
        @AuraEnabled public Date minDate;
        @AuraEnabled public Date maxDate;
        @AuraEnabled public String reason;
    }

    public class GroupOption {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public Integer sortOrder;
        @AuraEnabled public Integer assetCount = 0;
        @AuraEnabled public List<String> properties = new List<String>();
        @AuraEnabled public List<String> productNames = new List<String>();
    }

    public class CreateResult {
        @AuraEnabled public Id quoteId;
        @AuraEnabled public Integer assetCount;
        @AuraEnabled public Integer groupCount;
    }

    public class FinishResult {
        @AuraEnabled public Id quoteId;
        @AuraEnabled public Integer lineCount;
        @AuraEnabled public Integer groupCount;
    }

    // ---------------------------------------------------------------- API

    /**
     * What can be amended on this contract.
     * @param contractId Contract the action runs on
     * @return Counts, eligible asset groups, and the valid amendment date window
     */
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
     * Creates the amendment quote through the standard amend action.
     * @param contractId Contract to amend
     * @param scope 'ALL' for every eligible asset, 'GROUPS' for the assets in groupIds
     * @param groupIds Asset groups to include when scope = 'GROUPS'
     * @param amendDate Amendment start date (must be inside the valid window)
     * @return New quote id with asset and group counts
     */
    @AuraEnabled
    public static CreateResult createAmendment(Id contractId, String scope, List<Id> groupIds, Date amendDate) {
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
        List<Asset> chosen = selectAssets(p, scope, groupIds);
        if (chosen.size() > MAX_ASSETS) {
            throw handled('Too many assets for one amendment (max ' + MAX_ASSETS + '). Select fewer groups.');
        }
        List<String> ids = new List<String>();
        Set<Id> groupsUsed = new Set<Id>();
        for (Asset a : chosen) {
            ids.add(String.valueOf(a.Id));
            if (a.Asset_Group__c != null) {
                groupsUsed.add(a.Asset_Group__c);
            }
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
        res.groupCount = groupsUsed.size();
        return res;
    }

    /**
     * Second step after the amend: set the quote start date and rebuild the asset groups on the quote now,
     * so the user lands on a grouped quote. The queued rebuild then finds nothing left to do.
     * @param quoteId Amendment quote returned by createAmendment
     * @param amendDate Amendment start date
     * @return Line and group counts on the quote
     */
    @AuraEnabled
    public static FinishResult finishAmendment(Id quoteId, Date amendDate) {
        if (quoteId == null) {
            throw handled('The amendment quote is missing.');
        }
        try {
            if (amendDate != null) {
                update as user new Quote(Id = quoteId, StartDate = amendDate);
            }
            try {
                AssetGroupReplayService.replay(new Set<Id>{ quoteId });
            } catch (Exception ex) {
                // Groups also rebuild from the queued job; a failure here must not block the user.
                System.debug(LoggingLevel.WARN, 'Amend Contract: group rebuild deferred: ' + ex.getMessage());
            }
            FinishResult res = new FinishResult();
            res.quoteId = quoteId;
            res.lineCount = [SELECT COUNT() FROM QuoteLineItem WHERE QuoteId = :quoteId WITH USER_MODE];
            res.groupCount = [SELECT COUNT() FROM QuoteLineGroup WHERE QuoteId = :quoteId WITH USER_MODE];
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
        Set<Id> offeredGroupIds = new Set<Id>();
    }

    @TestVisible
    private static Plan buildContext(Id contractId) {
        if (contractId == null) {
            throw handled('A contract is required.');
        }
        List<Contract> contracts = [
            SELECT Id, ContractNumber, Account.Name, StartDate, EndDate, Status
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

        for (Asset a : assetSource.eligible(contractId)) {
            // An asset stamped with a group from a different contract does not belong to this amendment.
            if (a.Asset_Group__c != null && a.Asset_Group__r != null
                    && a.Asset_Group__r.Contract__c != null && a.Asset_Group__r.Contract__c != contractId) {
                continue;
            }
            p.assets.add(a);
        }
        p.ctx.totalAssets = p.assets.size();
        if (p.assets.isEmpty()) {
            p.ctx.reason = 'This contract has no active assets to amend.';
            return p;
        }

        // Groups: active asset groups on this contract that hold at least one eligible asset.
        Map<Id, List<Asset>> assetsByGroup = new Map<Id, List<Asset>>();
        for (Asset a : p.assets) {
            if (a.Asset_Group__c == null) {
                p.ctx.ungroupedAssets++;
                continue;
            }
            if (!assetsByGroup.containsKey(a.Asset_Group__c)) {
                assetsByGroup.put(a.Asset_Group__c, new List<Asset>());
            }
            assetsByGroup.get(a.Asset_Group__c).add(a);
        }
        if (!assetsByGroup.isEmpty()) {
            // OPTIONAL related-record labels (e.g. properties / sites linked to each asset group).
            // Leave empty unless the related-object add-on of the asset-group recipe is installed;
            // then fill it from the asset junction (see the Amend Contract recipe, Step 2).
            Map<Id, List<String>> propsByGroup = new Map<Id, List<String>>();
            for (Asset_Group__c g : [
                SELECT Id, Name, Sort_Order__c, Status__c
                FROM Asset_Group__c
                WHERE Id IN :assetsByGroup.keySet() AND Contract__c = :contractId
                WITH USER_MODE
                ORDER BY Sort_Order__c NULLS LAST, Name
            ]) {
                if (String.isNotBlank(g.Status__c) && g.Status__c != 'Active') {
                    continue;
                }
                GroupOption opt = new GroupOption();
                opt.id = g.Id;
                opt.name = g.Name;
                opt.sortOrder = g.Sort_Order__c == null ? null : g.Sort_Order__c.intValue();
                List<Asset> members = assetsByGroup.get(g.Id);
                opt.assetCount = members.size();
                Set<String> names = new Set<String>();
                for (Asset a : members) {
                    String n = a.Product2 != null && String.isNotBlank(a.Product2.Name) ? a.Product2.Name : a.Name;
                    if (names.size() < 3 && String.isNotBlank(n)) {
                        names.add(n);
                    }
                }
                opt.productNames = new List<String>(names);
                opt.properties = propsByGroup.containsKey(g.Id) ? propsByGroup.get(g.Id) : new List<String>();
                p.ctx.groups.add(opt);
                p.offeredGroupIds.add(g.Id);
            }
        }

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
    private static List<Asset> selectAssets(Plan p, String scope, List<Id> groupIds) {
        if (scope == SCOPE_ALL) {
            return p.assets;
        }
        if (scope != SCOPE_GROUPS) {
            throw handled('Choose All related assets or Select asset groups.');
        }
        Set<Id> wanted = new Set<Id>();
        for (Id gid : (groupIds == null ? new List<Id>() : groupIds)) {
            if (gid != null) {
                if (!p.offeredGroupIds.contains(gid)) {
                    throw handled('One of the selected groups is not on this contract.');
                }
                wanted.add(gid);
            }
        }
        if (wanted.isEmpty()) {
            throw handled('Select at least one asset group.');
        }
        List<Asset> out = new List<Asset>();
        for (Asset a : p.assets) {
            if (a.Asset_Group__c != null && wanted.contains(a.Asset_Group__c)) {
                out.add(a);
            }
        }
        if (out.isEmpty()) {
            throw handled('The selected groups have no active assets to amend.');
        }
        return out;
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