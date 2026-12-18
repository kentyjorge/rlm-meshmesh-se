/**
 * Stable identity for quote line groups. A key is minted once, on the first quote,
 * and is then carried to the order group, the Asset Group, and every amendment /
 * renewal quote group regenerated from it.
 */
public without sharing class AssetGroupKeys {
    public static final String DEFAULT_PREFIX = 'DEFAULT-';

    public static String newKey() {
        return UUID.randomUUID().toString();
    }

    /** Before-insert: give every new QuoteLineGroup a key unless one was supplied. */
    public static void stampQuoteLineGroups(List<QuoteLineGroup> groups) {
        for (QuoteLineGroup g : groups) {
            if (String.isBlank(g.Group_Key__c)) {
                g.Group_Key__c = newKey();
            }
        }
    }
}