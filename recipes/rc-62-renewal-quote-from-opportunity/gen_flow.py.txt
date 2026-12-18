"""Generates RLM_Create_Renewal_Quote_from_Opp (v2, hardened). Screen text reuses the original styling."""
from xml.sax.saxutils import escape as x
import os, sys
OUT = sys.argv[1]
POS = {}
def at(name, col, row): POS[name] = (176 + col * 264, 50 + row * 130)
def loc(n): px, py = POS.get(n, (0, 0)); return f"        <locationX>{px}</locationX>\n        <locationY>{py}</locationY>\n"
def conn(tag, target): return f"        <{tag}>\n            <targetReference>{target}</targetReference>\n        </{tag}>\n" if target else ""
def val(kind, v): return f"<value>\n                <{kind}>{v}</{kind}>\n            </value>"
def flt(field, op, kind, v): return f"        <filters>\n            <field>{field}</field>\n            <operator>{op}</operator>\n            {val(kind, v)}\n        </filters>\n"

# ---- layout (free-form, top to bottom) ----
for i, n in enumerate(["Get_Opportunity", "Get_OpportunityLineItems", "Loop_Opp_Products", "Check_Has_Products",
                       "Get_Candidate_Assets", "Check_Candidates_Found", "Loop_Candidate_Ids", "Get_Bundle_Children",
                       "Loop_Bundle_Children", "Loop_Filter_Candidates", "Check_Is_Bundle_Child", "Check_Renewable_Assets_Found",
                       "Get_Asset_Details", "Get_Existing_Quotes", "Count_Existing_Quotes", "Screen_Confirm", "Loop_Selected_Assets",
                       "Initiate_Renewal_Action", "Get_Renewal_Quote", "Update_Quote_Fields", "Screen_Success"]): at(n, 0, i + 1)
at("Add_Product_Id", 1, 3); at("Add_Candidate_Id", 1, 7); at("Append_Bundle_Child_Id", 1, 9)
at("Add_Renewable_Asset_Id", 1, 11); at("Add_Selected_Asset_Id", 1, 17)
at("Screen_No_Assets", 2, 6); at("Handle_Renewal_Error", 2, 18); at("Handle_Link_Error", 2, 19); at("Screen_Error", 3, 19)

def lookup(name, label, obj, filters, nxt, first=False, sort=None, desc=""):
    s = f"    <recordLookups>\n        <name>{name}</name>\n        <label>{label}</label>\n{loc(name)}        <assignNullValuesIfNoRecordsFound>false</assignNullValuesIfNoRecordsFound>\n"
    s += conn("connector", nxt)
    if desc: s = s.replace(f"<label>{label}</label>", f"<label>{label}</label>\n        <description>{x(desc)}</description>", 1)
    s += "        <filterLogic>and</filterLogic>\n" + "".join(filters)
    s += f"        <getFirstRecordOnly>{'true' if first else 'false'}</getFirstRecordOnly>\n        <object>{obj}</object>\n"
    if sort: s += f"        <sortField>{sort}</sortField>\n        <sortOrder>Asc</sortOrder>\n"
    return s + "        <storeOutputAutomatically>true</storeOutputAutomatically>\n    </recordLookups>\n"

def assign(name, label, items, nxt):
    s = f"    <assignments>\n        <name>{name}</name>\n        <label>{label}</label>\n{loc(name)}"
    for ref, op, kind, v in items:
        s += f"        <assignmentItems>\n            <assignToReference>{ref}</assignToReference>\n            <operator>{op}</operator>\n            {val(kind, v)}\n        </assignmentItems>\n"
    return s + conn("connector", nxt) + "    </assignments>\n"

def loop(name, label, coll, body, done):
    return (f"    <loops>\n        <name>{name}</name>\n        <label>{label}</label>\n{loc(name)}        <collectionReference>{coll}</collectionReference>\n"
            f"        <iterationOrder>Asc</iterationOrder>\n" + conn("nextValueConnector", body) + conn("noMoreValuesConnector", done) + "    </loops>\n")

def decision(name, label, rule_name, rule_label, cond, yes, default, default_label):
    lv, op, kind, v = cond
    return (f"    <decisions>\n        <name>{name}</name>\n        <label>{label}</label>\n{loc(name)}" + conn("defaultConnector", default) +
            f"        <defaultConnectorLabel>{default_label}</defaultConnectorLabel>\n        <rules>\n            <name>{rule_name}</name>\n"
            f"            <conditionLogic>and</conditionLogic>\n            <conditions>\n                <leftValueReference>{lv}</leftValueReference>\n"
            f"                <operator>{op}</operator>\n                <rightValue>\n                    <{kind}>{v}</{kind}>\n                </rightValue>\n            </conditions>\n"
            + conn("connector", yes).replace("        ", "            ", 1).replace("\n        </connector>", "\n            </connector>").replace("\n            <targetReference>", "\n                <targetReference>")
            + f"            <label>{rule_label}</label>\n        </rules>\n    </decisions>\n")

STYLE = "            <styleProperties>\n                <verticalAlignment>\n                    <stringValue>top</stringValue>\n                </verticalAlignment>\n                <width>\n                    <stringValue>12</stringValue>\n                </width>\n            </styleProperties>\n"
def text(name, html, vis=None):
    s = f"        <fields>\n            <name>{name}</name>\n            <fieldText>{x(html)}</fieldText>\n            <fieldType>DisplayText</fieldType>\n"
    s += STYLE
    if vis:
        lv, op, kind, v = vis
        s += (f"            <visibilityRule>\n                <conditionLogic>and</conditionLogic>\n                <conditions>\n                    <leftValueReference>{lv}</leftValueReference>\n"
              f"                    <operator>{op}</operator>\n                    <rightValue>\n                        <{kind}>{v}</{kind}>\n                    </rightValue>\n                </conditions>\n            </visibilityRule>\n")
    return s + "        </fields>\n"
def screen(name, label, fields, nxt=None):
    return (f"    <screens>\n        <name>{name}</name>\n        <label>{label}</label>\n{loc(name)}        <allowBack>false</allowBack>\n        <allowFinish>true</allowFinish>\n"
            f"        <allowPause>false</allowPause>\n" + conn("connector", nxt) + "".join(fields) + "        <showFooter>true</showFooter>\n        <showHeader>true</showHeader>\n    </screens>\n")

H = lambda t, color: f'<p><b style="font-size: 18px; color: {color};">{t}</b></p>'
cols = [{"apiName": "Name", "label": "Asset Name", "type": "text"}, {"apiName": "RenewalTerm", "label": "Renewal Term", "type": "number"},
        {"apiName": "RenewalTermUnit", "label": "Term Unit", "type": "text"}]
import json
colsjson = json.dumps([dict(guid=f"column-{i}", editable=False, hasCustomHeaderLabel=False, customHeaderLabel="", wrapText=True, order=i, sortable=False, **c) for i, c in enumerate(cols)])
def cref(fields): return x(json.dumps({"dataType": "SObject", "objectType": "Asset", "fieldReferences": fields, "elementReference": "Get_Asset_Details"}))
def ip(name, kind, v): return f"            <inputParameters>\n                <name>{name}</name>\n                <value>\n                    <{kind}>{v}</{kind}>\n                </value>\n            </inputParameters>\n"
table = ("        <fields>\n            <name>AssetstoRenew</name>\n            <dataTypeMappings>\n                <typeName>T</typeName>\n                <typeValue>Asset</typeValue>\n            </dataTypeMappings>\n"
         "            <extensionName>flowruntime:datatable</extensionName>\n            <fieldType>ComponentInstance</fieldType>\n"
         + ip("label", "stringValue", "Assets to renew") + ip("selectionMode", "stringValue", "MULTI_SELECT") + ip("minRowSelection", "numberValue", "1.0")
         + ip("tableData", "elementReference", "Get_Asset_Details") + ip("selectedRows", "elementReference", "Get_Asset_Details")
         + f"            <inputParameters>\n                <name>keyField</name>\n                <value>\n                    <complexValue>{cref(['Id'])}</complexValue>\n                    <complexValueType>ComplexObjectFieldDetails</complexValueType>\n                </value>\n            </inputParameters>\n"
         + ip("columns", "stringValue", x(colsjson))
         + f"            <inputParameters>\n                <name>columnReferences</name>\n                <value>\n                    <complexValue>{cref([c['apiName'] for c in cols])}</complexValue>\n                    <complexValueType>ComplexObjectFieldDetails</complexValueType>\n                </value>\n            </inputParameters>\n"
         + "            <inputsOnNextNavToAssocScrn>UseStoredValues</inputsOnNextNavToAssocScrn>\n            <isRequired>true</isRequired>\n            <storeOutputAutomatically>true</storeOutputAutomatically>\n"
         + STYLE + "        </fields>\n")

E = []  # elements by type, emitted in metadata order
actions = (f"    <actionCalls>\n        <name>Initiate_Renewal_Action</name>\n        <label>Initiate Renewal Action</label>\n{loc('Initiate_Renewal_Action')}"
           "        <actionName>initiateRenewal</actionName>\n        <actionType>initiateRenewal</actionType>\n" + conn("connector", "Get_Renewal_Quote") + conn("faultConnector", "Handle_Renewal_Error")
           + "        <flowTransactionModel>CurrentTransaction</flowTransactionModel>\n"
           "        <inputParameters>\n            <name>renewAssetIds</name>\n            <value>\n                <elementReference>col_SelectedAssetIds</elementReference>\n            </value>\n        </inputParameters>\n"
           "        <inputParameters>\n            <name>renewOutputType</name>\n            <value>\n                <stringValue>Quote</stringValue>\n            </value>\n        </inputParameters>\n"
           "        <nameSegment>initiateRenewal</nameSegment>\n        <offset>0</offset>\n        <storeOutputAutomatically>true</storeOutputAutomatically>\n    </actionCalls>\n")

assignments = "".join([
    assign("Add_Product_Id", "Add Product Id", [("col_ProductIds", "Add", "elementReference", "Loop_Opp_Products.Product2Id")], "Loop_Opp_Products"),
    assign("Add_Candidate_Id", "Add Candidate Id", [("col_CandidateIds", "Add", "elementReference", "Loop_Candidate_Ids.Id")], "Loop_Candidate_Ids"),
    assign("Append_Bundle_Child_Id", "Append Bundle Child Id", [("var_BundleChildIds", "Add", "elementReference", "Loop_Bundle_Children.RelatedAssetId"),
                                                                ("var_BundleChildIds", "Add", "stringValue", ";")], "Loop_Bundle_Children"),
    assign("Add_Renewable_Asset_Id", "Add Renewable Asset Id", [("col_RenewableAssetIds", "Add", "elementReference", "Loop_Filter_Candidates.Id")], "Loop_Filter_Candidates"),
    assign("Count_Existing_Quotes", "Count Existing Quotes", [("var_ExistingQuoteCount", "AssignCount", "elementReference", "Get_Existing_Quotes")], "Screen_Confirm"),
    assign("Add_Selected_Asset_Id", "Add Selected Asset Id", [("col_SelectedAssetIds", "Add", "elementReference", "Loop_Selected_Assets.Id")], "Loop_Selected_Assets"),
    assign("Handle_Renewal_Error", "Handle Renewal Error", [("var_ErrorMessage", "Assign", "elementReference", "$Flow.FaultMessage")], "Screen_Error"),
    assign("Handle_Link_Error", "Handle Link Error", [("var_ErrorMessage", "Assign", "elementReference", "f_LinkErrorMessage")], "Screen_Error"),
])
decisions = "".join([
    decision("Check_Has_Products", "Check Has Products", "Has_Products", "Has Products", ("col_ProductIds", "IsNull", "booleanValue", "false"), "Get_Candidate_Assets", "Screen_No_Assets", "No Products"),
    decision("Check_Candidates_Found", "Check Candidates Found", "Candidates_Found", "Candidates Found", ("Get_Candidate_Assets", "IsNull", "booleanValue", "false"), "Loop_Candidate_Ids", "Screen_No_Assets", "None Found"),
    decision("Check_Is_Bundle_Child", "Check Is Bundle Child", "Is_Bundle_Child", "Is Bundle Child", ("var_BundleChildIds", "Contains", "elementReference", "Loop_Filter_Candidates.Id"), "Loop_Filter_Candidates", "Add_Renewable_Asset_Id", "Not a Bundle Child"),
    decision("Check_Renewable_Assets_Found", "Check Renewable Assets Found", "Assets_Found", "Assets Found", ("col_RenewableAssetIds", "IsNull", "booleanValue", "false"), "Get_Asset_Details", "Screen_No_Assets", "No Assets"),
])
formulas = ("    <formulas>\n        <name>f_LinkErrorMessage</name>\n        <dataType>String</dataType>\n"
            "        <expression>&quot;The renewal quote was created but could not be linked to this opportunity. Open the quote and set its Opportunity manually. Details: &quot; &amp; {!$Flow.FaultMessage}</expression>\n    </formulas>\n"
            "    <formulas>\n        <name>fx_Renewal_Quote_Name</name>\n        <description>v2.1: names renewal quotes so the Close Won quote picker can tell them apart.</description>\n        <dataType>String</dataType>\n"
            "        <expression>LEFT({!Get_Opportunity.Name} &amp; &quot; - Renewal &quot; &amp; TEXT({!Get_Renewal_Quote.StartDate}), 255)</expression>\n    </formulas>\n")
loops = "".join([
    loop("Loop_Opp_Products", "Loop Opp Products", "Get_OpportunityLineItems", "Add_Product_Id", "Check_Has_Products"),
    loop("Loop_Candidate_Ids", "Loop Candidate Ids", "Get_Candidate_Assets", "Add_Candidate_Id", "Get_Bundle_Children"),
    loop("Loop_Bundle_Children", "Loop Bundle Children", "Get_Bundle_Children", "Append_Bundle_Child_Id", "Loop_Filter_Candidates"),
    loop("Loop_Filter_Candidates", "Loop Filter Candidates", "Get_Candidate_Assets", "Check_Is_Bundle_Child", "Check_Renewable_Assets_Found"),
    loop("Loop_Selected_Assets", "Loop Selected Assets", "AssetstoRenew.selectedRows", "Add_Selected_Asset_Id", "Initiate_Renewal_Action"),
])
lookups = "".join([
    lookup("Get_Opportunity", "Get Opportunity", "Opportunity", [flt("Id", "EqualTo", "elementReference", "recordId")], "Get_OpportunityLineItems", first=True),
    lookup("Get_OpportunityLineItems", "Get Opportunity Products", "OpportunityLineItem", [flt("OpportunityId", "EqualTo", "elementReference", "recordId")], "Loop_Opp_Products"),
    lookup("Get_Candidate_Assets", "Get Candidate Assets", "Asset", [
        flt("AccountId", "EqualTo", "elementReference", "Get_Opportunity.AccountId"),
        flt("Product2Id", "In", "elementReference", "col_ProductIds"),
        flt("HasLifecycleManagement", "EqualTo", "booleanValue", "true"),
        flt("RenewalTerm", "IsNull", "booleanValue", "false"),
        flt("RenewalTermUnit", "IsNull", "booleanValue", "false"),
        flt("LifecycleEndDate", "GreaterThanOrEqualTo", "elementReference", "$Flow.CurrentDateTime")],
        "Check_Candidates_Found", sort="Name",
        desc="Account assets on the opportunity's products that are lifecycle-managed, have a full renewal term, and have not ended (expired or fully cancelled assets are excluded)."),
    lookup("Get_Bundle_Children", "Get Bundle Children", "AssetRelationship", [
        flt("RelatedAssetId", "In", "elementReference", "col_CandidateIds"),
        flt("AssetRole", "EqualTo", "stringValue", "Bundle")], "Loop_Bundle_Children",
        desc="Only the bundle relationships for this account's candidate assets."),
    lookup("Get_Asset_Details", "Get Asset Details", "Asset", [flt("Id", "In", "elementReference", "col_RenewableAssetIds")], "Get_Existing_Quotes", sort="Name"),
    lookup("Get_Existing_Quotes", "Get Existing Quotes", "Quote", [flt("OpportunityId", "EqualTo", "elementReference", "recordId")], "Count_Existing_Quotes"),
    lookup("Get_Renewal_Quote", "Get Renewal Quote", "Quote", [flt("Id", "EqualTo", "elementReference", "Initiate_Renewal_Action.renewRecordId")], "Update_Quote_Fields", first=True,
        desc="v2.1: reads the new renewal quote's start date for its name."),
])
updates = (f"    <recordUpdates>\n        <name>Update_Quote_Fields</name>\n        <label>Link Quote to Opportunity</label>\n{loc('Update_Quote_Fields')}"
           + conn("connector", "Screen_Success") + conn("faultConnector", "Handle_Link_Error")
           + "        <filterLogic>and</filterLogic>\n" + flt("Id", "EqualTo", "elementReference", "Initiate_Renewal_Action.renewRecordId")
           + "        <inputAssignments>\n            <field>OpportunityId</field>\n            <value>\n                <elementReference>recordId</elementReference>\n            </value>\n        </inputAssignments>\n"
           "        <inputAssignments>\n            <field>Name</field>\n            <value>\n                <elementReference>fx_Renewal_Quote_Name</elementReference>\n            </value>\n        </inputAssignments>\n"
           "        <inputAssignments>\n            <field>QuoteAccountId</field>\n            <value>\n                <elementReference>Get_Opportunity.AccountId</elementReference>\n            </value>\n        </inputAssignments>\n"
           "        <object>Quote</object>\n    </recordUpdates>\n")
link = '<p>Open the renewal quote <a href="/lightning/r/Quote/{!Initiate_Renewal_Action.renewRecordId}/view" rel="noopener noreferrer" target="_blank">here</a>.</p>'
screens = "".join([
    screen("Screen_Confirm", "Confirm Renewal", [
        text("Confirm_Header", H("Create Renewal Quote", "rgb(24, 24, 24)")),
        text("Confirm_Message", '<p><span style="color: rgb(68, 68, 68);">These renewable assets from account {!Get_Opportunity.Account.Name} will be included in the renewal quote. Untick any you don&#39;t want to renew.</span></p><p><br></p><p><b>Opportunity:</b> {!Get_Opportunity.Name}</p>'),
        text("Existing_Quote_Warning", '<p><span style="color: rgb(221, 122, 1);"><b>Heads up:</b> this opportunity already has {!var_ExistingQuoteCount} quote(s). Continuing creates another renewal quote.</span></p>',
             vis=("var_ExistingQuoteCount", "GreaterThan", "numberValue", "0.0")),
        table,
        text("Confirm_Action_Message", "<p><br></p><p>Click <b>Next</b> to create the renewal quote for the selected assets.</p>")], "Loop_Selected_Assets"),
    screen("Screen_Error", "Error", [
        text("Error_Header", H("✗ Error Creating Renewal Quote", "rgb(194, 57, 52)")),
        text("Error_Message", '<p>We hit a problem while creating the renewal quote:</p><p><br></p><p><i style="color: rgb(194, 57, 52);">{!var_ErrorMessage}</i></p><p><br></p><p>Please contact your administrator if this persists. Click <b>Finish</b> to close.</p>'),
        text("Error_Quote_Link", link, vis=("Initiate_Renewal_Action.renewRecordId", "IsNull", "booleanValue", "false"))]),
    screen("Screen_No_Assets", "No Renewable Assets", [
        text("NoAssets_Header", H("⚠ No Renewable Assets", "rgb(255, 153, 0)")),
        text("NoAssets_Message", "<p>No renewable assets were found for this opportunity.</p><p><br></p><p>To create a renewal quote, check that:</p><ul><li>The opportunity has products</li><li>The account has lifecycle-managed assets for those products</li><li>Those assets have <b>Renewal Term</b> and <b>Renewal Term Unit</b> set</li><li>Their lifecycle end date hasn&#39;t passed</li></ul><p><br></p><p>Bundle components are renewed through their bundle, so they aren&#39;t listed separately. Click <b>Finish</b> to close.</p>")]),
    screen("Screen_Success", "Success", [
        text("Success_Header", H("✓ Renewal Quote Created", "rgb(46, 132, 74)")),
        text("Success_Message", link)]),
])
start = "    <start>\n        <locationX>50</locationX>\n        <locationY>0</locationY>\n" + conn("connector", "Get_Opportunity") + "    </start>\n"
def var(name, dtype, coll=False, inp=False, obj=None, default=None, scale=None):
    s = f"    <variables>\n        <name>{name}</name>\n        <dataType>{dtype}</dataType>\n        <isCollection>{'true' if coll else 'false'}</isCollection>\n        <isInput>{'true' if inp else 'false'}</isInput>\n        <isOutput>false</isOutput>\n"
    if obj: s += f"        <objectType>{obj}</objectType>\n"
    if scale is not None: s += f"        <scale>{scale}</scale>\n"
    if default is not None: s += f"        <value>\n            {default}\n        </value>\n"
    return s + "    </variables>\n"
variables = "".join([var("col_CandidateIds", "String", coll=True), var("col_ProductIds", "String", coll=True), var("col_RenewableAssetIds", "String", coll=True),
                     var("col_SelectedAssetIds", "String", coll=True), var("recordId", "String", inp=True),
                     var("var_BundleChildIds", "String", default="<stringValue></stringValue>"), var("var_ErrorMessage", "String"),
                     var("var_ExistingQuoteCount", "Number", scale=0, default="<numberValue>0.0</numberValue>")])
meta = ("    <processMetadataValues>\n        <name>BuilderType</name>\n        <value>\n            <stringValue>LightningFlowBuilder</stringValue>\n        </value>\n    </processMetadataValues>\n"
        "    <processMetadataValues>\n        <name>CanvasMode</name>\n        <value>\n            <stringValue>FREE_FORM_CANVAS</stringValue>\n        </value>\n    </processMetadataValues>\n"
        "    <processMetadataValues>\n        <name>OriginBuilderType</name>\n        <value>\n            <stringValue>LightningFlowBuilder</stringValue>\n        </value>\n    </processMetadataValues>\n")
desc = ("Screen flow launched from the Renewal Quote action on Opportunity. Finds the account's renewable assets for the opportunity's products "
        "(lifecycle-managed, full renewal term, not ended, bundle components excluded), lets the rep confirm or untick assets, creates a renewal quote "
        "with initiateRenewal and links it to the opportunity. v2: account-scoped bundle lookup, no nested loops, honours row selection, duplicate-quote warning, fault handling on the link step.")
flow = ('<?xml version="1.0" encoding="UTF-8"?>\n<Flow xmlns="http://soap.sforce.com/2006/04/metadata">\n' + actions + "    <apiVersion>66.0</apiVersion>\n"
        "    <areMetricsLoggedToDataCloud>false</areMetricsLoggedToDataCloud>\n" + assignments + decisions + f"    <description>{x(desc)}</description>\n"
        "    <environments>Default</environments>\n" + formulas + "    <interviewLabel>RLM Create Renewal Quote from Opp {!$Flow.CurrentDateTime}</interviewLabel>\n"
        "    <label>RLM Create Renewal Quote from Opp</label>\n" + loops + meta + "    <processType>Flow</processType>\n" + lookups + updates + screens + start
        + "    <status>Active</status>\n" + variables + "</Flow>\n")
open(OUT, "w").write(flow)
print("written", len(flow))
