# Revenue Cloud Catalog Setup: Products, Attributes & Level Pricing

## Overview
Builds a self-contained, browsable, priced and configurable product catalog in a Revenue Cloud Advanced (RCA) org, kept separate from any existing catalogs. It creates picklist attributes, product classifications, products, selling-model options, Standard Price Book entries, a catalog with a category tree, product-level attributes, and attribute-based ("level") price adjustments. It then refreshes the product discovery index and the pricing data so products show up in Browse Catalogs with prices, and reps can change a level on a quote line and see the price update.

Use it for customer demo builds or project catalog loads. Input is a catalog spec (see `catalog-spec.example.json`, a neutral 3-product skeleton that shows the schema). Bundles, configuration rules, derived pricing and volume tiers are out of scope; they are covered in a separate recipe.

All scripts are idempotent (keyed by Code / ProductCode / rule Name), so re-running is safe.

## Prerequisites

### Required Connections
- Salesforce org connection (salesforce-core) with System Administrator access, on an org with **Revenue Cloud Advanced**: Product Catalog Management, Salesforce Pricing and Product Discovery enabled. Pass the org alias **literally** in every command (not via a shell variable).

### Other Requirements
- Browser access to the org (needed once for the index rebuild). Read the salesforce-browser guidance before navigating.
- A filled-in catalog spec (copy `catalog-spec.example.json`). Pick a unique product code prefix (e.g. `DEMO-`) and a unique record-code prefix (e.g. `DM_`). These make rollback and idempotency possible.
- A scratch folder to run anonymous Apex from, e.g. `{{WORKDIR}}/build/`.

## Steps

### Step 0: Discover org IDs and check for collisions
Never hardcode IDs from another org. Run these and record the results as placeholders:

```bash
sf data query -o {{ORG_ALIAS}} --query "SELECT Id, Name, SellingModelType, PricingTermUnit FROM ProductSellingModel WHERE Status='Active'"
# {{PSM_TERM_ID}} = TermDefined + Annual ; {{PSM_ONE_ID}} = OneTime
sf data query -o {{ORG_ALIAS}} --query "SELECT Id, Name FROM ProrationPolicy"            # {{PRORATION_ID}}
sf data query -o {{ORG_ALIAS}} --query "SELECT Id, Name FROM TaxPolicy WHERE Status='Active'"   # {{TAX_POLICY_ID}}
sf data query -o {{ORG_ALIAS}} --query "SELECT Id, Name FROM BillingPolicy WHERE Status='Active'" # {{BILL_ADVANCE_ID}}, {{BILL_ARREARS_ID}}
sf data query -o {{ORG_ALIAS}} --query "SELECT Id, Name, ScheduleType, IsActive FROM PriceAdjustmentSchedule WHERE ScheduleType='Attribute'" # {{ATTR_SCHEDULE_ID}} (must be IsActive=true)
# Collision checks (expect 0 rows):
sf data query -o {{ORG_ALIAS}} --query "SELECT Id FROM Product2 WHERE ProductCode LIKE '{{PREFIX}}-%'"
sf data query -o {{ORG_ALIAS}} --query "SELECT Id FROM ProductCatalog WHERE Code = '{{CATALOG_CODE}}'"
```

If an existing catalog has the same scope, stop and ask the user before building. Optionally check Product Discovery settings (retrieve `Settings:ProductDiscovery`): if `prodDiscQualEnabledOrgValue` is true, qualification rules may hide products from browse.

How to run each script below: save it as `{{WORKDIR}}/build/NN_name.apex` with the SPEC block filled from the catalog spec, then:
```bash
sf apex run -o {{ORG_ALIAS}} -f {{WORKDIR}}/build/NN_name.apex --json | python3 -c "import json,sys;r=json.load(sys.stdin).get('result',{});print(r.get('compileProblem') or '', r.get('exceptionMessage') or '', [l for l in (r.get('logs') or '').splitlines() if 'TXDONE' in l][-1:])"
```
Success = a `TXDONE` line and no compile or exception message. Anonymous Apex is transactional; a failure rolls back the whole script.

### Step 1: Create attributes, picklists, attribute category and classifications
Translate `attributes`, `attributeCategory` and `classifications` from the spec into the SPEC block.

```apex
// ===== SPEC =====
Map<String, List<String>> picklists = new Map<String, List<String>>{
    '{{ATTR_CODE_1}}' => new List<String>{'Value A','Value B'}   // one entry per attribute
};
Map<String, String> defaults = new Map<String, String>{ '{{ATTR_CODE_1}}' => 'Value A' };
Map<String, String[]> attrMeta = new Map<String, String[]>{
    // code => {Name, DeveloperName, Label}
    '{{ATTR_CODE_1}}' => new String[]{'Attribute Name','Prefix_Attribute_Name','Attribute Name'}
};
Set<String> notPriceImpacting = new Set<String>{ '{{BOOKING_TYPE_STYLE_CODE}}' }; // informational attributes
String ATTR_CAT_NAME = '{{ATTR_CATEGORY_NAME}}', ATTR_CAT_CODE = '{{ATTR_CATEGORY_CODE}}';
Map<String, String> classCodes = new Map<String, String>{ '{{CLASS_NAME_1}}' => '{{CLASS_CODE_1}}' };
Map<String, List<String>> classes = new Map<String, List<String>>{ '{{CLASS_NAME_1}}' => new List<String>{'{{ATTR_CODE_1}}'} };
// ===== END SPEC =====

Map<String, AttributePicklist> pls = new Map<String, AttributePicklist>();
for (AttributePicklist p : [SELECT Id, Code FROM AttributePicklist WHERE Code IN :picklists.keySet()]) pls.put(p.Code, p);
List<AttributePicklist> newPl = new List<AttributePicklist>();
for (String c : picklists.keySet()) if (!pls.containsKey(c))
    newPl.add(new AttributePicklist(Name = attrMeta.get(c)[0] + ' Picklist', Code = c, Status = 'Active', DataType = 'Text'));
insert newPl;
for (AttributePicklist p : newPl) pls.put(p.Code, p);

Set<String> existingVals = new Set<String>();
for (AttributePicklistValue v : [SELECT Code FROM AttributePicklistValue WHERE PicklistId IN :new Map<Id, AttributePicklist>(pls.values()).keySet()]) existingVals.add(v.Code);
List<AttributePicklistValue> vals = new List<AttributePicklistValue>();
for (String c : picklists.keySet()) {
    Integer seq = 1;
    for (String v : picklists.get(c)) {
        String vc = c + '_' + v.toUpperCase().replaceAll('[^A-Z0-9]', '_');
        if (!existingVals.contains(vc))
            vals.add(new AttributePicklistValue(Name = v, PicklistId = pls.get(c).Id, Code = vc, Value = v, DisplayValue = v,
                Status = 'Active', Sequence = seq, IsDefault = (v == defaults.get(c))));
        seq++;
    }
}
insert vals;

Map<String, AttributeDefinition> defs = new Map<String, AttributeDefinition>();
for (AttributeDefinition d : [SELECT Id, Code FROM AttributeDefinition WHERE Code IN :picklists.keySet()]) defs.put(d.Code, d);
List<AttributeDefinition> newDefs = new List<AttributeDefinition>();
for (String c : picklists.keySet()) if (!defs.containsKey(c))
    newDefs.add(new AttributeDefinition(Name = attrMeta.get(c)[0], DeveloperName = attrMeta.get(c)[1], Label = attrMeta.get(c)[2],
        Code = c, DataType = 'Picklist', PicklistId = pls.get(c).Id, IsActive = true, DefaultValue = defaults.get(c)));
insert newDefs;
for (AttributeDefinition d : newDefs) defs.put(d.Code, d);

List<AttributeCategory> cats = [SELECT Id FROM AttributeCategory WHERE Code = :ATTR_CAT_CODE];
AttributeCategory cat = cats.isEmpty() ? new AttributeCategory(Name = ATTR_CAT_NAME, Code = ATTR_CAT_CODE) : cats[0];
if (cat.Id == null) insert cat;
Set<Id> linked = new Set<Id>();
for (AttributeCategoryAttribute a : [SELECT AttributeDefinitionId FROM AttributeCategoryAttribute WHERE AttributeCategoryId = :cat.Id]) linked.add(a.AttributeDefinitionId);
List<AttributeCategoryAttribute> aca = new List<AttributeCategoryAttribute>();
for (AttributeDefinition d : defs.values()) if (!linked.contains(d.Id)) aca.add(new AttributeCategoryAttribute(AttributeCategoryId = cat.Id, AttributeDefinitionId = d.Id));
insert aca;

Map<String, ProductClassification> pcs = new Map<String, ProductClassification>();
for (ProductClassification p : [SELECT Id, Name FROM ProductClassification WHERE Name IN :classes.keySet()]) pcs.put(p.Name, p);
List<ProductClassification> newPcs = new List<ProductClassification>();
for (String n : classes.keySet()) if (!pcs.containsKey(n)) newPcs.add(new ProductClassification(Name = n, Code = classCodes.get(n), Status = 'Draft'));
insert newPcs;
for (ProductClassification p : newPcs) pcs.put(p.Name, p);

Set<String> haveAttr = new Set<String>();
for (ProductClassificationAttr a : [SELECT ProductClassificationId, AttributeDefinitionId FROM ProductClassificationAttr WHERE ProductClassificationId IN :new Map<Id, ProductClassification>(pcs.values()).keySet()])
    haveAttr.add(a.ProductClassificationId + '|' + a.AttributeDefinitionId);
List<ProductClassificationAttr> pca = new List<ProductClassificationAttr>();
for (String n : classes.keySet()) {
    Integer seq = 1;
    for (String c : classes.get(n)) {
        AttributeDefinition d = defs.get(c);
        if (!haveAttr.contains(pcs.get(n).Id + '|' + d.Id))
            pca.add(new ProductClassificationAttr(Name = attrMeta.get(c)[0], ProductClassificationId = pcs.get(n).Id, AttributeDefinitionId = d.Id,
                AttributeCategoryId = cat.Id, Status = 'Active', DefaultValue = defaults.get(c), IsPriceImpacting = !notPriceImpacting.contains(c),
                AttributeNameOverride = attrMeta.get(c)[0], Sequence = seq));
        seq++;
    }
}
insert pca;
for (ProductClassification p : pcs.values()) p.Status = 'Active';
update pcs.values();
System.debug('TXDONE picklists=' + pls.size() + ' defs=' + defs.size() + ' classes=' + pcs.size() + ' newClassAttrs=' + pca.size());
```

### Step 2: Create products, selling-model options, price book entries and the catalog
Translate `products` and `catalog` from the spec. In `spec`, column 6 is the Term Annual price and column 7 the One-Time price (`null` = not sold on that model).

```apex
// ===== SPEC =====
Id PSM_TERM = '{{PSM_TERM_ID}}'; Id PSM_ONE = '{{PSM_ONE_ID}}'; Id PRORATION = '{{PRORATION_ID}}';
Id TAX = '{{TAX_POLICY_ID}}'; Id BILL_ADV = '{{BILL_ADVANCE_ID}}'; Id BILL_ARR = '{{BILL_ARREARS_ID}}';
String PREFIX = '{{PREFIX}}';                      // e.g. 'MSC'
String CLASS_NAME_LIKE = '{{CLASS_NAME_PREFIX}} %'; // e.g. 'Demo %'
String CATALOG_NAME = '{{CATALOG_NAME}}', CATALOG_CODE = '{{CATALOG_CODE}}', CATALOG_DESC = '{{CATALOG_DESCRIPTION}}';
// code, name, family, classification, category name, description, termPrice, oneTimePrice
List<Object[]> spec = new List<Object[]>{
    new Object[]{'{{PREFIX}}-001','Product Name','Subscription','{{CLASS_NAME_1}}','{{CATEGORY_NAME}}','Description',1000,null}
};
// name, code, parent code (null = top level), sort
List<Object[]> catSpec = new List<Object[]>{
    new Object[]{'{{CATEGORY_NAME}}','{{CATEGORY_CODE}}',null,1}
};
// ===== END SPEC =====
Id STD_PB = [SELECT Id FROM Pricebook2 WHERE IsStandard = true LIMIT 1].Id;
Map<String, Id> cls = new Map<String, Id>();
for (ProductClassification p : [SELECT Id, Name FROM ProductClassification WHERE Name LIKE :CLASS_NAME_LIKE]) cls.put(p.Name, p.Id);

Map<String, Product2> prods = new Map<String, Product2>();
for (Product2 p : [SELECT Id, ProductCode FROM Product2 WHERE ProductCode LIKE :(PREFIX + '-%')]) prods.put(p.ProductCode, p);
List<Product2> upserts = new List<Product2>();
for (Object[] s : spec) {
    String code = (String) s[0];
    Product2 p = prods.containsKey(code) ? prods.get(code) : new Product2();
    p.Name = (String) s[1]; p.ProductCode = code; p.StockKeepingUnit = code; p.Family = (String) s[2];
    p.Description = (String) s[5]; p.IsActive = true;
    if (p.Id == null) { p.BasedOnId = cls.get((String) s[3]); p.ProductPurpose = 'Sell'; } // DO NOT set ProductClass (system-set)
    p.TaxPolicyId = TAX; p.BillingPolicyId = (s[6] == null ? BILL_ARR : BILL_ADV); p.IsAssetizable = true;
    upserts.add(p);
}
upsert upserts;
for (Product2 p : upserts) prods.put(p.ProductCode, p);

Set<String> havePsmo = new Set<String>();
for (ProductSellingModelOption o : [SELECT Product2Id, ProductSellingModelId FROM ProductSellingModelOption WHERE Product2Id IN :new Map<Id, Product2>(upserts).keySet()])
    havePsmo.add(o.Product2Id + '|' + o.ProductSellingModelId);
Map<String, PricebookEntry> havePbe = new Map<String, PricebookEntry>();
for (PricebookEntry e : [SELECT Id, Product2Id, ProductSellingModelId, UnitPrice FROM PricebookEntry WHERE Pricebook2Id = :STD_PB AND Product2Id IN :new Map<Id, Product2>(upserts).keySet()])
    havePbe.put(e.Product2Id + '|' + e.ProductSellingModelId, e);
List<ProductSellingModelOption> psmos = new List<ProductSellingModelOption>();
List<PricebookEntry> pbes = new List<PricebookEntry>();
for (Object[] s : spec) {
    Product2 p = prods.get((String) s[0]);
    for (Integer i = 6; i <= 7; i++) {
        if (s[i] == null) continue;
        Id psm = (i == 6) ? PSM_TERM : PSM_ONE;
        String k = p.Id + '|' + psm;
        if (!havePsmo.contains(k)) psmos.add(new ProductSellingModelOption(Product2Id = p.Id, ProductSellingModelId = psm, ProrationPolicyId = (i == 6 ? PRORATION : null)));
        PricebookEntry e = havePbe.containsKey(k) ? havePbe.get(k) : new PricebookEntry(Pricebook2Id = STD_PB, Product2Id = p.Id, ProductSellingModelId = psm);
        e.UnitPrice = Decimal.valueOf(String.valueOf(s[i])); e.IsActive = true;
        pbes.add(e);
    }
}
insert psmos;
upsert pbes;

List<ProductCatalog> cats = [SELECT Id FROM ProductCatalog WHERE Code = :CATALOG_CODE];
ProductCatalog cat = cats.isEmpty() ? new ProductCatalog(Name = CATALOG_NAME, Code = CATALOG_CODE, CatalogType = 'Sales', Description = CATALOG_DESC) : cats[0];
if (cat.Id == null) insert cat; // leave EffectiveStartDate blank, matching standard catalogs

Map<String, ProductCategory> pcat = new Map<String, ProductCategory>();
for (ProductCategory c : [SELECT Id, Code, Name FROM ProductCategory WHERE CatalogId = :cat.Id]) pcat.put(c.Code, c);
for (Integer pass = 0; pass < 2; pass++) { // parents first, then children
    List<ProductCategory> ins = new List<ProductCategory>();
    for (Object[] c : catSpec) {
        Boolean isChild = c[2] != null;
        if ((pass == 0 && isChild) || (pass == 1 && !isChild) || pcat.containsKey((String) c[1])) continue;
        ins.add(new ProductCategory(Name = (String) c[0], Code = (String) c[1], CatalogId = cat.Id, SortOrder = (Integer) c[3],
            IsNavigational = true, ParentCategoryId = isChild ? pcat.get((String) c[2]).Id : null));
    }
    insert ins;
    for (ProductCategory c : ins) pcat.put(c.Code, c);
}
Map<String, String> catByName = new Map<String, String>();
for (Object[] c : catSpec) catByName.put((String) c[0], (String) c[1]);
Set<String> havePcp = new Set<String>();
for (ProductCategoryProduct x : [SELECT ProductId, ProductCategoryId FROM ProductCategoryProduct WHERE ProductCategory.CatalogId = :cat.Id]) havePcp.add(x.ProductId + '|' + x.ProductCategoryId);
List<ProductCategoryProduct> pcps = new List<ProductCategoryProduct>();
for (Object[] s : spec) {
    Id pid = prods.get((String) s[0]).Id; Id cid = pcat.get(catByName.get((String) s[4])).Id;
    if (!havePcp.contains(pid + '|' + cid)) pcps.add(new ProductCategoryProduct(ProductId = pid, ProductCategoryId = cid, IsPrimaryCategory = true)); // never set CatalogId
}
insert pcps;
System.debug('TXDONE products=' + upserts.size() + ' psmo=' + psmos.size() + ' pbe=' + pbes.size() + ' categories=' + pcat.size() + ' pcp=' + pcps.size() + ' catalog=' + cat.Id);
```

### Step 3: Create product-level attribute records
Assigning a classification (`BasedOnId`) through the API does **not** create the product's attributes. Without this step, products have no attributes on quotes.

```apex
String PREFIX = '{{PREFIX}}';
List<Product2> prods = [SELECT Id, ProductCode, BasedOnId FROM Product2 WHERE ProductCode LIKE :(PREFIX + '-%') AND BasedOnId != null];
Set<Id> clsIds = new Set<Id>(); for (Product2 p : prods) clsIds.add(p.BasedOnId);
Map<Id, List<ProductClassificationAttr>> byCls = new Map<Id, List<ProductClassificationAttr>>();
for (ProductClassificationAttr a : [SELECT Id, Name, ProductClassificationId, AttributeDefinitionId, AttributeCategoryId, DefaultValue, IsPriceImpacting, Sequence, AttributeNameOverride FROM ProductClassificationAttr WHERE ProductClassificationId IN :clsIds]) {
    if (!byCls.containsKey(a.ProductClassificationId)) byCls.put(a.ProductClassificationId, new List<ProductClassificationAttr>());
    byCls.get(a.ProductClassificationId).add(a);
}
Set<String> have = new Set<String>();
for (ProductAttributeDefinition d : [SELECT Product2Id, AttributeDefinitionId FROM ProductAttributeDefinition WHERE Product2Id IN :prods]) have.add(d.Product2Id + '|' + d.AttributeDefinitionId);
List<ProductAttributeDefinition> ins = new List<ProductAttributeDefinition>();
for (Product2 p : prods) for (ProductClassificationAttr a : byCls.get(p.BasedOnId)) {
    if (have.contains(p.Id + '|' + a.AttributeDefinitionId)) continue;
    ins.add(new ProductAttributeDefinition(Name = a.Name, Product2Id = p.Id, AttributeDefinitionId = a.AttributeDefinitionId,
        ProductClassificationAttributeId = a.Id, AttributeCategoryId = a.AttributeCategoryId, DefaultValue = a.DefaultValue,
        IsPriceImpacting = a.IsPriceImpacting, Sequence = a.Sequence, AttributeNameOverride = a.AttributeNameOverride,
        Status = 'Active', DisplayType = 'ComboBox'));
}
insert ins;
System.debug('TXDONE pads=' + ins.size());
```

### Step 4: Set a default selling model on every product
Uses Term (TermDefined) as the default where offered, otherwise One-Time.

```apex
String PREFIX = '{{PREFIX}}';
List<ProductSellingModelOption> os = [SELECT Id, Product2Id, ProductSellingModel.SellingModelType, IsDefault FROM ProductSellingModelOption WHERE Product2.ProductCode LIKE :(PREFIX + '-%')];
Map<Id, Boolean> hasTerm = new Map<Id, Boolean>();
for (ProductSellingModelOption o : os) if (o.ProductSellingModel.SellingModelType == 'TermDefined') hasTerm.put(o.Product2Id, true);
for (ProductSellingModelOption o : os) o.IsDefault = (o.ProductSellingModel.SellingModelType == 'TermDefined') || !hasTerm.containsKey(o.Product2Id);
update os;
System.debug('TXDONE psmo=' + os.size());
```

### Step 5: Allow configuration during sale
Without this, quote lines have no **Configure** action, so reps can't change attribute values.

```apex
String PREFIX = '{{PREFIX}}';
List<Product2> ps = [SELECT Id FROM Product2 WHERE ProductCode LIKE :(PREFIX + '-%')];
for (Product2 p : ps) p.ConfigureDuringSale = 'Allowed';
update ps;
System.debug('TXDONE configurable=' + ps.size());
```

### Step 6: Create level-based (attribute-based) price adjustments
Translate `levelAdjustments.rules`. **Sign convention (verified): a positive value is a discount, a negative value is a markup.** One rule is created per product × value × each selling model the product is sold on. The default value needs no rule.

```apex
// ===== SPEC =====
Id SCHED = '{{ATTR_SCHEDULE_ID}}';
String PREFIX = '{{PREFIX}}', ATTR_CODE_LIKE = '{{CODE_PREFIX}}_%';
Map<Id, String> psmName = new Map<Id, String>{ '{{PSM_TERM_ID}}' => 'TERM', '{{PSM_ONE_ID}}' => 'ONE' };
// productCode, attrCode, value, type (Percentage|Amount), adjustmentValue
List<Object[]> spec = new List<Object[]>{
    new Object[]{'{{PREFIX}}-SUP','{{ATTR_CODE}}','Premium','Percentage',-50}
};
// ===== END SPEC =====
Map<String, Id> attr = new Map<String, Id>();
for (AttributeDefinition d : [SELECT Id, Code FROM AttributeDefinition WHERE Code LIKE :ATTR_CODE_LIKE]) attr.put(d.Code, d.Id);
Map<String, Id> prod = new Map<String, Id>();
for (Product2 p : [SELECT Id, ProductCode FROM Product2 WHERE ProductCode LIKE :(PREFIX + '-%')]) prod.put(p.ProductCode, p.Id);
Map<Id, List<Id>> psmsByProd = new Map<Id, List<Id>>();
for (ProductSellingModelOption o : [SELECT Product2Id, ProductSellingModelId FROM ProductSellingModelOption WHERE Product2.ProductCode LIKE :(PREFIX + '-%')]) {
    if (!psmsByProd.containsKey(o.Product2Id)) psmsByProd.put(o.Product2Id, new List<Id>());
    psmsByProd.get(o.Product2Id).add(o.ProductSellingModelId);
}
String RULE_PREFIX = 'ABA_' + PREFIX + '_';
Map<String, AttributeBasedAdjRule> rules = new Map<String, AttributeBasedAdjRule>();
for (AttributeBasedAdjRule r : [SELECT Id, Name FROM AttributeBasedAdjRule WHERE Name LIKE :(RULE_PREFIX + '%')]) rules.put(r.Name, r);
List<AttributeBasedAdjRule> newRules = new List<AttributeBasedAdjRule>();
Map<String, Object[]> specByRule = new Map<String, Object[]>(); Map<String, Id> psmByRule = new Map<String, Id>();
for (Object[] s : spec) {
    Id pid = prod.get((String) s[0]);
    for (Id psm : psmsByProd.get(pid)) {
        String n = RULE_PREFIX + s[0] + '_' + ((String) s[2]).replace(' ', '') + '_' + psmName.get(psm);
        specByRule.put(n, s); psmByRule.put(n, psm);
        if (!rules.containsKey(n)) newRules.add(new AttributeBasedAdjRule(Name = n, UsageType = 'Pricing'));
    }
}
insert newRules;
for (AttributeBasedAdjRule r : newRules) rules.put(r.Name, r);
Set<Id> ruleIds = new Map<Id, AttributeBasedAdjRule>(rules.values()).keySet();
Set<Id> haveCond = new Set<Id>();
for (AttributeAdjustmentCondition c : [SELECT AttributeBasedAdjRuleId FROM AttributeAdjustmentCondition WHERE AttributeBasedAdjRuleId IN :ruleIds]) haveCond.add(c.AttributeBasedAdjRuleId);
Map<Id, AttributeBasedAdjustment> haveAdj = new Map<Id, AttributeBasedAdjustment>();
for (AttributeBasedAdjustment a : [SELECT Id, AttributeBasedAdjRuleId FROM AttributeBasedAdjustment WHERE AttributeBasedAdjRuleId IN :ruleIds]) haveAdj.put(a.AttributeBasedAdjRuleId, a);
List<AttributeAdjustmentCondition> conds = new List<AttributeAdjustmentCondition>();
List<AttributeBasedAdjustment> adjs = new List<AttributeBasedAdjustment>();
for (String n : specByRule.keySet()) {
    Object[] s = specByRule.get(n); Id rid = rules.get(n).Id; Id pid = prod.get((String) s[0]);
    if (!haveCond.contains(rid))
        conds.add(new AttributeAdjustmentCondition(AttributeBasedAdjRuleId = rid, AttributeDefinitionId = attr.get((String) s[1]),
            ProductId = pid, Operator = 'equals', StringValue = (String) s[2]));
    AttributeBasedAdjustment a = haveAdj.containsKey(rid) ? haveAdj.get(rid) : new AttributeBasedAdjustment(AttributeBasedAdjRuleId = rid,
        PriceAdjustmentScheduleId = SCHED, ProductId = pid, ProductSellingModelId = psmByRule.get(n), EffectiveFrom = DateTime.newInstanceGmt(2023, 1, 1));
    a.AdjustmentType = (String) s[3]; a.AdjustmentValue = Decimal.valueOf(String.valueOf(s[4]));
    adjs.add(a);
}
insert conds;
upsert adjs;
System.debug('TXDONE rules=' + rules.size() + ' newRules=' + newRules.size() + ' conds=' + conds.size() + ' adjs=' + adjs.size());
```

### Step 7: Rebuild the product discovery index (browser)
New products and categories do **not** appear in Browse Catalogs until the index is rebuilt. Try the index-deploy API first (`POST /connect/pcm/index/deploy` with `buildType` FULL and `activationType` IMMEDIATE, see RC-K11); check the result with `GET /connect/pcm/index/snapshots`. If the API rejects the request in your org, use the UI:

1. Open the org at `/lightning/setup/ProductDiscoverySettings/home` (allow about 15 s to load; it's under Feature Settings → Product Catalog Management → Product Discovery).
2. Under **Use Indexed Data for Product Listing and Search**, click **Create Full Index**. The Indexes page opens.
3. Click **Rebuild Index**. In the dialog, click the **"Full Index Rebuild" card text**; clicking the radio element itself does not select it. Then click **Rebuild**.
4. Wait about 3 minutes (status In Progress → Completed). Poll Step 9's browse check until products appear.

For later small changes (product field edits), choose **Partial Index Rebuild** instead.

### Step 8: Sync pricing data
New or changed price book entries and adjustment rules don't price until the pricing data sync runs. It's a **GET**:

```bash
sf api request rest "/services/data/v65.0/connect/core-pricing/sync/syncData" -o {{ORG_ALIAS}}
# expect {"success": true}; wait ~60 s before testing prices
```
Re-run after every price or adjustment change.

## Verification

1. **Record counts** (spec's `expectedResults`):
```bash
sf data query -o {{ORG_ALIAS}} --query "SELECT Product2.ProductCode, ProductSellingModel.Name, UnitPrice FROM PricebookEntry WHERE Product2.ProductCode LIKE '{{PREFIX}}-%' ORDER BY Product2.ProductCode"
sf data query -o {{ORG_ALIAS}} --query "SELECT COUNT(Id) FROM ProductAttributeDefinition WHERE Product2.ProductCode LIKE '{{PREFIX}}-%'"
sf data query -o {{ORG_ALIAS}} --query "SELECT COUNT(Id) FROM AttributeBasedAdjustment WHERE Product.ProductCode LIKE '{{PREFIX}}-%'"
```
2. **Catalog browse returns every product with prices.** Don't send `pageSize` (it's rejected). Page with the returned `cursor`.
```bash
echo '{"catalogId":"{{CATALOG_ID}}"}' > /tmp/b.json
sf api request rest "/services/data/v65.0/connect/cpq/products" -o {{ORG_ALIAS}} --method POST --body @/tmp/b.json
# each result[] item: categories[0].name, prices[] (price, pricingModel.name, isDefault). Next page: {"catalogId":"...","cursor":"<cursor>"}
```
3. **Level pricing on a test quote.** Create a quote with lines only. Don't post `QuoteLineItemAttribute` records; values posted that way don't persist.
```json
{"pricingPref":"System","graph":{"graphId":"test","records":[
 {"referenceId":"refQuote","record":{"attributes":{"type":"Quote","method":"POST"},"Name":"Catalog Test (delete)","Pricebook2Id":"{{STD_PRICEBOOK_ID}}"}},
 {"referenceId":"refL0","record":{"attributes":{"type":"QuoteLineItem","method":"POST"},"QuoteId":"@{refQuote.id}","Product2Id":"{{PRODUCT_ID}}","PricebookEntryId":"{{TERM_PBE_ID}}","Quantity":1,"UnitPrice":{{LIST_PRICE}},"PeriodBoundary":"Anniversary","StartDate":"{{START}}","EndDate":"{{END}}","BillingFrequency":"Annual"}}]}}
```
```bash
sf api request rest "/services/data/v65.0/connect/rev/sales-transaction/actions/place" -o {{ORG_ALIAS}} --method POST --body @/tmp/place.json
# returns salesTransactionId = Quote Id
```
Then in the browser, open `/lightning/r/Quote/{{QUOTE_ID}}/view` → line row **Show Actions → Configure** → open the level combobox and click the option → **Update Prices** → **Save & Exit**. Confirm:
```bash
sf data query -o {{ORG_ALIAS}} --query "SELECT Product2.ProductCode, NetUnitPrice, (SELECT AttributeValue FROM QuoteLineItemAttributes) FROM QuoteLineItem WHERE QuoteId='{{QUOTE_ID}}'" --json
```
Expected (skeleton example): DEMO-SUP-01 Basic = 5,000, Standard = 10,000, Premium = 15,000. Clicking the Net Unit Price shows the waterfall step "Calculate attribute-based prices…".

4. **Clean up:** `sf data delete record -o {{ORG_ALIAS}} -s Quote -i {{QUOTE_ID}}`.

## Troubleshooting

### Issue: `REQUIRED_FIELD_MISSING: [Code]` on insert
**Cause:** `ProductClassification` (and `AttributePicklist`, `AttributePicklistValue`) require `Code`.
**Fix:** Set a unique Code on each record (the scripts do this from the spec).

### Issue: Compile error "Field is not writeable: Product2.ProductClass"
**Cause:** ProductClass is system-derived (Simple, Bundle, etc.).
**Fix:** Don't set it. Leave `ProductPurpose='Sell'` and `BasedOnId`.

### Issue: Catalog browse returns `"result": []` although the categories show product counts
**Cause:** The product discovery index predates the new products, even for products placed in existing categories.
**Fix:** Run Step 7 (full rebuild), then poll. Clearing the catalog's EffectiveStartDate alone does not help.

### Issue: Products appear in browse but `prices` is empty
**Cause:** The pricing data wasn't synced after the price book entries were created, and/or no selling-model option was marked default.
**Fix:** Run Step 4 and Step 8. Prices appear about a minute after the sync.

### Issue: Quote line has no "Configure" action
**Cause:** `Product2.ConfigureDuringSale` is null.
**Fix:** Run Step 5. The action appears on the next page load, with no reindex needed.

### Issue: Level price applied, but the configurator shows the default value
**Cause:** Attribute values posted or patched through the sales transaction API are used for that pricing run but not persisted. The saved value stays the default, and the next reprice reverts the price.
**Fix:** Change levels only through the configurator UI (or the configurator APIs). Delete any test quotes created with posted attributes.

### Issue: Markups show as a negative percentage, and the quote summary shows a negative "Discount"
**Cause:** Expected. Markups are modeled as negative discounts.
**Fix:** None needed. Brief demo presenters to call these "level uplifts".

### Issue: Index-deploy API errors (`/connect/pcm/index/deploy` keeps rejecting fields; `/snapshots` is GET-only)
**Fix:** Check the request against RC-K11 (`buildType` FULL or INCREMENTAL, `activationType` IMMEDIATE, API 63.0+). If it still fails, use the Setup UI rebuild (Step 7). `GET /connect/pcm/index/snapshots` shows the last build time.

### Issue: Command blocked asking for a literal org alias
**Cause:** The environment rejects org aliases passed via shell variables.
**Fix:** Write the alias literally in every command, or wrap multi-step logic in a script that passes the literal alias.

### Issue: `QuoteLineItemAttribute` query errors with "not yet supported by this sObject storage type"
**Fix:** Filter with `QuoteLineItemId IN (SELECT Id FROM QuoteLineItem WHERE QuoteId='...')`, or use the child subquery from QuoteLineItem shown in Verification.

## Verified upstream (Release 264)
- **The refresh returns before the tables are fresh.** After a decision-table refresh (or Sync Pricing Data), upstream saw tiered, bundle-adjustment and cost tables stay stale for about 3 minutes. A quote priced about 30 seconds after the refresh "finished" got empty volume and cost lookups, with no error raised. **Don't price until the tables your pricing reads are done.**
- **Wait rule.** Note the time T0 just before you start the refresh. Then poll until **every** table your pricing reads meets both conditions:
  - the later of `LastSyncDate` and `LastIncrementalSyncDate` is after T0;
  - `RefreshStatus = 'Completed'`, with the same stamp on two polls about 30 seconds apart.

  Stop and report:
  - if a table is missing or inactive;
  - if `Failed` or `CompletedWithWarnings` appears once the stamp is after T0;
  - if a table hasn't met both conditions about 10 minutes after the last refresh request. Normal is 3–4 minutes.
  ```bash
  sf data query -o {{ORG_ALIAS}} -q "SELECT DeveloperName, Status, RefreshStatus, RefreshFailureReason, LastSyncDate, LastIncrementalSyncDate FROM DecisionTable WHERE DeveloperName IN ('<table1>','<table2>')"
  ```
- A "stale" check alone isn't enough. It can pass mid-refresh, because a deleted source row or a "not comparable" table never reads as stale.
- **Rating, qualification and tax tables have no runtime refresh.** After editing their setup data, refresh them explicitly (Decision Table Manager → refresh stale only) and wait the same way.
- Tables to wait on after loading level or attribute prices: every price-adjustment and volume or tier table your pricing procedure reads. List them from the procedure's lookup steps.
- Source: Revenue Cloud Base Foundations (Apache 2.0), decision tables, reviewed 05fd64ac.

- **After changing a bundle's CML, cycle the constraint-model version.** Importing CML into an **active** version doesn't redeploy it. Deactivate, then reactivate, the version through the constraint-version resource or the Constraint Builder buttons, one model at a time, and check `success` in each response body (HTTP 200 alone doesn't mean it worked). **Never** flip `ExpressionSetVersion.IsActive` with a data update to do this: it skips compilation, and the solver can keep running the old model. Verify by configuring the bundle on a test quote and confirming the new rule fires.
- Moving a model between orgs: the Metadata API carries the `ExpressionSetDefinition` shell without the CML body or the `ExpressionSetConstraintObj` rows. Load the product data first (products match by Name, components by composite key, including Sequence), then import the CML and rows, then cycle the version.

## Notes
- Keep every record behind the two prefixes (`{{PREFIX}}-` product codes, `{{CODE_PREFIX}}_` record codes, `ABA_{{PREFIX}}_` rule names). Rollback = deactivate products by prefix, delete adjustment rules by name prefix.
- Don't modify existing catalogs, classifications or price adjustment schedules; only add rules to the active Attribute schedule.
- Booking-type style attributes (informational, not price impacting) belong on every product's classification from the start, so reporting needs are met later.
- Price book entries use the Standard Price Book with `ProductSellingModelId`; one entry per product per selling model.
- Run order matters: 1 → 2 → 3 → 4 → 5 → 6, then 7 and 8. Re-run 7 (partial) and 8 after any later change.
- Related: the "Bundles & Configuration Rules" recipe (separate) covers bundles, component groups, constraint models, derived pricing and volume tiers.
