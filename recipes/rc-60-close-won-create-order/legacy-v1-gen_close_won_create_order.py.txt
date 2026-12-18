import html, os
def esc(s): return html.escape(s, quote=True)
# ---------------- configure per org ----------------
PREFIX = 'KP'                             # flow / action name prefix
CLOSED_WON = 'Closed Won'                 # Opportunity StageName that is Won
ACCEPTED = 'Accepted'                     # Quote Status value for accepted
APPROVAL_FIELD = 'RLM_Approval_Status__c' # quote approval picklist; None = only gate on Quote.Status
FLOW = f'{PREFIX}_Close_Won_Create_Order'
OUT = f'force-app/main/default/flows/{FLOW}.flow-meta.xml'
# ----------------------------------------------------

def cond(left, op, rv):
    return f'''            <conditions>
                <leftValueReference>{left}</leftValueReference>
                <operator>{op}</operator>
                <rightValue>{rv}</rightValue>
            </conditions>
'''
S = lambda v: f'<stringValue>{esc(v)}</stringValue>'
B = lambda v: f'<booleanValue>{"true" if v else "false"}</booleanValue>'
E = lambda v: f'<elementReference>{v}</elementReference>'

def rule(name, logic, conds, target):
    return f'''        <rules>
            <name>{name}</name>
            <conditionLogic>{logic}</conditionLogic>
{''.join(conds)}            <connector><targetReference>{target}</targetReference></connector>
            <label>{name.replace('_',' ')}</label>
        </rules>
'''
def decision(name, label, rules, default, dlabel='Default'):
    return f'''    <decisions>
        <name>{name}</name>
        <label>{esc(label)}</label>
        <locationX>0</locationX>
        <locationY>0</locationY>
        <defaultConnector><targetReference>{default}</targetReference></defaultConnector>
        <defaultConnectorLabel>{esc(dlabel)}</defaultConnectorLabel>
{''.join(rules)}    </decisions>
'''
def filt(field, op, val):
    return f'''        <filters>
            <field>{field}</field>
            <operator>{op}</operator>
            <value>{val}</value>
        </filters>
'''
def lookup(name, label, obj, filters, logic, fields, target, fault=None):
    fc = f'        <faultConnector><targetReference>{fault}</targetReference></faultConnector>\n' if fault else ''
    q = ''.join(f'        <queriedFields>{f}</queriedFields>\n' for f in fields)
    return f'''    <recordLookups>
        <name>{name}</name>
        <label>{esc(label)}</label>
        <locationX>0</locationX>
        <locationY>0</locationY>
        <assignNullValuesIfNoRecordsFound>false</assignNullValuesIfNoRecordsFound>
        <connector><targetReference>{target}</targetReference></connector>
{fc}        <filterLogic>{logic}</filterLogic>
{''.join(filters)}        <getFirstRecordOnly>true</getFirstRecordOnly>
        <object>{obj}</object>
{q}        <storeOutputAutomatically>true</storeOutputAutomatically>
    </recordLookups>
'''
def update(name, label, obj, idref, field, value, target, fault):
    return f'''    <recordUpdates>
        <name>{name}</name>
        <label>{esc(label)}</label>
        <locationX>0</locationX>
        <locationY>0</locationY>
        <connector><targetReference>{target}</targetReference></connector>
        <faultConnector><targetReference>{fault}</targetReference></faultConnector>
        <filterLogic>and</filterLogic>
{filt('Id','EqualTo',E(idref))}        <inputAssignments>
            <field>{field}</field>
            <value>{S(value)}</value>
        </inputAssignments>
        <object>{obj}</object>
    </recordUpdates>
'''
def disp(name, text):
    return f'''        <fields>
            <name>{name}</name>
            <fieldText>{esc(text)}</fieldText>
            <fieldType>DisplayText</fieldType>
        </fields>
'''
def screen(name, label, fields, target=None, nextLabel=None):
    c = f'        <connector><targetReference>{target}</targetReference></connector>\n' if target else ''
    nl = f'        <nextOrFinishButtonLabel>{esc(nextLabel)}</nextOrFinishButtonLabel>\n' if nextLabel else ''
    return f'''    <screens>
        <name>{name}</name>
        <label>{esc(label)}</label>
        <locationX>0</locationX>
        <locationY>0</locationY>
        <allowBack>false</allowBack>
        <allowFinish>true</allowFinish>
        <allowPause>false</allowPause>
{c}{''.join(fields)}{nl}        <showFooter>true</showFooter>
        <showHeader>true</showHeader>
    </screens>
'''
def assign(name, label, to, val, target):
    return f'''    <assignments>
        <name>{name}</name>
        <label>{esc(label)}</label>
        <locationX>0</locationX>
        <locationY>0</locationY>
        <assignmentItems>
            <assignToReference>{to}</assignToReference>
            <operator>Assign</operator>
            <value>{val}</value>
        </assignmentItems>
        <connector><targetReference>{target}</targetReference></connector>
    </assignments>
'''
def fx(name, t, expr):
    return f'''    <formulas>
        <name>{name}</name>
        <dataType>{t}</dataType>
        <expression>{esc(expr)}</expression>
    </formulas>
'''
def var(name, t, inp=False):
    return f'''    <variables>
        <name>{name}</name>
        <dataType>{t}</dataType>
        <isCollection>false</isCollection>
        <isInput>{'true' if inp else 'false'}</isInput>
        <isOutput>false</isOutput>
    </variables>
'''
P = lambda h: f'<p>{h}</p>'

assignments = [
    assign('Asg_Synced_Quote', 'Use synced quote', 'varQuoteId', E('Get_Opportunity.SyncedQuoteId'), 'Get_Quote'),
    assign('Asg_Picked_Quote', 'Use picked quote', 'varQuoteId', E('Quote_Choice'), 'Get_Quote'),
]
decisions = [
    decision('Dec_Already_Closed', 'Already closed?', [
        rule('Is_Closed', 'and', [cond('Get_Opportunity.IsClosed', 'EqualTo', B(True))], 'Scr_Already_Closed')],
        'Dec_Synced_Quote', 'Open'),
    decision('Dec_Synced_Quote', 'Synced quote?', [
        rule('Has_Synced_Quote', 'and', [cond('Get_Opportunity.SyncedQuoteId', 'IsNull', B(False))], 'Asg_Synced_Quote')],
        'Get_Opp_Quotes', 'No synced quote'),
    decision('Dec_Has_Quotes', 'Any eligible quotes?', [
        rule('No_Quotes', 'and', [cond('Get_Opp_Quotes', 'IsNull', B(True))], 'Scr_No_Quote')],
        'Scr_Pick_Quote', 'Has quotes'),
    decision('Dec_Approval', 'Quote approved?', [
        rule('Not_Approved', 'or', [
            *([cond(f'Get_Quote.{APPROVAL_FIELD}', 'EqualTo', S('Pending')),
               cond(f'Get_Quote.{APPROVAL_FIELD}', 'EqualTo', S('Rejected'))] if APPROVAL_FIELD else []),
            cond('Get_Quote.Status', 'EqualTo', S('Rejected')),
            cond('Get_Quote.Status', 'EqualTo', S('Denied')),
            cond('Get_Quote.Status', 'EqualTo', S('Needs Review')),
            cond('Get_Quote.Status', 'EqualTo', S('In Review'))], 'Scr_Not_Approved')],
        'Get_Activated_Contract', 'Approved'),
    decision('Dec_Activated_Contract', 'Activated contract?', [
        rule('No_Activated_Contract', 'and', [cond('Get_Activated_Contract', 'IsNull', B(True))], 'Get_Any_Contract')],
        'Dec_Order_Readiness', 'Has activated contract'),
    decision('Dec_Order_Readiness', 'Ready for ordering?', [
        rule('Not_Ready', 'and', [cond('fx_Ready_For_Ordering', 'EqualTo', B(False))], 'Scr_Not_Ready')],
        'Scr_Confirm', 'Ready'),
]
dyn = f'''    <dynamicChoiceSets>
        <name>QuoteChoices</name>
        <dataType>String</dataType>
        <displayField>Name</displayField>
        <filterLogic>and</filterLogic>
{filt('OpportunityId','EqualTo',E('recordId'))}{filt('Status','NotEqualTo',S('Rejected'))}{filt('Status','NotEqualTo',S('Denied'))}        <object>Quote</object>
        <sortField>CreatedDate</sortField>
        <sortOrder>Desc</sortOrder>
        <valueField>Id</valueField>
    </dynamicChoiceSets>
'''
formulas = [
    fx('fx_Missing_BillToContact', 'Boolean', 'ISBLANK({!Get_Quote.BillToContactId})'),
    fx('fx_No_Quote_Lines', 'Boolean', 'OR(ISBLANK({!Get_Quote.LineItemCount}), {!Get_Quote.LineItemCount} = 0)'),
    fx('fx_Incomplete_BillTo', 'Boolean', 'OR(ISBLANK({!Get_Quote.BillingStreet}), ISBLANK({!Get_Quote.BillingCity}), ISBLANK({!Get_Quote.BillingCountry}))'),
    fx('fx_Incomplete_ShipTo', 'Boolean', 'OR(ISBLANK({!Get_Quote.ShippingStreet}), ISBLANK({!Get_Quote.ShippingCity}), ISBLANK({!Get_Quote.ShippingCountry}))'),
    fx('fx_Ready_For_Ordering', 'Boolean', 'NOT(OR({!fx_Missing_BillToContact}, {!fx_No_Quote_Lines}, {!fx_Incomplete_BillTo}, {!fx_Incomplete_ShipTo}))'),
    fx('fx_Not_Ready_Message', 'String',
       'IF({!fx_Missing_BillToContact}, "Bill To Contact is missing. ", "") & '
       'IF({!fx_No_Quote_Lines}, "The quote has no lines. ", "") & '
       'IF({!fx_Incomplete_BillTo}, "Bill To street, city or country is missing. ", "") & '
       'IF({!fx_Incomplete_ShipTo}, "Ship To street, city or country is missing. ", "")'),
    fx('fx_Contract_Message', 'String',
       'IF(ISBLANK({!Get_Any_Contract.Id}), "This quote doesn\'t have a contract yet.", '
       '"Contract " & {!Get_Any_Contract.ContractNumber} & " is " & TEXT({!Get_Any_Contract.Status}) & ", not Activated.")'),
]
lookups = [
    lookup('Get_Opportunity', 'Get Opportunity', 'Opportunity', [filt('Id','EqualTo',E('recordId'))], 'and',
           ['Id','Name','IsClosed','SyncedQuoteId'], 'Dec_Already_Closed', 'Scr_Error'),
    lookup('Get_Opp_Quotes', 'Get eligible quotes', 'Quote',
           [filt('OpportunityId','EqualTo',E('recordId')), filt('Status','NotEqualTo',S('Rejected')), filt('Status','NotEqualTo',S('Denied'))],
           'and', ['Id'], 'Dec_Has_Quotes', 'Scr_Error'),
    lookup('Get_Quote', 'Get Quote', 'Quote', [filt('Id','EqualTo',E('varQuoteId'))], 'and',
           ['Id','Name','Status',*([APPROVAL_FIELD] if APPROVAL_FIELD else []),'ContractId','BillToContactId','LineItemCount',
            'BillingStreet','BillingCity','BillingCountry','ShippingStreet','ShippingCity','ShippingCountry'],
           'Dec_Approval', 'Scr_Error'),
    lookup('Get_Activated_Contract', 'Get activated contract', 'Contract',
           [filt('Id','EqualTo',E('Get_Quote.ContractId')), filt('SourceQuoteId','EqualTo',E('varQuoteId')), filt('Status','EqualTo',S('Activated'))],
           '(1 OR 2) AND 3', ['Id','ContractNumber','Status'], 'Dec_Activated_Contract', 'Scr_Error'),
    lookup('Get_Any_Contract', 'Get any contract', 'Contract',
           [filt('Id','EqualTo',E('Get_Quote.ContractId')), filt('SourceQuoteId','EqualTo',E('varQuoteId'))],
           '1 OR 2', ['Id','ContractNumber','Status'], 'Scr_No_Activated_Contract', 'Scr_Error'),
]
updates = [
    update('Update_Opportunity', 'Close Won opportunity', 'Opportunity', 'recordId', 'StageName', CLOSED_WON, 'Update_Quote', 'Scr_Error'),
    update('Update_Quote', 'Accept quote', 'Quote', 'varQuoteId', 'Status', ACCEPTED, 'Create_Order', 'Scr_Error'),
]
radio = '''        <fields>
            <name>Quote_Choice</name>
            <choiceReferences>QuoteChoices</choiceReferences>
            <dataType>String</dataType>
            <fieldText>Quote</fieldText>
            <fieldType>RadioButtons</fieldType>
            <isRequired>true</isRequired>
        </fields>
'''
screens = [
    screen('Scr_Already_Closed', 'Already closed', [disp('Txt_Already_Closed', P('<b>{!Get_Opportunity.Name}</b> is already closed, so there is nothing to do.'))]),
    screen('Scr_No_Quote', 'No quote', [disp('Txt_No_Quote', P('<b>{!Get_Opportunity.Name}</b> has no quote that can be accepted. Create a quote first, then run Close Won &amp; Create Order again.'))]),
    screen('Scr_Pick_Quote', 'Choose the quote', [disp('Txt_Pick_Quote', P('This opportunity has no synced quote. Choose the quote to accept and order from.')), radio], 'Asg_Picked_Quote', 'Next'),
    screen('Scr_Not_Approved', 'Quote not approved', [disp('Txt_Not_Approved', P('<b>{!Get_Quote.Name}</b> can\'t be accepted yet. Quote status: <b>{!Get_Quote.Status}</b>. ' + (f'Approval status: <b>{{!Get_Quote.{APPROVAL_FIELD}}}</b>.' if APPROVAL_FIELD else '') + '') + P('Finish the approval, then run Close Won &amp; Create Order again. Nothing was changed.'))]),
    screen('Scr_No_Activated_Contract', 'No activated contract', [disp('Txt_No_Contract', P('<b>{!Get_Quote.Name}</b> doesn\'t have an activated contract. {!fx_Contract_Message}') + P('Create the contract from the quote and activate it, then run Close Won &amp; Create Order again. Nothing was changed.'))]),
    screen('Scr_Not_Ready', 'Quote not ready for ordering', [disp('Txt_Not_Ready', P('<b>{!Get_Quote.Name}</b> isn\'t ready for ordering: {!fx_Not_Ready_Message}') + P('Fix these on the quote, then run Close Won &amp; Create Order again. Nothing was changed.'))]),
    screen('Scr_Confirm', 'Confirm', [disp('Txt_Confirm', P('This will:') + P('1. Set <b>{!Get_Opportunity.Name}</b> to <b>Closed Won</b>.') + P('2. Mark quote <b>{!Get_Quote.Name}</b> as <b>Accepted</b>.') + P('3. Create the order from the quote (contract <b>{!Get_Activated_Contract.ContractNumber}</b> is activated).'))], 'Update_Opportunity', 'Close Won & Continue'),
    screen('Scr_Error', 'Something went wrong', [disp('Txt_Error', P('The action couldn\'t finish: {!$Flow.FaultMessage}'))]),
]
subflow = '''    <subflows>
        <name>Create_Order</name>
        <label>Create order from quote</label>
        <locationX>0</locationX>
        <locationY>0</locationY>
        <flowName>RLM_CreateOrdersFromQuote</flowName>
        <inputAssignments>
            <name>quoteId</name>
            <value><elementReference>varQuoteId</elementReference></value>
        </inputAssignments>
    </subflows>
'''
X = ['<?xml version="1.0" encoding="UTF-8"?>\n<Flow xmlns="http://soap.sforce.com/2006/04/metadata">\n    <apiVersion>68.0</apiVersion>\n']
X += assignments + decisions
X.append('    <description>Opportunity action: checks the quote (synced or picked) is approved, has an activated contract and is ready for ordering, then sets the opportunity to Closed Won, marks the quote Accepted and runs RLM_CreateOrdersFromQuote. Changes nothing if a check fails.</description>\n')
X.append(dyn)
X += formulas
X.append('    <interviewLabel>Close Won &amp; Create Order {!$Flow.CurrentDateTime}</interviewLabel>\n    <label>' + PREFIX + ' Close Won &amp; Create Order</label>\n')
X.append('''    <processMetadataValues><name>BuilderType</name><value><stringValue>LightningFlowBuilder</stringValue></value></processMetadataValues>
    <processMetadataValues><name>CanvasMode</name><value><stringValue>AUTO_LAYOUT_CANVAS</stringValue></value></processMetadataValues>
    <processMetadataValues><name>OriginBuilderType</name><value><stringValue>LightningFlowBuilder</stringValue></value></processMetadataValues>
    <processType>Flow</processType>
''')
X += lookups + updates
X += screens
X.append('''    <start>
        <locationX>0</locationX>
        <locationY>0</locationY>
        <connector><targetReference>Get_Opportunity</targetReference></connector>
    </start>
    <status>Active</status>
''')
X.append(subflow)
X += [var('recordId', 'String', True), var('varQuoteId', 'String')]
X.append('</Flow>\n')
os.makedirs(os.path.dirname(OUT), exist_ok=True)
open(OUT, 'w').write(''.join(X))
print('wrote', OUT)
