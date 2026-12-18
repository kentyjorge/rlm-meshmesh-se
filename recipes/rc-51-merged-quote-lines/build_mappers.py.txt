"""Generate QLMCustomerQuoteExtract / Transform mapper XML and the DocumentTemplate meta.

Usage: python3 -I build_mappers.py <force-app/main/default dir>
"""
import os
import sys
import uuid
from xml.sax.saxutils import escape

OUT = sys.argv[1]
EX, TR, TPL = 'QLMCustomerQuoteExtract', 'QLMCustomerQuoteTransform', 'QLM_Customer_Quote'


def item(name, **kw):
    """One omniDataTransformItem with elements in alphabetical order (as the metadata API emits them)."""
    base = {
        'disabled': 'false', 'filterGroup': '0.0', 'globalKey': str(uuid.uuid4()),
        'inputObjectQuerySequence': '0.0', 'linkedObjectSequence': '0.0', 'name': name,
        'outputObjectName': 'json', 'requiredForUpsert': 'false', 'upsertKey': 'false',
    }
    base.update({k: v for k, v in kw.items() if v is not None})
    body = ''.join(f'        <{k}>{escape(str(base[k]))}</{k}>\n' for k in sorted(base))
    return f'    <omniDataTransformItem>\n{body}    </omniDataTransformItem>\n'


def query(name, seq, obj, field, op, value, path):
    return item(name, inputObjectName=obj, inputObjectQuerySequence=f'{seq}.0', inputFieldName=field,
                filterOperator=op, filterValue=value, outputFieldName=path, outputCreationSequence='0.0')


def out(name, src, dst, fmt=None, default=None):
    return item(name, inputFieldName=src, outputFieldName=dst, outputFieldFormat=fmt, defaultValue=default,
                outputCreationSequence='1.0', transformValuesMappings='{ }')


def wrap(name, kind, desc, items, preview='{\n  "Id" : "0Q0gK000003Cc7pSAC"\n}'):
    return f'''<?xml version="1.0" encoding="UTF-8"?>
<OmniDataTransform xmlns="http://soap.sforce.com/2006/04/metadata">
    <active>true</active>
    <assignmentRulesUsed>false</assignmentRulesUsed>
    <deletedOnSuccess>false</deletedOnSuccess>
    <description>{escape(desc)}</description>
    <errorIgnored>false</errorIgnored>
    <fieldLevelSecurityEnabled>false</fieldLevelSecurityEnabled>
    <inputType>JSON</inputType>
    <isManagedUsingStdDesigner>true</isManagedUsingStdDesigner>
    <name>{name}</name>
    <nullInputsIncludedInOutput>false</nullInputsIncludedInOutput>
{''.join(items)}    <outputType>JSON</outputType>
    <previewJsonData>{escape(preview)}</previewJsonData>
    <processSuperBulk>false</processSuperBulk>
    <responseCacheTtlMinutes>0.0</responseCacheTtlMinutes>
    <rollbackOnError>false</rollbackOnError>
    <sourceObjectDefault>false</sourceObjectDefault>
    <synchronousProcessThreshold>0.0</synchronousProcessThreshold>
    <type>{kind}</type>
    <uniqueName>{name}_1</uniqueName>
    <versionNumber>1.0</versionNumber>
    <xmlDeclarationRemoved>false</xmlDeclarationRemoved>
</OmniDataTransform>
'''


# ---------------- Extract ----------------
E = []
E += [
    query(EX, 1, 'Quote', 'Id', '=', 'Id', 'Quote'),
    query(EX, 2, 'Account', 'Id', '=', 'Quote:AccountId', 'Account'),
    query(EX, 3, 'Contact', 'Id', '=', 'Quote:ContactId', 'Contact'),
    query(EX, 4, 'Opportunity', 'Id', '=', 'Quote:OpportunityId', 'Opp'),
    query(EX, 5, 'User', 'Id', '=', 'Quote:OwnerId', 'Owner'),
    query(EX, 6, 'QuoteLineItem', 'QuoteId', '=', 'Quote:Id', 'Quote:FL'),
    query(EX, 6, 'QuoteLineItem', None, 'LIMIT', '1', 'Quote:FL'),
    query(EX, 7, 'Quote_Merged_Line__c', 'Quote__c', '=', 'Quote:Id', 'Quote:QML'),
    query(EX, 7, 'Quote_Merged_Line__c', None, 'ORDER BY', 'Sort__c', 'Quote:QML'),
    query(EX, 8, 'Quote_Doc_Group__c', 'Quote__c', '=', 'Quote:Id', 'Quote:DG'),
    query(EX, 8, 'Quote_Doc_Group__c', None, 'ORDER BY', 'Sort__c', 'Quote:DG'),
    query(EX, 9, 'QuoteLineItem', 'QuoteLineGroupId', '=', 'Quote:DG:Quote_Line_Group_Id__c', 'Quote:DG:Line'),
    query(EX, 9, 'QuoteLineItem', None, 'ORDER BY', 'SortOrder', 'Quote:DG:Line'),
]
S = 'String'
E += [
    out(EX, 'Quote:QuoteNumber', 'QuoteNumber', S),
    out(EX, 'Quote:CreatedDate', 'QuoteDate', 'Date(MM/dd/yyyy)'),
    out(EX, 'Quote:ExpirationDate', 'ExpirationDate', 'Date(MM/dd/yyyy)'),
    out(EX, 'Quote:RLM_TermMonths__c', 'SubscriptionTerm', 'Integer'),
    out(EX, 'Quote:RLM_Payment_Terms__c', 'PaymentTerms', S),
    out(EX, 'Quote:Description', 'QuoteNotes', S),
    out(EX, 'Quote:Subtotal', 'Subtotal'),
    out(EX, 'Quote:GrandTotal', 'GrandTotal'),
    out(EX, 'Quote:BillingStreet', 'BillingStreet', S),
    out(EX, 'Quote:BillingCity', 'BillingCity', S),
    out(EX, 'Quote:BillingState', 'BillingState', S),
    out(EX, 'Quote:BillingPostalCode', 'BillingZip', S),
    out(EX, 'Quote:BillingCountry', 'BillingCountry', S),
    out(EX, 'Account:Name', 'AccountName', S),
    out(EX, 'Contact:Name', 'ContactName', S),
    out(EX, 'Contact:Title', 'ContactTitle', S),
    out(EX, 'Contact:Email', 'ContactEmail', S),
    out(EX, 'Contact:Phone', 'ContactPhone', S),
    out(EX, 'Opp:Name', 'OpportunityName', S),
    out(EX, 'Owner:Name', 'PreparedBy', S),
    out(EX, 'Quote:FL:BillingFrequency', 'BillingFrequency', S),
    # merged summary rows
    out(EX, 'Quote:QML:Product_Name__c', 'mergedLine:ProductName', S),
    out(EX, 'Quote:QML:Quantity__c', 'mergedLine:Quantity', 'Integer'),
    out(EX, 'Quote:QML:Line_Count__c', 'mergedLine:lineCount', 'Integer'),
    out(EX, 'Quote:QML:Total__c', 'mergedLine:NetTotal', 'Currency'),
    # appendix groups + their lines
    out(EX, 'Quote:DG:Group_Name__c', 'Group:GroupName', S),
    out(EX, 'Quote:DG:Header_Label__c', 'Group:GroupHeader', S),
    out(EX, 'Quote:DG:Units__c', 'Group:GroupUnits', 'Integer'),
    out(EX, 'Quote:DG:Property_Names__c', 'Group:GroupProperties', S),
    out(EX, 'Quote:DG:Total_Display__c', 'Group:GroupTotal', S),
    out(EX, 'Quote:DG:Line:RLM_ProductName__c', 'Group:Line:ProductName', S),
    out(EX, 'Quote:DG:Line:Quantity', 'Group:Line:Quantity', 'Integer'),
    out(EX, 'Quote:DG:Line:NetUnitPrice', 'Group:Line:NetUnitPrice', 'Currency'),
    out(EX, 'Quote:DG:Line:NetTotalPrice', 'Group:Line:NetTotalPrice', 'Currency'),
]

# ---------------- Transform ----------------
PASS = ['QuoteNumber', 'QuoteDate', 'ExpirationDate', 'SubscriptionTerm', 'PaymentTerms', 'QuoteNotes',
        'BillingStreet', 'BillingCity', 'BillingState', 'BillingZip', 'BillingCountry', 'AccountName',
        'ContactName', 'ContactTitle', 'ContactEmail', 'ContactPhone', 'OpportunityName', 'PreparedBy',
        'BillingFrequency',
        'mergedLine:ProductName', 'mergedLine:Quantity', 'mergedLine:lineCount', 'mergedLine:NetTotal',
        'Group:GroupName', 'Group:GroupHeader', 'Group:GroupUnits', 'Group:GroupProperties', 'Group:GroupTotal',
        'Group:Line:ProductName', 'Group:Line:Quantity', 'Group:Line:NetUnitPrice', 'Group:Line:NetTotalPrice']
T = [out(TR, f, f) for f in PASS]
T += [
    out(TR, 'Subtotal', 'Subtotal', 'Currency'),
    out(TR, 'GrandTotal', 'GrandTotal', 'Currency'),
    out(TR, 'TotalDiscount', 'TotalDiscount', 'Currency'),
    item(TR, formulaExpression='Subtotal - GrandTotal', formulaConverted='var:Subtotal var:GrandTotal -',
         formulaResultPath='TotalDiscount', formulaSequence='1.0', outputFieldName='Formula',
         outputObjectName='Formula', outputCreationSequence='0.0'),
]
CONST = {
    'CompanyAddress': '100 Main Street', 'CompanyCity': 'San Francisco', 'CompanyState': 'CA', 'CompanyZip': '94105',
    'CompanyPhone': '(555) 000-0000', 'CompanyEmail': 'sales@example.com',
    'RenewalTerms': 'Renews automatically for successive 12-month terms unless cancelled in writing '
                    '60 days before the end of the term.',
}
T += [out(TR, k, k, 'String', default=v) for k, v in CONST.items()]

os.makedirs(f'{OUT}/omniDataTransforms', exist_ok=True)
open(f'{OUT}/omniDataTransforms/{EX}_1.rpt-meta.xml', 'w').write(
    wrap(EX, 'Extract', 'Customer Quote (merged lines): quote, contact, merged summary lines, groups with lines', E))
open(f'{OUT}/omniDataTransforms/{TR}_1.rpt-meta.xml', 'w').write(
    wrap(TR, 'Transform', 'Customer Quote (merged lines): tokens, money formats, discount, company constants', T,
         preview='{ }'))

TOKENS = sorted(set([f for f in PASS] + ['Subtotal', 'GrandTotal', 'TotalDiscount'] + list(CONST)))
os.makedirs(f'{OUT}/documentTemplates', exist_ok=True)
open(f'{OUT}/documentTemplates/{TPL}_1.dt-meta.xml', 'w').write(f'''<?xml version="1.0" encoding="UTF-8"?>
<DocumentTemplate xmlns="http://soap.sforce.com/2006/04/metadata">
    <documentGenerationMechanism>ServerSide</documentGenerationMechanism>
    <extractOmniDataTransformName>{EX}</extractOmniDataTransformName>
    <fileExtension>docx</fileExtension>
    <hasBatchableSection>false</hasBatchableSection>
    <isActive>true</isActive>
    <isSectionProcessed>false</isSectionProcessed>
    <mapperOmniDataTransformName>{TR}</mapperOmniDataTransformName>
    <name>{TPL}</name>
    <shouldDisplayUnmappedToken>false</shouldDisplayUnmappedToken>
    <shouldExtractEmbeddedTmplToken>false</shouldExtractEmbeddedTmplToken>
    <status>Active</status>
    <tokenList>{','.join(TOKENS)}</tokenList>
    <tokenMappingMethodType>OmniDataTransform</tokenMappingMethodType>
    <tokenMappingType>JSON</tokenMappingType>
    <type>MicrosoftWord</type>
    <uniqueName>{TPL}_1</uniqueName>
    <usageType>Revenue_Lifecycle_Management</usageType>
    <versionNumber>1</versionNumber>
</DocumentTemplate>
''')
print('extract items', len(E), '| transform items', len(T), '| tokens', len(TOKENS))
