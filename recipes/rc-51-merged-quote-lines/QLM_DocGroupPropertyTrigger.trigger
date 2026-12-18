trigger QLM_DocGroupPropertyTrigger on Group_Property__c (after insert, after update, after delete, after undelete) {
    Set<Id> quoteIds = new Set<Id>();
    for (Group_Property__c gp : (Trigger.isDelete ? Trigger.old : Trigger.new)) {
        if (gp.Quote__c != null) { quoteIds.add(gp.Quote__c); }
        else if (String.isNotBlank(gp.Quote_Id__c) && gp.Quote_Id__c.startsWith('0Q0')) {
            try { quoteIds.add(Id.valueOf(gp.Quote_Id__c)); } catch (Exception e) { }
        }
    }
    QLM_MergedLineService.rebuildGroupsSafely(quoteIds);
}
