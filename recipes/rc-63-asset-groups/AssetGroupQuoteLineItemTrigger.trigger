trigger AssetGroupQuoteLineItemTrigger on QuoteLineItem (after insert) {
    AssetGroupReplayService.onLinesInserted(Trigger.new);
}