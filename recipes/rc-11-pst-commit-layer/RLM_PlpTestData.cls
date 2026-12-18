/** Shared test data for the discovery core and Custom PLP tests (accounts, quotes, orders, products, selling models, PBEs). */
@IsTest
public class RLM_PlpTestData {
    public static Account account() {
        Account a = new Account(Name = 'PLP Test Account');
        insert a;
        return a;
    }

    public static Quote quote(Account a) {
        Opportunity opp = new Opportunity(
            Name = 'PLP Opp', StageName = 'Prospecting', CloseDate = Date.today().addDays(30), AccountId = a.Id);
        insert opp;
        Quote q = new Quote(Name = 'PLP Quote', OpportunityId = opp.Id, Pricebook2Id = Test.getStandardPricebookId());
        insert q;
        return q;
    }

    public static Order order(Account a) {
        Order o = new Order(
            AccountId = a.Id, EffectiveDate = Date.today(), Status = 'Draft', Pricebook2Id = Test.getStandardPricebookId());
        insert o;
        return o;
    }

    public static Product2 product(String name, Boolean configurable) {
        Product2 p = new Product2(Name = name, ProductCode = name.replace(' ', '-'), IsActive = true);
        if (configurable) {
            p.ConfigureDuringSale = 'Allowed';
            p.Type = 'Bundle';
        }
        insert p;
        return p;
    }

    public static ProductSellingModel sellingModel(String name, String type, String unit, Integer term) {
        ProductSellingModel m = new ProductSellingModel(Name = name, SellingModelType = type, Status = 'Active');
        if (unit != null) {
            m.PricingTermUnit = unit;
        }
        if (term != null) {
            m.PricingTerm = term;
        }
        insert m;
        return m;
    }

    public static PricebookEntry pbe(Product2 p, ProductSellingModel m, Decimal price) {
        PricebookEntry e = new PricebookEntry(
            Pricebook2Id = Test.getStandardPricebookId(), Product2Id = p.Id, UnitPrice = price, IsActive = true);
        if (m != null) {
            insert new ProductSellingModelOption(Product2Id = p.Id, ProductSellingModelId = m.Id);
            e.ProductSellingModelId = m.Id;
        }
        insert e;
        return e;
    }

    /** A header built without SOQL for pure graph/launch assertions. */
    public static RLM_SalesTransactionHeader header(String objectApiName, Id recordId, Id pricebook2Id) {
        RLM_SalesTransactionHeader h = new RLM_SalesTransactionHeader();
        h.recordId = recordId;
        h.objectApiName = objectApiName;
        h.name = 'Header';
        h.pricebook2Id = pricebook2Id;
        h.defaultStartDate = Date.newInstance(2026, 1, 1);
        h.schema = RLM_SalesTransactionHeader.schemaFor(objectApiName);
        return h;
    }
}