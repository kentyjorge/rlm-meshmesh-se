trigger QLM_DocQuoteLineGroupTrigger on QuoteLineGroup (after insert, after update, after delete, after undelete) {
    Set<Id> quoteIds = new Set<Id>();
    for (QuoteLineGroup g : (Trigger.isDelete ? Trigger.old : Trigger.new)) {
        if (Trigger.isUpdate) {
            QuoteLineGroup o = Trigger.oldMap.get(g.Id);
            if (o.Name == g.Name && o.SortOrder == g.SortOrder) { continue; }
        }
        quoteIds.add(g.QuoteId);
    }
    QLM_MergedLineService.rebuildGroupsSafely(quoteIds);
}
