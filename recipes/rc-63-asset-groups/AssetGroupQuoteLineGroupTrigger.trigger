trigger AssetGroupQuoteLineGroupTrigger on QuoteLineGroup (before insert) {
    AssetGroupKeys.stampQuoteLineGroups(Trigger.new);
}