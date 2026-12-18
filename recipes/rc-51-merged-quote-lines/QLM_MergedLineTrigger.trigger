trigger QLM_MergedLineTrigger on QuoteLineItem (after insert, after update, after delete, after undelete) {
    Set<Id> quoteIds = new Set<Id>();
    if (Trigger.isDelete) {
        for (QuoteLineItem l : Trigger.old) { quoteIds.add(l.QuoteId); }
    } else {
        for (QuoteLineItem l : Trigger.new) {
            if (Trigger.isUpdate) {
                QuoteLineItem o = Trigger.oldMap.get(l.Id);
                if (o.Quantity == l.Quantity && o.NetUnitPrice == l.NetUnitPrice && o.NetTotalPrice == l.NetTotalPrice
                    && o.Product2Id == l.Product2Id && o.SortOrder == l.SortOrder) { continue; }
            }
            quoteIds.add(l.QuoteId);
        }
    }
    QLM_MergedLineService.rebuildSafely(quoteIds);
}