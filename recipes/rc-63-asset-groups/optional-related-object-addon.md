# RC-63 optional add-on: carry a custom related object through the lifecycle

Use this add-on when the customer links a **custom related object** to quote line groups (for example properties, sites, stores or locations), and those links must follow the groups onto assets and then back onto amendment and renewal quotes.

The quote-side setup is covered by the **RLM Quote Group Workspace (Groups, Linked Records, Line Editor)** recipe: the related object, the junction to QuoteLineGroup, and the UI for linking records. This add-on covers only the lifecycle part.

**How it was done before (source build):**
- Related object: `Property__c`.
- Quote junction: `Group_Property__c`, with Text fields `Quote_Line_Group_Id__c` and `Quote_Id__c`, a unique `Link_Key__c` (groupId-propertyId), and lookups `Property__c` and `Quote__c`.
- Asset junction: `Asset_Group_Property__c`, with a master-detail to `Asset_Group__c`, a lookup to `Property__c`, and a unique `Link_Key__c`.

The full code is below. To generalise it, rename consistently:

| Source name | Generic placeholder |
|---|---|
| `Property__c` | `{{RELATED_OBJECT}}` |
| `Group_Property__c` (quote junction) | `{{QUOTE_JUNCTION}}` |
| `Asset_Group_Property__c` (asset junction) | `{{ASSET_JUNCTION}}` |
| `Asset_Group_Properties__r` (child relationship) | `{{ASSET_JUNCTION_REL}}` |
| `AssetGroupPropertyService` | `AssetGroup{{RELATED_LABEL}}Service` |

## How the links flow
1. **Assetization.** `AssetGroupPropertySyncTrigger` calls `syncFromSourceQuotes` when an `Asset_Group__c` is inserted, or when its `Source_Order__c` or `Group_Key__c` changes. It finds the matching quote group on the source order's quote (joined on `Group_Key__c`) and copies that group's links into `{{ASSET_JUNCTION}}`.
2. **Rebuild on an amendment or renewal quote.** When the replay inserts a keyed QuoteLineGroup, `QuoteLineGroupPropertyTrigger` calls `applyToQuoteGroups`. It creates `{{QUOTE_JUNCTION}}` rows on the new group from the asset group's links, but only when the asset group's account matches the quote account.
3. **Safety net.** `QuoteLineItemPropertyTrigger` calls `onLinesInserted`, which queues `syncQuotes` for quotes that receive lifecycle lines (QuoteActionId set). It creates any missing links and repairs quote references. It never deletes links.
4. **Quote lookup.** `GroupPropertyTrigger` calls `fillQuoteFields`, which fills the real `Quote__c` lookup and the group name from the text Ids. Quotes can then show a related list.
5. **Backfill for existing data.** Run `AssetGroupPropertyService.backfill(accountIds)` from anonymous Apex.

## Steps
1. Create `{{ASSET_JUNCTION}}` with:
   - a master-detail to `Asset_Group__c`, with relationship name `{{ASSET_JUNCTION_REL}}`;
   - a lookup to `{{RELATED_OBJECT}}`;
   - a Text(80) `Link_Key__c`, unique and marked as an external Id.
2. Add `Quote__c` (lookup to Quote) and `Quote_Line_Group_Name__c` (Text 255) to `{{QUOTE_JUNCTION}}` if they are missing.
3. Copy the service, its test and the four triggers below, renaming them as in the table. Deploy with `--test-level RunSpecifiedTests --tests AssetGroup{{RELATED_LABEL}}ServiceTest`.
4. Add the new object and fields to the `Asset_Group_Access` permission set.
5. Backfill accounts that already have asset groups: `AssetGroupPropertyService.backfill(new Set<Id>{ '<accountId>' });`
6. Verify:
   - activate an order for a grouped quote that has links, and check that each asset group has `{{ASSET_JUNCTION}}` rows;
   - amend the contract, and check that each rebuilt group has the same linked records.
7. To show linked records in the Amend Contract group picker (companion recipe), restore the related-record query described in that recipe.

## Source code (example)

### `AssetGroupPropertyService.cls`
```apex
/**
 * Carries property links (Group_Property__c) through the contract.
 *
 *  Quote group  --(order assetized: Asset Group upserted)-->  Asset_Group_Property__c
 *  Asset Group  --(amend / renew / Refresh rebuilds groups)-->  Group_Property__c on the new quote group
 *
 * Quote groups and Asset Groups are joined on Group_Key__c (minted once, carried everywhere by AssetGroupKeys).
 * Also fills Group_Property__c.Quote__c / Quote_Line_Group_Name__c so quotes can show a Properties related list.
 *
 * Runs as system (without sharing): it mirrors links the user already created and is invoked from triggers
 * during assetization and quote creation. Every entry point is bulkified and idempotent.
 */
public without sharing class AssetGroupPropertyService {

    // ------------------------------------------------------------------ Group_Property__c fields

    /** before insert / before update on Group_Property__c. */
    public static void fillQuoteFields(List<Group_Property__c> links) {
        Set<Id> groupIds = new Set<Id>();
        for (Group_Property__c l : links) {
            Id quoteId = toId(l.Quote_Id__c, Quote.SObjectType);
            if (quoteId != null) { l.Quote__c = quoteId; }
            Id groupId = toId(l.Quote_Line_Group_Id__c, QuoteLineGroup.SObjectType);
            if (groupId != null) { groupIds.add(groupId); }
        }
        if (groupIds.isEmpty()) { return; }
        Map<Id, QuoteLineGroup> groups = new Map<Id, QuoteLineGroup>(
            [SELECT Id, Name FROM QuoteLineGroup WHERE Id IN :groupIds]);
        for (Group_Property__c l : links) {
            Id groupId = toId(l.Quote_Line_Group_Id__c, QuoteLineGroup.SObjectType);
            if (groupId != null && groups.containsKey(groupId)) { l.Quote_Line_Group_Name__c = groups.get(groupId).Name; }
        }
    }

    // ------------------------------------------------------------------ capture: quote group -> asset group

    /** after insert / update on Asset_Group__c: copy links from the matching group on the source order's quote. */
    public static void syncFromSourceQuotes(Set<Id> assetGroupIds) {
        if (assetGroupIds == null || assetGroupIds.isEmpty()) { return; }
        List<Asset_Group__c> ags = [
            SELECT Id, Group_Key__c, Source_Order__r.QuoteId
            FROM Asset_Group__c
            WHERE Id IN :assetGroupIds AND Group_Key__c != null AND Source_Order__r.QuoteId != null];
        if (ags.isEmpty()) { return; }
        Set<Id> quoteIds = new Set<Id>();
        Set<String> keys = new Set<String>();
        for (Asset_Group__c ag : ags) { quoteIds.add(ag.Source_Order__r.QuoteId); keys.add(ag.Group_Key__c); }

        // (quoteId|key) -> quote group id
        Map<String, Id> qlgByQuoteKey = new Map<String, Id>();
        for (QuoteLineGroup g : [SELECT Id, QuoteId, Group_Key__c FROM QuoteLineGroup
                                 WHERE QuoteId IN :quoteIds AND Group_Key__c IN :keys]) {
            qlgByQuoteKey.put(g.QuoteId + '|' + g.Group_Key__c, g.Id);
        }
        Map<Id, Id> sourceGroupByAg = new Map<Id, Id>();
        for (Asset_Group__c ag : ags) {
            Id qlg = qlgByQuoteKey.get(ag.Source_Order__r.QuoteId + '|' + ag.Group_Key__c);
            if (qlg != null) { sourceGroupByAg.put(ag.Id, qlg); }
        }
        replaceFromQuoteGroups(sourceGroupByAg);
    }

    /**
     * One-time / repair: for each asset group use the source quote group's links; if it has none, use the most
     * recent quote group with the same key that has links. Returns the number of links written.
     */
    public static Integer backfill(Set<Id> accountIds) {
        List<Asset_Group__c> ags = [
            SELECT Id, Group_Key__c, Source_Order__r.QuoteId FROM Asset_Group__c
            WHERE Account__c IN :accountIds AND Group_Key__c != null];
        if (ags.isEmpty()) { return 0; }
        Set<String> keys = new Set<String>();
        for (Asset_Group__c ag : ags) { keys.add(ag.Group_Key__c); }

        // Every quote group with these keys that actually has links, newest first.
        Map<String, Integer> linkCountByGroup = new Map<String, Integer>();
        Set<String> groupIdText = new Set<String>();
        List<QuoteLineGroup> candidates = [SELECT Id, QuoteId, Group_Key__c, CreatedDate FROM QuoteLineGroup
                                           WHERE Group_Key__c IN :keys ORDER BY CreatedDate DESC];
        for (QuoteLineGroup g : candidates) { groupIdText.add(String.valueOf(g.Id)); }
        for (AggregateResult ar : [SELECT Quote_Line_Group_Id__c gid, COUNT(Id) n FROM Group_Property__c
                                   WHERE Quote_Line_Group_Id__c IN :groupIdText GROUP BY Quote_Line_Group_Id__c]) {
            linkCountByGroup.put((String) ar.get('gid'), (Integer) ar.get('n'));
        }
        Map<Id, Id> sourceGroupByAg = new Map<Id, Id>();
        for (Asset_Group__c ag : ags) {
            Id preferred;
            Id fallback;
            for (QuoteLineGroup g : candidates) {
                if (g.Group_Key__c != ag.Group_Key__c || !linkCountByGroup.containsKey(String.valueOf(g.Id))) { continue; }
                if (ag.Source_Order__r != null && g.QuoteId == ag.Source_Order__r.QuoteId) { preferred = g.Id; }
                if (fallback == null) { fallback = g.Id; }
            }
            Id chosen = preferred != null ? preferred : fallback;
            if (chosen != null) { sourceGroupByAg.put(ag.Id, chosen); }
        }
        return replaceFromQuoteGroups(sourceGroupByAg);
    }

    /**
     * Replaces each asset group's Asset_Group_Property__c set with the links of its source quote group,
     * ONLY when that quote group has at least one link (older quotes without links never wipe the contract).
     */
    @TestVisible
    private static Integer replaceFromQuoteGroups(Map<Id, Id> sourceGroupByAg) {
        if (sourceGroupByAg.isEmpty()) { return 0; }
        Set<String> groupIdText = new Set<String>();
        for (Id qlg : sourceGroupByAg.values()) { groupIdText.add(String.valueOf(qlg)); }
        Map<String, Set<Id>> propsByGroup = new Map<String, Set<Id>>();
        for (Group_Property__c l : [SELECT Quote_Line_Group_Id__c, Property__c FROM Group_Property__c
                                    WHERE Quote_Line_Group_Id__c IN :groupIdText AND Property__c != null]) {
            if (!propsByGroup.containsKey(l.Quote_Line_Group_Id__c)) { propsByGroup.put(l.Quote_Line_Group_Id__c, new Set<Id>()); }
            propsByGroup.get(l.Quote_Line_Group_Id__c).add(l.Property__c);
        }
        Map<Id, Set<Id>> desired = new Map<Id, Set<Id>>();
        for (Id agId : sourceGroupByAg.keySet()) {
            Set<Id> props = propsByGroup.get(String.valueOf(sourceGroupByAg.get(agId)));
            if (props != null && !props.isEmpty()) { desired.put(agId, props); }
        }
        if (desired.isEmpty()) { return 0; }

        List<Asset_Group_Property__c> toDelete = new List<Asset_Group_Property__c>();
        Map<Id, Set<Id>> existing = new Map<Id, Set<Id>>();
        for (Asset_Group_Property__c agp : [SELECT Id, Asset_Group__c, Property__c FROM Asset_Group_Property__c
                                            WHERE Asset_Group__c IN :desired.keySet()]) {
            if (agp.Property__c == null || !desired.get(agp.Asset_Group__c).contains(agp.Property__c)) {
                toDelete.add(agp);
            } else {
                if (!existing.containsKey(agp.Asset_Group__c)) { existing.put(agp.Asset_Group__c, new Set<Id>()); }
                existing.get(agp.Asset_Group__c).add(agp.Property__c);
            }
        }
        List<Asset_Group_Property__c> toInsert = new List<Asset_Group_Property__c>();
        for (Id agId : desired.keySet()) {
            for (Id propId : desired.get(agId)) {
                if (existing.containsKey(agId) && existing.get(agId).contains(propId)) { continue; }
                toInsert.add(new Asset_Group_Property__c(Asset_Group__c = agId, Property__c = propId,
                    Link_Key__c = String.valueOf(agId) + '-' + String.valueOf(propId)));
            }
        }
        if (!toDelete.isEmpty()) { delete toDelete; }
        if (!toInsert.isEmpty()) { Database.insert(toInsert, false); }
        return toInsert.size();
    }

    // ------------------------------------------------------------------ restore: asset group -> quote group

    /** after insert on QuoteLineGroup: recreate property links on groups rebuilt from an Asset Group. */
    public static Integer applyToQuoteGroups(List<QuoteLineGroup> groups) {
        Set<String> keys = new Set<String>();
        Set<Id> quoteIds = new Set<Id>();
        for (QuoteLineGroup g : groups) {
            if (g.Group_Key__c != null && g.QuoteId != null) { keys.add(g.Group_Key__c); quoteIds.add(g.QuoteId); }
        }
        if (keys.isEmpty()) { return 0; }
        Map<String, Asset_Group__c> agByKey = new Map<String, Asset_Group__c>();
        for (Asset_Group__c ag : [SELECT Id, Group_Key__c, Account__c,
                                         (SELECT Property__c FROM Asset_Group_Properties__r WHERE Property__c != null)
                                  FROM Asset_Group__c WHERE Group_Key__c IN :keys]) {
            agByKey.put(ag.Group_Key__c, ag);
        }
        if (agByKey.isEmpty()) { return 0; }
        Map<Id, Id> accountByQuote = new Map<Id, Id>();
        for (Quote q : [SELECT Id, AccountId, QuoteAccountId FROM Quote WHERE Id IN :quoteIds]) {
            accountByQuote.put(q.Id, q.QuoteAccountId != null ? q.QuoteAccountId : q.AccountId);
        }
        List<Group_Property__c> toInsert = new List<Group_Property__c>();
        for (QuoteLineGroup g : groups) {
            Asset_Group__c ag = g.Group_Key__c == null ? null : agByKey.get(g.Group_Key__c);
            if (ag == null || ag.Asset_Group_Properties__r.isEmpty()) { continue; }
            if (ag.Account__c != null && ag.Account__c != accountByQuote.get(g.QuoteId)) { continue; }
            for (Asset_Group_Property__c agp : ag.Asset_Group_Properties__r) {
                toInsert.add(new Group_Property__c(
                    Quote_Id__c = String.valueOf(g.QuoteId), Quote__c = g.QuoteId,
                    Quote_Line_Group_Id__c = String.valueOf(g.Id), Quote_Line_Group_Name__c = g.Name,
                    Property__c = agp.Property__c,
                    Link_Key__c = String.valueOf(g.Id) + '-' + String.valueOf(agp.Property__c)));
            }
        }
        if (toInsert.isEmpty()) { return 0; }
        Integer ok = 0;
        for (Database.SaveResult sr : Database.insert(toInsert, false)) { if (sr.isSuccess()) { ok++; } }
        return ok;
    }

    // ------------------------------------------------------------------ quote-level sync / repair

    /**
     * Brings amendment / renewal quotes up to date: creates the missing property links for every keyed group
     * (from its contract Asset Group) and repairs Quote__c / Quote_Id__c / group name on existing links.
     * Idempotent (unique Link_Key__c); never deletes links. Returns the number of links created.
     */
    public static Integer syncQuotes(Set<Id> quoteIds) {
        if (quoteIds == null || quoteIds.isEmpty()) { return 0; }
        List<QuoteLineGroup> groups = [SELECT Id, Name, QuoteId, Group_Key__c FROM QuoteLineGroup
                                       WHERE QuoteId IN :quoteIds AND Group_Key__c != null];
        if (groups.isEmpty()) { return 0; }
        Integer created = applyToQuoteGroups(groups);

        Map<String, QuoteLineGroup> groupById = new Map<String, QuoteLineGroup>();
        for (QuoteLineGroup g : groups) { groupById.put(String.valueOf(g.Id), g); }
        List<Group_Property__c> repairs = new List<Group_Property__c>();
        for (Group_Property__c l : [SELECT Id, Quote__c, Quote_Id__c, Quote_Line_Group_Id__c, Quote_Line_Group_Name__c
                                    FROM Group_Property__c WHERE Quote_Line_Group_Id__c IN :groupById.keySet()]) {
            QuoteLineGroup g = groupById.get(l.Quote_Line_Group_Id__c);
            if (l.Quote__c != g.QuoteId || l.Quote_Id__c != String.valueOf(g.QuoteId) || l.Quote_Line_Group_Name__c != g.Name) {
                repairs.add(new Group_Property__c(Id = l.Id, Quote__c = g.QuoteId,
                    Quote_Id__c = String.valueOf(g.QuoteId), Quote_Line_Group_Name__c = g.Name));
            }
        }
        if (!repairs.isEmpty()) { Database.update(repairs, false); }
        return created;
    }

    @InvocableMethod(label='Sync Group Properties on Quote'
                     description='Creates missing property links on amendment / renewal quote groups from the contract Asset Groups and repairs their quote references.'
                     category='Asset Groups')
    public static List<Integer> syncQuotesFromFlow(List<Id> quoteIds) {
        Integer n = syncQuotes(new Set<Id>(quoteIds));
        List<Integer> out = new List<Integer>();
        for (Id i : quoteIds) { out.add(n); }
        return out;
    }

    private static Set<Id> syncedThisTransaction = new Set<Id>();

    /** after insert on QuoteLineItem: lifecycle lines (QuoteActionId set) queue a sync of their quote. */
    public static void onLinesInserted(List<QuoteLineItem> lines) {
        Set<Id> ids = new Set<Id>();
        for (QuoteLineItem l : lines) {
            if (l.QuoteActionId != null && l.QuoteId != null && !syncedThisTransaction.contains(l.QuoteId)) { ids.add(l.QuoteId); }
        }
        if (ids.isEmpty()) { return; }
        syncedThisTransaction.addAll(ids);
        if (System.isQueueable() || System.isBatch() || System.isFuture()
                || Limits.getQueueableJobs() >= Limits.getLimitQueueableJobs()) {
            syncQuotes(ids);
        } else {
            System.enqueueJob(new SyncJob(ids));
        }
    }

    public class SyncJob implements Queueable {
        private Set<Id> quoteIds;
        public SyncJob(Set<Id> quoteIds) { this.quoteIds = quoteIds; }
        public void execute(QueueableContext ctx) {
            try { syncQuotes(quoteIds); }
            catch (Exception e) { System.debug(LoggingLevel.ERROR, 'Group property sync failed: ' + e.getMessage()); }
        }
    }

    // ------------------------------------------------------------------ helpers

    private static Id toId(String value, Schema.SObjectType expected) {
        if (String.isBlank(value)) { return null; }
        try {
            Id i = Id.valueOf(value.trim());
            return i.getSobjectType() == expected ? i : null;
        } catch (Exception e) {
            return null;
        }
    }
}
```

### `AssetGroupPropertySyncTrigger.trigger`
```apex
trigger AssetGroupPropertySyncTrigger on Asset_Group__c (after insert, after update) {
    Set<Id> ids = new Set<Id>();
    for (Asset_Group__c ag : Trigger.new) {
        Asset_Group__c old = Trigger.isUpdate ? Trigger.oldMap.get(ag.Id) : null;
        if (old == null || old.Source_Order__c != ag.Source_Order__c || old.Group_Key__c != ag.Group_Key__c) {
            ids.add(ag.Id);
        }
    }
    if (ids.isEmpty()) { return; }
    try {
        AssetGroupPropertyService.syncFromSourceQuotes(ids);
    } catch (Exception e) {
        System.debug(LoggingLevel.ERROR, 'AssetGroupPropertySyncTrigger: ' + e.getMessage());
    }
}
```

### `QuoteLineGroupPropertyTrigger.trigger`
```apex
trigger QuoteLineGroupPropertyTrigger on QuoteLineGroup (after insert) {
    try {
        AssetGroupPropertyService.applyToQuoteGroups(Trigger.new);
    } catch (Exception e) {
        System.debug(LoggingLevel.ERROR, 'QuoteLineGroupPropertyTrigger: ' + e.getMessage());
    }
}
```

### `QuoteLineItemPropertyTrigger.trigger`
```apex
trigger QuoteLineItemPropertyTrigger on QuoteLineItem (after insert) {
    try {
        AssetGroupPropertyService.onLinesInserted(Trigger.new);
    } catch (Exception e) {
        System.debug(LoggingLevel.ERROR, 'QuoteLineItemPropertyTrigger: ' + e.getMessage());
    }
}
```

### `GroupPropertyTrigger.trigger`
```apex
trigger GroupPropertyTrigger on Group_Property__c (before insert, before update) {
    try {
        AssetGroupPropertyService.fillQuoteFields(Trigger.new);
    } catch (Exception e) {
        System.debug(LoggingLevel.ERROR, 'GroupPropertyTrigger: ' + e.getMessage());
    }
}
```

### `Asset_Group_Property__c.object-meta.xml`
```xml
<?xml version="1.0" encoding="UTF-8"?>
<CustomObject xmlns="http://soap.sforce.com/2006/04/metadata">
    <actionOverrides>
        <actionName>Accept</actionName>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>Accept</actionName>
        <formFactor>Large</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>Accept</actionName>
        <formFactor>Small</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>CancelEdit</actionName>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>CancelEdit</actionName>
        <formFactor>Large</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>CancelEdit</actionName>
        <formFactor>Small</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>Clone</actionName>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>Clone</actionName>
        <formFactor>Large</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>Clone</actionName>
        <formFactor>Small</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>Delete</actionName>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>Delete</actionName>
        <formFactor>Large</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>Delete</actionName>
        <formFactor>Small</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>Edit</actionName>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>Edit</actionName>
        <formFactor>Large</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>Edit</actionName>
        <formFactor>Small</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>List</actionName>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>List</actionName>
        <formFactor>Large</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>List</actionName>
        <formFactor>Small</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>New</actionName>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>New</actionName>
        <formFactor>Large</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>New</actionName>
        <formFactor>Small</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>SaveEdit</actionName>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>SaveEdit</actionName>
        <formFactor>Large</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>SaveEdit</actionName>
        <formFactor>Small</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>Tab</actionName>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>Tab</actionName>
        <formFactor>Large</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>Tab</actionName>
        <formFactor>Small</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>View</actionName>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>View</actionName>
        <formFactor>Large</formFactor>
        <type>Default</type>
    </actionOverrides>
    <actionOverrides>
        <actionName>View</actionName>
        <formFactor>Small</formFactor>
        <type>Default</type>
    </actionOverrides>
    <allowInChatterGroups>false</allowInChatterGroups>
    <compactLayoutAssignment>SYSTEM</compactLayoutAssignment>
    <deploymentStatus>Deployed</deploymentStatus>
    <description>Properties linked to a contract Asset Group. Captured from the source quote group on assetization and restored onto amendment / renewal / refreshed quote groups.</description>
    <enableActivities>false</enableActivities>
    <enableBulkApi>true</enableBulkApi>
    <enableFeeds>false</enableFeeds>
    <enableHistory>false</enableHistory>
    <enableLicensing>false</enableLicensing>
    <enableReports>true</enableReports>
    <enableSearch>false</enableSearch>
    <enableSharing>true</enableSharing>
    <enableStreamingApi>true</enableStreamingApi>
    <externalSharingModel>ControlledByParent</externalSharingModel>
    <label>Asset Group Property</label>
    <nameField>
        <displayFormat>AGP-{00000}</displayFormat>
        <label>Asset Group Property Number</label>
        <type>AutoNumber</type>
    </nameField>
    <pluralLabel>Asset Group Properties</pluralLabel>
    <searchLayouts></searchLayouts>
    <sharingModel>ControlledByParent</sharingModel>
    <visibility>Public</visibility>
</CustomObject>
```

### `Asset_Group__c.field-meta.xml`
```xml
<?xml version="1.0" encoding="UTF-8"?>
<CustomField xmlns="http://soap.sforce.com/2006/04/metadata">
    <fullName>Asset_Group__c</fullName>
    <label>Asset Group</label>
    <referenceTo>Asset_Group__c</referenceTo>
    <relationshipLabel>Properties</relationshipLabel>
    <relationshipName>Asset_Group_Properties</relationshipName>
    <relationshipOrder>0</relationshipOrder>
    <reparentableMasterDetail>false</reparentableMasterDetail>
    <trackTrending>false</trackTrending>
    <type>MasterDetail</type>
    <writeRequiresMasterRead>false</writeRequiresMasterRead>
</CustomField>
```

### `Property__c.field-meta.xml`
```xml
<?xml version="1.0" encoding="UTF-8"?>
<CustomField xmlns="http://soap.sforce.com/2006/04/metadata">
    <fullName>Property__c</fullName>
    <deleteConstraint>SetNull</deleteConstraint>
    <label>Property</label>
    <referenceTo>Property__c</referenceTo>
    <relationshipLabel>Asset Groups</relationshipLabel>
    <relationshipName>Asset_Group_Properties</relationshipName>
    <required>false</required>
    <trackTrending>false</trackTrending>
    <type>Lookup</type>
</CustomField>
```

### `Link_Key__c.field-meta.xml`
```xml
<?xml version="1.0" encoding="UTF-8"?>
<CustomField xmlns="http://soap.sforce.com/2006/04/metadata">
    <fullName>Link_Key__c</fullName>
    <caseSensitive>false</caseSensitive>
    <description>assetGroupId-propertyId; prevents duplicate links.</description>
    <externalId>true</externalId>
    <label>Link Key</label>
    <length>37</length>
    <required>false</required>
    <trackTrending>false</trackTrending>
    <type>Text</type>
    <unique>true</unique>
</CustomField>
```

### `AssetGroupPropertyServiceTest.cls`
```apex
@isTest
private class AssetGroupPropertyServiceTest {

    private static final String KEY = 'agp-test-key-1';

    private class Fixture {
        Account acct;
        List<Property__c> props;
        Quote sourceQuote;
        QuoteLineGroup sourceGroup;
        Order ord;
    }

    private static Quote newQuote(Account a, String name) {
        Opportunity opp = new Opportunity(Name = name + ' Opp', AccountId = a.Id, StageName = 'Prospecting',
                                          CloseDate = Date.today().addDays(30));
        insert opp;
        Quote q = new Quote(Name = name, OpportunityId = opp.Id, Pricebook2Id = Test.getStandardPricebookId());
        insert q;
        return q;
    }

    private static Group_Property__c link(Quote q, QuoteLineGroup g, Property__c p) {
        return new Group_Property__c(Quote_Id__c = String.valueOf(q.Id), Quote_Line_Group_Id__c = String.valueOf(g.Id),
                                     Property__c = p.Id, Link_Key__c = String.valueOf(g.Id) + '-' + String.valueOf(p.Id));
    }

    private static Fixture fixture(Boolean withLinks) {
        Fixture f = new Fixture();
        f.acct = new Account(Name = 'AGP Co');
        insert f.acct;
        f.props = new List<Property__c>{
            new Property__c(Name = 'Prop A', Account__c = f.acct.Id),
            new Property__c(Name = 'Prop B', Account__c = f.acct.Id)
        };
        insert f.props;
        f.sourceQuote = newQuote(f.acct, 'Source Quote');
        f.sourceGroup = new QuoteLineGroup(QuoteId = f.sourceQuote.Id, Name = 'North', Group_Key__c = KEY);
        insert f.sourceGroup;
        if (withLinks) {
            insert new List<Group_Property__c>{ link(f.sourceQuote, f.sourceGroup, f.props[0]), link(f.sourceQuote, f.sourceGroup, f.props[1]) };
        }
        f.ord = new Order(AccountId = f.acct.Id, EffectiveDate = Date.today(), Status = 'Draft',
                          Pricebook2Id = Test.getStandardPricebookId(), QuoteId = f.sourceQuote.Id);
        insert f.ord;
        return f;
    }

    @isTest
    static void groupProperty_FillsQuoteLookupAndGroupName() {
        Fixture f = fixture(true);
        Group_Property__c l = [SELECT Quote__c, Quote_Line_Group_Name__c FROM Group_Property__c LIMIT 1];
        Assert.areEqual(f.sourceQuote.Id, l.Quote__c, 'Quote lookup filled from Quote_Id__c');
        Assert.areEqual('North', l.Quote_Line_Group_Name__c, 'Group name filled');
    }

    @isTest
    static void capture_CopiesLinksOntoAssetGroup() {
        Fixture f = fixture(true);
        Test.startTest();
        Asset_Group__c ag = new Asset_Group__c(Name = 'North', Group_Key__c = KEY, Account__c = f.acct.Id, Source_Order__c = f.ord.Id);
        insert ag;
        Test.stopTest();
        Assert.areEqual(2, [SELECT COUNT() FROM Asset_Group_Property__c WHERE Asset_Group__c = :ag.Id],
            'Both properties carried to the asset group');
    }

    @isTest
    static void capture_ReplacesWhenSourceHasLinks_KeepsWhenSourceHasNone() {
        Fixture f = fixture(true);
        Asset_Group__c ag = new Asset_Group__c(Name = 'North', Group_Key__c = KEY, Account__c = f.acct.Id, Source_Order__c = f.ord.Id);
        insert ag;

        // A later amendment quote whose group only has Prop A -> asset group is replaced to Prop A only.
        Quote amend = newQuote(f.acct, 'Amendment');
        QuoteLineGroup amendGroup = [SELECT Id FROM QuoteLineGroup WHERE QuoteId = :amend.Id AND Group_Key__c = :KEY LIMIT 1].isEmpty()
            ? null : [SELECT Id FROM QuoteLineGroup WHERE QuoteId = :amend.Id AND Group_Key__c = :KEY LIMIT 1];
        if (amendGroup == null) {
            amendGroup = new QuoteLineGroup(QuoteId = amend.Id, Name = 'North', Group_Key__c = KEY);
            insert amendGroup;
        }
        delete [SELECT Id FROM Group_Property__c WHERE Quote_Line_Group_Id__c = :String.valueOf(amendGroup.Id)];
        insert link(amend, amendGroup, f.props[0]);
        Order ord2 = new Order(AccountId = f.acct.Id, EffectiveDate = Date.today(), Status = 'Draft',
                               Pricebook2Id = Test.getStandardPricebookId(), QuoteId = amend.Id);
        insert ord2;
        update new Asset_Group__c(Id = ag.Id, Source_Order__c = ord2.Id);
        List<Asset_Group_Property__c> now = [SELECT Property__c FROM Asset_Group_Property__c WHERE Asset_Group__c = :ag.Id];
        Assert.areEqual(1, now.size(), 'Replaced with the amendment group set');
        Assert.areEqual(f.props[0].Id, now[0].Property__c);

        // An order from a quote whose group has NO links keeps the current set.
        Quote bare = newQuote(f.acct, 'Bare');
        insert new QuoteLineGroup(QuoteId = bare.Id, Name = 'North', Group_Key__c = 'agp-other-key');
        Order ord3 = new Order(AccountId = f.acct.Id, EffectiveDate = Date.today(), Status = 'Draft',
                               Pricebook2Id = Test.getStandardPricebookId(), QuoteId = bare.Id);
        insert ord3;
        update new Asset_Group__c(Id = ag.Id, Source_Order__c = ord3.Id);
        Assert.areEqual(1, [SELECT COUNT() FROM Asset_Group_Property__c WHERE Asset_Group__c = :ag.Id],
            'A source quote without links never wipes the contract');
    }

    @isTest
    static void restore_NewQuoteGroupWithKeyGetsLinks() {
        Fixture f = fixture(true);
        insert new Asset_Group__c(Name = 'North', Group_Key__c = KEY, Account__c = f.acct.Id, Source_Order__c = f.ord.Id);
        Quote amend = newQuote(f.acct, 'Amendment');
        Test.startTest();
        QuoteLineGroup g = new QuoteLineGroup(QuoteId = amend.Id, Name = 'North', Group_Key__c = KEY);
        insert g;
        Test.stopTest();
        List<Group_Property__c> links = [SELECT Quote__c, Quote_Line_Group_Name__c FROM Group_Property__c
                                         WHERE Quote_Line_Group_Id__c = :String.valueOf(g.Id)];
        Assert.areEqual(2, links.size(), 'Both properties restored on the rebuilt group');
        Assert.areEqual(amend.Id, links[0].Quote__c);
        Assert.areEqual('North', links[0].Quote_Line_Group_Name__c);
        // Re-running is harmless (unique Link_Key__c).
        Assert.areEqual(0, AssetGroupPropertyService.applyToQuoteGroups(new List<QuoteLineGroup>{ g }), 'No duplicates');
    }

    @isTest
    static void restore_SkipsQuotesOnAnotherAccount() {
        Fixture f = fixture(true);
        insert new Asset_Group__c(Name = 'North', Group_Key__c = KEY, Account__c = f.acct.Id, Source_Order__c = f.ord.Id);
        Account other = new Account(Name = 'Other Co');
        insert other;
        Quote q = newQuote(other, 'Other Quote');
        QuoteLineGroup g = new QuoteLineGroup(QuoteId = q.Id, Name = 'North', Group_Key__c = KEY);
        insert g;
        Assert.areEqual(0, [SELECT COUNT() FROM Group_Property__c WHERE Quote_Line_Group_Id__c = :String.valueOf(g.Id)],
            'Properties never cross accounts');
    }

    @isTest
    static void backfill_FallsBackToMostRecentQuoteWithLinks() {
        Fixture f = fixture(true);
        // Asset group whose source order's quote has no links for this key.
        Quote amend = newQuote(f.acct, 'Amendment No Links');
        Order ord2 = new Order(AccountId = f.acct.Id, EffectiveDate = Date.today(), Status = 'Draft',
                               Pricebook2Id = Test.getStandardPricebookId(), QuoteId = amend.Id);
        insert ord2;
        Asset_Group__c ag = new Asset_Group__c(Name = 'North', Group_Key__c = KEY, Account__c = f.acct.Id, Source_Order__c = ord2.Id);
        insert ag;
        Assert.areEqual(0, [SELECT COUNT() FROM Asset_Group_Property__c WHERE Asset_Group__c = :ag.Id], 'Nothing to capture yet');

        Integer written = AssetGroupPropertyService.backfill(new Set<Id>{ f.acct.Id });

        Assert.areEqual(2, written, 'Backfilled from the original quote group');
        Assert.areEqual(2, [SELECT COUNT() FROM Asset_Group_Property__c WHERE Asset_Group__c = :ag.Id]);
    }

    @isTest
    static void syncQuotes_BackfillsExistingAmendmentGroupsAndRepairsRefs() {
        Fixture f = fixture(true);
        // Amendment quote whose groups existed BEFORE the contract had properties (like the Nov 6 quotes).
        Quote amend = newQuote(f.acct, 'Old Amendment');
        QuoteLineGroup g = new QuoteLineGroup(QuoteId = amend.Id, Name = 'North', Group_Key__c = KEY);
        insert g;
        Assert.areEqual(0, [SELECT COUNT() FROM Group_Property__c WHERE Quote_Line_Group_Id__c = :String.valueOf(g.Id)]);
        Asset_Group__c ag = new Asset_Group__c(Name = 'North', Group_Key__c = KEY, Account__c = f.acct.Id, Source_Order__c = f.ord.Id);
        insert ag;

        Test.startTest();
        List<Integer> created = AssetGroupPropertyService.syncQuotesFromFlow(new List<Id>{ amend.Id });
        Test.stopTest();

        Assert.areEqual(2, created[0], 'Both contract properties linked to the existing group');
        for (Group_Property__c l : [SELECT Quote__c, Quote_Id__c, Quote_Line_Group_Name__c FROM Group_Property__c
                                    WHERE Quote_Line_Group_Id__c = :String.valueOf(g.Id)]) {
            Assert.areEqual(amend.Id, l.Quote__c, 'Quote lookup points at the amendment');
            Assert.areEqual(String.valueOf(amend.Id), l.Quote_Id__c);
            Assert.areEqual('North', l.Quote_Line_Group_Name__c);
        }
        Assert.areEqual(0, AssetGroupPropertyService.syncQuotes(new Set<Id>{ amend.Id }), 'Second run creates nothing');
        Assert.areEqual(2, [SELECT COUNT() FROM Group_Property__c WHERE Quote_Line_Group_Id__c = :String.valueOf(g.Id)]);
    }

    @isTest
    static void syncQuotes_RepairsStaleGroupName() {
        Fixture f = fixture(true);
        update new QuoteLineGroup(Id = f.sourceGroup.Id, Name = 'North Renamed');
        AssetGroupPropertyService.syncQuotes(new Set<Id>{ f.sourceQuote.Id });
        for (Group_Property__c l : [SELECT Quote_Line_Group_Name__c FROM Group_Property__c
                                    WHERE Quote_Line_Group_Id__c = :String.valueOf(f.sourceGroup.Id)]) {
            Assert.areEqual('North Renamed', l.Quote_Line_Group_Name__c, 'Group name repaired');
        }
    }

    @isTest
    static void lifecycleLines_QueueQuoteSync() {
        Fixture f = fixture(true);
        Asset a = new Asset(Name = 'North Asset', AccountId = f.acct.Id);
        insert a;
        Quote amend = newQuote(f.acct, 'Amend With Lines');
        QuoteLineGroup g = new QuoteLineGroup(QuoteId = amend.Id, Name = 'North', Group_Key__c = KEY);
        insert g;
        insert new Asset_Group__c(Name = 'North', Group_Key__c = KEY, Account__c = f.acct.Id, Source_Order__c = f.ord.Id);
        Product2 p = new Product2(Name = 'AGP Product', IsActive = true);
        insert p;
        PricebookEntry pbe = new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = p.Id, UnitPrice = 1, IsActive = true);
        insert pbe;
        QuoteAction qa = new QuoteAction(QuoteId = amend.Id, Type = 'No Change', SourceAssetId = a.Id);
        insert qa;

        Test.startTest();
        insert new QuoteLineItem(QuoteId = amend.Id, PricebookEntryId = pbe.Id, Product2Id = p.Id, Quantity = 0,
                                 StartQuantity = 1, UnitPrice = 1, QuoteLineGroupId = g.Id, QuoteActionId = qa.Id);
        Test.stopTest();

        Assert.areEqual(2, [SELECT COUNT() FROM Group_Property__c WHERE Quote_Line_Group_Id__c = :String.valueOf(g.Id)],
            'Amendment lines trigger the property sync for their quote');
    }
}
```
