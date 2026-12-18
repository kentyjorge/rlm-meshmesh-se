/**
 * Keeps Quote_Merged_Line__c in sync with quote lines: one record per product + net unit price per quote,
 * with quantity and total summed. The quote document's Extract data mapper reads these records.
 */
public without sharing class QLM_MergedLineService {

    @InvocableMethod(label='Rebuild Quote Merged Lines' description='Rebuilds the merged lines (product + net unit price) for the given quotes')
    public static void rebuildInvocable(List<Id> quoteIds) {
        rebuild(new Set<Id>(quoteIds));
    }

    /** Called from the QuoteLineItem trigger. Never throws, so quote saves are never blocked. */
    public static void rebuildSafely(Set<Id> quoteIds) {
        if (quoteIds == null || quoteIds.isEmpty()) { return; }
        Savepoint sp = Database.setSavepoint();
        try {
            rebuild(quoteIds);
        } catch (Exception e) {
            Database.rollback(sp);
            System.debug(LoggingLevel.ERROR, 'Quote merged line rebuild failed: ' + e.getMessage());
        }
    }

    public static void rebuild(Set<Id> quoteIds) {
        quoteIds.remove(null);
        if (quoteIds.isEmpty()) { return; }
        Map<Id, List<QuoteLineItem>> linesByQuote = new Map<Id, List<QuoteLineItem>>();
        for (Id q : quoteIds) { linesByQuote.put(q, new List<QuoteLineItem>()); }
        for (QuoteLineItem l : [SELECT Id, QuoteId, QuoteLineGroupId, Product2Id, Product2.Name, RLM_ProductName__c, Quantity,
                                       NetUnitPrice, NetTotalPrice, SortOrder
                                FROM QuoteLineItem WHERE QuoteId IN :quoteIds ORDER BY SortOrder, Id]) {
            linesByQuote.get(l.QuoteId).add(l);
        }
        List<Quote_Merged_Line__c> fresh = new List<Quote_Merged_Line__c>();
        for (Id q : linesByQuote.keySet()) { fresh.addAll(buildRecords(q, linesByQuote.get(q))); }
        delete [SELECT Id FROM Quote_Merged_Line__c WHERE Quote__c IN :quoteIds];
        if (!fresh.isEmpty()) { insert fresh; }
        rebuildGroups(quoteIds, linesByQuote);
    }

    // ---------- Doc groups (Appendix A: one row per quote line group) ----------

    /** Called from the QuoteLineGroup and Group_Property__c triggers. Never throws. */
    public static void rebuildGroupsSafely(Set<Id> quoteIds) {
        if (quoteIds == null || quoteIds.isEmpty()) { return; }
        Savepoint sp = Database.setSavepoint();
        try {
            quoteIds.remove(null);
            if (quoteIds.isEmpty()) { return; }
            Map<Id, List<QuoteLineItem>> linesByQuote = new Map<Id, List<QuoteLineItem>>();
            for (Id q : quoteIds) { linesByQuote.put(q, new List<QuoteLineItem>()); }
            for (QuoteLineItem l : [SELECT Id, QuoteId, QuoteLineGroupId, NetTotalPrice
                                    FROM QuoteLineItem WHERE QuoteId IN :quoteIds]) {
                linesByQuote.get(l.QuoteId).add(l);
            }
            rebuildGroups(quoteIds, linesByQuote);
        } catch (Exception e) {
            Database.rollback(sp);
            System.debug(LoggingLevel.ERROR, 'Quote doc group rebuild failed: ' + e.getMessage());
        }
    }

    private static void rebuildGroups(Set<Id> quoteIds, Map<Id, List<QuoteLineItem>> linesByQuote) {
        Map<Id, List<QuoteLineGroup>> groupsByQuote = new Map<Id, List<QuoteLineGroup>>();
        Set<String> groupIds = new Set<String>();
        for (QuoteLineGroup g : [SELECT Id, QuoteId, Name, SortOrder FROM QuoteLineGroup
                                 WHERE QuoteId IN :quoteIds ORDER BY SortOrder NULLS LAST, Name]) {
            if (!groupsByQuote.containsKey(g.QuoteId)) { groupsByQuote.put(g.QuoteId, new List<QuoteLineGroup>()); }
            groupsByQuote.get(g.QuoteId).add(g);
            groupIds.add(String.valueOf(g.Id));
            groupIds.add(String.valueOf(g.Id).left(15));
        }
        Map<Id, List<Group_Property__c>> linksByGroup = new Map<Id, List<Group_Property__c>>();
        if (!groupIds.isEmpty()) {
            for (Group_Property__c gp : [SELECT Quote_Line_Group_Id__c, Property__r.Name, Property__r.Total_Units__c
                                         FROM Group_Property__c WHERE Quote_Line_Group_Id__c IN :groupIds]) {
                Id gid;
                try { gid = Id.valueOf(gp.Quote_Line_Group_Id__c); } catch (Exception e) { continue; }
                if (!linksByGroup.containsKey(gid)) { linksByGroup.put(gid, new List<Group_Property__c>()); }
                linksByGroup.get(gid).add(gp);
            }
        }
        List<Quote_Doc_Group__c> fresh = new List<Quote_Doc_Group__c>();
        for (Id q : quoteIds) {
            List<QuoteLineGroup> groups = groupsByQuote.containsKey(q) ? groupsByQuote.get(q) : new List<QuoteLineGroup>();
            List<QuoteLineItem> lines = linesByQuote.containsKey(q) ? linesByQuote.get(q) : new List<QuoteLineItem>();
            fresh.addAll(buildGroupRecords(q, groups, linksByGroup, lines));
        }
        delete [SELECT Id FROM Quote_Doc_Group__c WHERE Quote__c IN :quoteIds];
        if (!fresh.isEmpty()) { insert fresh; }
    }

    /** One record per group: units summed over its properties, names sorted and comma-joined, line total. */
    @TestVisible
    static List<Quote_Doc_Group__c> buildGroupRecords(Id quoteId, List<QuoteLineGroup> groups,
            Map<Id, List<Group_Property__c>> linksByGroup, List<QuoteLineItem> lines) {
        Map<Id, Decimal> totalByGroup = new Map<Id, Decimal>();
        for (QuoteLineItem l : lines) {
            if (l.QuoteLineGroupId == null) { continue; }
            Decimal t = totalByGroup.containsKey(l.QuoteLineGroupId) ? totalByGroup.get(l.QuoteLineGroupId) : 0;
            totalByGroup.put(l.QuoteLineGroupId, t + (l.NetTotalPrice == null ? 0 : l.NetTotalPrice));
        }
        List<Quote_Doc_Group__c> recs = new List<Quote_Doc_Group__c>();
        Integer sortNo = 1;
        for (QuoteLineGroup g : groups) {
            Decimal units = 0;
            List<String> names = new List<String>();
            List<Group_Property__c> links = linksByGroup.containsKey(g.Id) ? linksByGroup.get(g.Id) : new List<Group_Property__c>();
            for (Group_Property__c gp : links) {
                if (gp.Property__r == null) { continue; }
                if (gp.Property__r.Total_Units__c != null) { units += gp.Property__r.Total_Units__c; }
                if (String.isNotBlank(gp.Property__r.Name) && !names.contains(gp.Property__r.Name)) { names.add(gp.Property__r.Name); }
            }
            names.sort();
            String joined = String.join(names, ', ');
            if (joined.length() > 255) { joined = joined.left(254) + '…'; }
            Decimal total = totalByGroup.containsKey(g.Id) ? totalByGroup.get(g.Id) : 0;
            String header = String.isBlank(g.Name) ? 'Group' : g.Name;
            if (units > 0) { header += ' · ' + units.setScale(0).format() + ' units'; }
            if (String.isNotBlank(joined)) { header += ' · ' + joined; }
            if (header.length() > 255) { header = header.left(254) + '…'; }
            recs.add(new Quote_Doc_Group__c(
                Quote__c = quoteId,
                Quote_Line_Group_Id__c = String.valueOf(g.Id),
                Group_Name__c = g.Name == null ? null : g.Name.left(80),
                Units__c = units,
                Property_Names__c = joined,
                Header_Label__c = header,
                Total__c = total,
                Total_Display__c = QLM_QuoteLineMerger.money(total.setScale(2, RoundingMode.HALF_UP)),
                Sort__c = sortNo++));
        }
        return recs;
    }

    @TestVisible
    static List<Quote_Merged_Line__c> buildRecords(Id quoteId, List<QuoteLineItem> lines) {
        List<Object> raw = new List<Object>();
        Integer i = 0;
        for (QuoteLineItem l : lines) {
            String name = String.isNotBlank(l.RLM_ProductName__c) ? l.RLM_ProductName__c
                        : (l.Product2 != null ? l.Product2.Name : null);
            raw.add(new Map<String, Object>{
                'Product2Id' => l.Product2Id, 'ProductName' => name, 'Quantity' => l.Quantity,
                'NetUnitPrice' => l.NetUnitPrice, 'NetTotalPrice' => l.NetTotalPrice,
                'SortOrder' => l.SortOrder == null ? i : l.SortOrder });
            i++;
        }
        Map<String, Object> payload = QLM_QuoteLineMerger.mergeLines(new Map<String, Object>{ 'AllLine' => raw });
        List<Quote_Merged_Line__c> recs = new List<Quote_Merged_Line__c>();
        Integer sortNo = 1;
        for (Object o : (List<Object>) payload.get('MergedLine')) {
            Map<String, Object> m = (Map<String, Object>) o;
            String pid = (String) m.get('Product2Id');
            recs.add(new Quote_Merged_Line__c(
                Quote__c = quoteId,
                Product__c = (pid != null && pid.startsWith('01t')) ? (Id) pid : null,
                Product_Name__c = (String) m.get('ProductName'),
                Unit_Price__c = (Decimal) m.get('NetUnitPriceValue'),
                Quantity__c = (Decimal) m.get('QuantityValue'),
                Total__c = (Decimal) m.get('NetTotalPriceValue'),
                Unit_Price_Display__c = (String) m.get('NetUnitPrice'),
                Total_Display__c = (String) m.get('NetTotalPrice'),
                Line_Count__c = (Integer) m.get('LineCount'),
                Sort__c = sortNo++));
        }
        return recs;
    }
}