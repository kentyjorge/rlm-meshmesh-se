/**
 * Builds the Product Configurator launch payload (flow API name + ConfiguratorContext) for a Quote or
 * an Order header, configure-before-add: a synthetic ref_ line anchors the root product.
 *
 * The PBE is revalidated against the header's price book and identity is derived from it (the claimed
 * product/selling model are tamper-checked). Never add fields that are not on
 * ProductConfig__SalesTransactionItem: the Flow runtime rejects the whole node. Only TermDefined seeds
 * subscriptionTerm + pricingTermUnit.
 */
public with sharing class RLM_ConfiguratorLaunchService {
    public class LaunchException extends Exception {}

    /** Shipped Default Product Configurator Flow (package metadata, never a ProductConfigurationFlow row). */
    @TestVisible
    private static String SHIPPED_DEFAULT_CONFIGURATOR_FLOW = 'runtime_industries_cfg__ProductConfig';

    public class Launch {
        public String flowApiName;
        public Map<String, Object> configuratorContext;
    }

    public static Launch buildLaunch(RLM_SalesTransactionHeader header, Id pbeId, Id productId, Id productSellingModelId) {
        if (pbeId == null) {
            throw new LaunchException('pbeId is required.');
        }
        List<PricebookEntry> pbes = [
            SELECT Id, Product2Id, ProductSellingModelId, UnitPrice,
                   ProductSellingModel.SellingModelType, ProductSellingModel.PricingTerm, ProductSellingModel.PricingTermUnit,
                   Product2.Name, Product2.ProductCode, Product2.ConfigureDuringSale, Product2.Type, Product2.BasedOnId
            FROM PricebookEntry
            WHERE Id = :pbeId AND Pricebook2Id = :header.pricebook2Id AND IsActive = true AND Product2.IsActive = true
            WITH USER_MODE
            LIMIT 1
        ];
        if (pbes.isEmpty()) {
            throw new LaunchException('Price book entry is not valid for this price book.');
        }
        PricebookEntry pbe = pbes[0];
        if (productId != null && productId != pbe.Product2Id) {
            throw new LaunchException('Product does not match the selected price book entry.');
        }
        if (productSellingModelId != null && productSellingModelId != pbe.ProductSellingModelId) {
            throw new LaunchException('Selling model does not match the selected price book entry.');
        }
        if (
            !'Bundle'.equals(String.valueOf(pbe.Product2.Type)) ||
            !'Allowed'.equals(String.valueOf(pbe.Product2.ConfigureDuringSale))
        ) {
            throw new LaunchException('This product is not configurable.');
        }
        Launch out = new Launch();
        out.flowApiName = resolveConfiguratorFlowApiName(pbe.Product2Id, pbe.Product2.BasedOnId);
        out.configuratorContext = buildContext(header, pbe, generateSyntheticLineId());
        return out;
    }

    /**
     * Reconfigure launch for a bundle line already on the header. The configurator loads the existing
     * tree from the transaction itself, so the context carries only the header and the root line id.
     * Only a bundle ROOT line (Type = Bundle, ConfigureDuringSale = Allowed, not a component) qualifies.
     */
    public static Launch buildReconfigureLaunch(RLM_SalesTransactionHeader header, Id lineId) {
        if (lineId == null) {
            throw new LaunchException('A line is required.');
        }
        RLM_SalesTransactionHeader.TrxnSchema s = header.schema;
        Id headerId = header.recordId;
        List<SObject> lines = Database.query(
            'SELECT Id, Product2Id, Product2.Type, Product2.ConfigureDuringSale, Product2.BasedOnId FROM '
                + s.lineObject + ' WHERE Id = :lineId AND ' + s.lineHeaderField + ' = :headerId WITH USER_MODE LIMIT 1'
        );
        if (lines.isEmpty()) {
            throw new LaunchException('That line is not on this ' + header.objectApiName.toLowerCase() + '.');
        }
        SObject line = lines[0];
        SObject product = line.getSObject('Product2');
        if (
            product == null ||
            !'Bundle'.equals(String.valueOf(product.get('Type'))) ||
            !'Allowed'.equals(String.valueOf(product.get('ConfigureDuringSale')))
        ) {
            throw new LaunchException('This product is not configurable.');
        }
        Integer asComponent = Database.countQuery(
            'SELECT COUNT() FROM ' + s.relationshipObject + ' WHERE ' + s.relAssociatedField + ' = :lineId WITH USER_MODE'
        );
        if (asComponent > 0) {
            throw new LaunchException('Configure the bundle from its parent line.');
        }
        Launch out = new Launch();
        out.flowApiName = resolveConfiguratorFlowApiName((Id) line.get('Product2Id'), (Id) product.get('BasedOnId'));
        out.configuratorContext = new Map<String, Object>{
            'transactionId' => String.valueOf(header.recordId),
            'transactionLineId' => String.valueOf(lineId),
            'parentName' => header.name,
            'origin' => header.schema.originType
        };
        return out;
    }

    /** ConfiguratorContext for the header and PBE; syntheticId anchors both the node and transactionLineId. */
    @TestVisible
    private static Map<String, Object> buildContext(RLM_SalesTransactionHeader header, PricebookEntry pbe, String syntheticId) {
        String sellingModelType = (pbe.ProductSellingModel != null) ? String.valueOf(pbe.ProductSellingModel.SellingModelType) : null;
        Map<String, Object> node = new Map<String, Object>{
            'id' => syntheticId,
            'salesTransactionItemSource' => syntheticId,
            'pricebookEntry' => pbe.Id,
            'productSellingModel' => pbe.ProductSellingModelId,
            'sellingModelType' => sellingModelType,
            'unitPrice' => (pbe.UnitPrice != null) ? pbe.UnitPrice : 0,
            'quantity' => 1,
            'product' => pbe.Product2Id,
            'productCode' => pbe.Product2.ProductCode,
            'productName' => pbe.Product2.Name,
            'productBasedOn' => (pbe.Product2.BasedOnId != null) ? String.valueOf(pbe.Product2.BasedOnId) : null,
            'businessObjectType' => header.schema.businessObjectType
        };
        if ('TermDefined'.equals(sellingModelType) && pbe.ProductSellingModel != null) {
            if (pbe.ProductSellingModel.PricingTerm != null) {
                node.put('subscriptionTerm', pbe.ProductSellingModel.PricingTerm);
            }
            if (pbe.ProductSellingModel.PricingTermUnit != null) {
                node.put('pricingTermUnit', String.valueOf(pbe.ProductSellingModel.PricingTermUnit));
            }
        }
        return new Map<String, Object>{
            'transactionId' => String.valueOf(header.recordId),
            'transactionLineId' => syntheticId,
            'parentName' => header.name,
            'origin' => header.schema.originType,
            'addedNodes' => new List<Object>{ node }
        };
    }

    @TestVisible
    private static String generateSyntheticLineId() {
        return 'ref_' + UUID.randomUUID().toString().replace('-', '_');
    }

    /** Product assignment, then classification assignment, then the IsDefault flow, then the shipped default. */
    @TestVisible
    private static String resolveConfiguratorFlowApiName(Id productId, Id classificationId) {
        String productAssigned = null;
        String classificationAssigned = null;
        for (ProductConfigFlowAssignment a : [
            SELECT ProductId, ProductClassificationId,
                   ProductConfigurationFlow.FlowIdentifier, ProductConfigurationFlow.Status
            FROM ProductConfigFlowAssignment
            WHERE AssignmentType = 'PrimaryConfiguratorFlow'
              AND ProductConfigurationFlow.Status = 'Active'
              AND (ProductId = :productId OR ProductClassificationId = :classificationId)
            WITH USER_MODE
        ]) {
            String apiName = (a.ProductConfigurationFlow != null) ? a.ProductConfigurationFlow.FlowIdentifier : null;
            if (String.isBlank(apiName)) {
                continue;
            }
            if (a.ProductId == productId) {
                productAssigned = apiName;
            } else if (classificationId != null && a.ProductClassificationId == classificationId) {
                classificationAssigned = apiName;
            }
        }
        if (String.isNotBlank(productAssigned)) {
            return productAssigned;
        }
        if (String.isNotBlank(classificationAssigned)) {
            return classificationAssigned;
        }
        for (ProductConfigurationFlow f : [
            SELECT FlowIdentifier FROM ProductConfigurationFlow
            WHERE IsDefault = true AND Status = 'Active'
            WITH USER_MODE
            LIMIT 1
        ]) {
            if (String.isNotBlank(f.FlowIdentifier)) {
                return f.FlowIdentifier;
            }
        }
        return SHIPPED_DEFAULT_CONFIGURATOR_FLOW;
    }
}