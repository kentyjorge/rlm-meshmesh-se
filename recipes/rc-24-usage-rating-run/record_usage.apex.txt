// RC-24 · Record usage against a usage ANCHOR asset (run BEFORE orchestrating those periods).
// Edit ASSET_ID, SKU and MONTHS. Quantities follow the QuantumBit profile
// (5,000 compute minutes + 50 TB storage per month) times the multiplier.
// Uses the QuantumBit build's RLM_UsageUploaderController (ships with the QB usage tier).
Id ASSET_ID = '<ANCHOR_ASSET_ID>';
String SKU = 'QB-DB';
Map<Date, Decimal> MONTHS = new Map<Date, Decimal>{
    Date.newInstance(2026, 10, 15) => 1,   // baseline month
    Date.newInstance(2026, 11, 15) => 3    // overage month (x3)
};
Map<String, Decimal> PROFILE = new Map<String, Decimal>{ 'UR-CPUTIME' => 5000, 'UR-DATASTORAGE' => 50 };

Map<String, Id> res = new Map<String, Id>();
for (ProductUsageResource p : [SELECT UsageResourceId, UsageResource.Code FROM ProductUsageResource
                               WHERE Product.StockKeepingUnit = :SKU AND Status = 'Active']) {
    res.put(p.UsageResource.Code, p.UsageResourceId);
}
for (Date d : MONTHS.keySet()) {
    if (d >= Date.today().toStartOfMonth()) {
        throw new HandledException('Usage date ' + d + ' is in the current or a future period. Use a past, closed period.');
    }
    List<RLM_UsageUploaderController.UsageEntry> entries = new List<RLM_UsageUploaderController.UsageEntry>();
    for (String code : PROFILE.keySet()) {
        if (!res.containsKey(code)) { throw new HandledException('No active usage resource ' + code + ' on ' + SKU); }
        RLM_UsageUploaderController.UsageEntry e = new RLM_UsageUploaderController.UsageEntry();
        e.usageResourceId = res.get(code); e.usageResourceName = code;
        e.quantity = PROFILE.get(code) * MONTHS.get(d); e.transactionDate = d;
        entries.add(e);
    }
    RLM_UsageUploaderController.BulkUploadResult r = RLM_UsageUploaderController.bulkUploadUsage(ASSET_ID, entries);
    System.debug('CONSUME ' + d + ' ok=' + r.successCount + ' err=' + r.errorCount + ' ' + r.errors);
}
