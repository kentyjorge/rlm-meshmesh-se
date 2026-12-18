"""RC-22 v2: add partner pricing to a NEW version (V2) of RLM_DefaultPricingProcedure.

Save as build_partner_v2.py. Input = a freshly retrieved RLM_DefaultPricingProcedure.expressionSetDefinition-meta.xml
(API 68.0) that contains only V1.

    python3 build_partner_v2.py <procedure file> <CalculationMatrix Id (0lI…)> <V1 status> <V2 status> \
        [--matrix Partner_Price_Adjustment_Matrix] [--matrix-label "Partner Price Adjustment Matrix"] [--prefix ""] \
        [--v2-label "RLM Revenue Management Default Pricing Procedure (Partner Pricing)"]

Typical: "Inactive Active" (activate V2 by deploy). If the deploy fails with LatestVersionSnapshotId, use the
sequence in the recipe (Step 7): "Active Draft" first, keep the Draft, deactivate V1 by record update, then
"Inactive Active".

What V2 adds (default names are the ones running in the source demo org, Dec 2026):
  * <prefix>PartnerDiscount       List Price element right after "Get base prices from price book": looks up the
                                  matrix with context tag PartnerAccount__c and writes AdjustmentValue -> PartnerDiscountPercent
  * <prefix>PartnerPricing        List group just before "Apply prorated pricing to term-defined lines", with
      <prefix>LinesWithPartnerDiscount  advanced list filter PartnerDiscountPercent IsNotNull
      <prefix>PartnerUnitPriceCalc      formula NetUnitPrice * (1 - PartnerDiscountPercent / 100) -> PartnerUnitPrice
  * variable Constant_UnitPrice_<matrix>_LP = AdjustmentValue
V1 already has a step called ListContainer, so these names avoid it.
"""
import argparse, re

ap = argparse.ArgumentParser()
ap.add_argument('path'); ap.add_argument('lookup_id'); ap.add_argument('v1_status', nargs='?', default='Inactive'); ap.add_argument('v2_status', nargs='?', default='Active')
ap.add_argument('--matrix', default='Partner_Price_Adjustment_Matrix')
ap.add_argument('--matrix-label', default='Partner Price Adjustment Matrix')
ap.add_argument('--prefix', default='')
ap.add_argument('--v2-label', default='RLM Revenue Management Default Pricing Procedure (Partner Pricing)')
a = ap.parse_args()
X = a.prefix
CONST = f'Constant_UnitPrice_{a.matrix}_LP'

src = open(a.path).read()
vs = src.find('<versions>'); ve = src.find('</versions>') + len('</versions>')
v1 = src[vs:ve]
assert '<fullName>RLM_DefaultPricingProcedure_V1</fullName>' in v1, 'expected only V1 in the file'
assert src.count('<versions>') == 1, 'file already has more than one version'
v2 = v1.replace('<fullName>RLM_DefaultPricingProcedure_V1</fullName>', '<fullName>RLM_DefaultPricingProcedure_V2</fullName>', 1)
v2 = re.sub(r'<versionNumber>1</versionNumber>', '<versionNumber>2</versionNumber>', v2, 1)
# Rule: a pricing procedure version's rank matches its version number. V1 is rank 1, so V2 must be rank 2;
# a copied rank 1 clashes with V1 and breaks pricing (the source demo org, Dec 15).
v2, n_rank = re.subn(r'<rank>\d+</rank>', '<rank>2</rank>', v2, count=1)
if not n_rank: v2 = v2.replace('<shouldShowExplExternally>', '<rank>2</rank>\n        <shouldShowExplExternally>', 1)
assert '<rank>2</rank>' in v2, 'could not set V2 rank 2'
print('V2 rank 2 (rank = version)')
v2 = re.sub(r'<label>RLM Revenue Management Default Pricing Procedure</label>', f'<label>{a.v2_label}</label>', v2, 1)

def seq_of(name):
    b = re.search(r'<steps>(?:(?!</steps>).)*?<name>' + name + r'</name>.*?</steps>', v1, re.S).group(0)
    return int(re.search(r'<sequenceNumber>(\d+)</sequenceNumber>', b).group(1))
LP = seq_of('Getbasepricesfrompricebook')               # 3 in QuantumBit
PR = seq_of('Applyproratedpricingtotermdefinedlines')   # 23 in QuantumBit
DISC, CONT = LP + 1, PR + 1

def shift(m):
    b = m.group(0)
    if '<parentStep>' in b: return b
    s = int(re.search(r'<sequenceNumber>(\d+)</sequenceNumber>', b).group(1))
    n = s + (1 if s > LP else 0) + (1 if s >= PR else 0)
    return re.sub(r'<sequenceNumber>\d+</sequenceNumber>', f'<sequenceNumber>{n}</sequenceNumber>', b, 1)
v2 = re.sub(r'<steps>.*?</steps>', shift, v2, flags=re.S)

P = lambda n, v, typ='Literal', i='true', o='false': f"""                <parameters>
                    <input>{i}</input>
                    <name>{n}</name>
                    <output>{o}</output>
                    <type>{typ}</type>
                    <value>{v}</value>
                </parameters>
"""
common = lambda label, name, seq, parent=None: f"""            <hasNestedExplainability>false</hasNestedExplainability>
            <label>{label}</label>
            <name>{name}</name>
{('            <parentStep>' + parent + '</parentStep>' + chr(10)) if parent else ''}            <resultIncluded>false</resultIncluded>
            <sequenceNumber>{seq}</sequenceNumber>
            <shouldExposExecPathMsgOnly>true</shouldExposExecPathMsgOnly>
            <shouldExposeConditionDetails>false</shouldExposeConditionDetails>
            <shouldShowExplExternally>false</shouldShowExplExternally>
"""
new_steps = f"""        <steps>
            <actionType>ListPrice</actionType>
            <customElement>
{P('PartnerAccount', 'PartnerAccount__c', 'Parameter')}{P('Quantity', 'LineItemQuantity', 'Parameter')}{P('ListPriceField', CONST, 'Parameter')}{P('LookUpName', a.matrix_label)}{P('LookUpId', a.lookup_id)}{P('LookUpApiName', a.matrix)}{P('IsContractEnabled', 'false')}{P('HideWaterfall', 'false')}{P('IsOutputResolutionEnabled', 'false')}{P('sectionCount', '0')}{P('selectedFunction', 'Get')}{P('IsRealTime', 'false')}{P('ListPrice', 'PartnerDiscountPercent', 'Parameter', 'false', 'true')}            </customElement>
            <description>List Price</description>
{common('Partner Discount', X + 'PartnerDiscount', DISC)}            <stepType>BusinessKnowledgeModel</stepType>
        </steps>
        <steps>
{common('Partner Pricing', X + 'PartnerPricing', CONT)}            <stepType>ListGroup</stepType>
        </steps>
        <steps>
            <advancedCondition>
                <conditionLogic>1</conditionLogic>
                <criteria>
                    <operator>IsNotNull</operator>
                    <sequenceNumber>1</sequenceNumber>
                    <sourceFieldName>PartnerDiscountPercent</sourceFieldName>
                </criteria>
            </advancedCondition>
{common('Lines With Partner Discount', X + 'LinesWithPartnerDiscount', 1, X + 'PartnerPricing')}            <stepType>AdvancedListFilter</stepType>
        </steps>
        <steps>
            <actionType>FormulaBasedPricing</actionType>
            <customElement>
{P('formula-section-0-input', 'NetUnitPrice * ( 1 - ( PartnerDiscountPercent / 100 ) )', 'Formula')}{P('formulaSectionCount', '1')}{P('HideWaterfall', 'false')}{P('sectionCount', '0')}{P('selectedFunction', 'Get')}{P('IsRealTime', 'false')}{P('formula-section-0-output', 'PartnerUnitPrice', 'Parameter', 'false', 'true')}            </customElement>
            <description>Formula Based Pricing</description>
{common('Partner Unit Price', X + 'PartnerUnitPriceCalc', 2, X + 'PartnerPricing')}            <stepType>BusinessKnowledgeModel</stepType>
        </steps>
"""
var = f"""        <variables>
            <collection>false</collection>
            <dataType>Text</dataType>
            <decimalPlaces>2</decimalPlaces>
            <description>{CONST}</description>
            <input>false</input>
            <name>{CONST}</name>
            <output>false</output>
            <type>Constant</type>
            <value>AdjustmentValue</value>
        </variables>
"""
if CONST in v2: var = ''
i = v2.find('        <steps>'); v2 = v2[:i] + new_steps + v2[i:]
i = v2.find('        <variables>'); v2 = v2[:i] + var + v2[i:]
v1s = re.sub(r'<status>\w+</status>', f'<status>{a.v1_status}</status>', v1, 1)
v2 = re.sub(r'<status>\w+</status>', f'<status>{a.v2_status}</status>', v2, 1)
open(a.path, 'w').write(src[:vs] + v1s + '\n    ' + v2 + src[ve:])
print(f'V2 written: partner discount at seq {DISC}, partner pricing group at seq {CONT}; V1={a.v1_status} V2={a.v2_status}')
