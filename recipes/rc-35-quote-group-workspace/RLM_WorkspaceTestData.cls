/**
 * Test data for QuoteGroupWorkspaceControllerTest. Replaces the org-level TestDataFactory the
 * original build depended on (only these three helpers were used).
 */
@isTest
public class RLM_WorkspaceTestData {
    public static Account createAccount(String name) {
        Account a = new Account(Name = name);
        insert a;
        return a;
    }

    public static Quote createQuote(Account a, String name) {
        Opportunity opp = new Opportunity(
            Name = name + ' Opp', StageName = 'Prospecting', CloseDate = Date.today().addDays(30), AccountId = a.Id);
        insert opp;
        Quote q = new Quote(Name = name, OpportunityId = opp.Id, Pricebook2Id = Test.getStandardPricebookId());
        insert q;
        return q;
    }

    public static List<Linked_Record__c> createLinkedRecords(Account a, Integer count) {
        List<Linked_Record__c> rows = new List<Linked_Record__c>();
        for (Integer i = 0; i < count; i++) {
            rows.add(new Linked_Record__c(Name = a.Name + ' Record ' + (i + 1), Account__c = a.Id));
        }
        insert rows;
        return rows;
    }
}
