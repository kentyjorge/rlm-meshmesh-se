"""RC-70: generates the SKU Visibility report pack + dashboard (5 reports, report folder, dashboard folder, dashboard).
Run from the project root:  python3 gen_sku_dashboards.py
Edit SETTINGS first. Output goes into force-app/main/default/{reports,dashboards}."""
import os

# ===== SETTINGS =====
P = 'RI'                                   # metadata prefix used by the report type and Motion field (RI_Assets_with_Asset_Actions, AssetAction.RI_Motion__c)
SKU_CODE_PREFIX = ''                       # optional: only products whose ProductCode starts with this (e.g. 'DEMO-'); '' = all products
REPORT_FOLDER = 'Revenue_Insights_Reports' # report folder API name
REPORT_FOLDER_LABEL = 'ARR and SKU Insights Reports'
DASH_FOLDER = 'RI_SKU_Dashboards'
DASH_FOLDER_LABEL = 'ARR and SKU Insights Dashboards'
DASHBOARD = P + '_SKU_Visibility'
DASHBOARD_TITLE = 'SKU Visibility'
RUNNING_USER = 'admin@example.com'         # REQUIRED: username of an active admin in the target org
BUNDLE_LABEL = 'Bundle'                    # used in the entitlements report name/description
# ====================

BASE = 'force-app/main/default'
D = f'{BASE}/reports'
os.makedirs(f'{D}/{REPORT_FOLDER}', exist_ok=True)
os.makedirs(f'{BASE}/dashboards/{DASH_FOLDER}', exist_ok=True)
open(f'{D}/{REPORT_FOLDER}-meta.xml', 'w').write(f'<?xml version="1.0" encoding="UTF-8"?>\n<ReportFolder xmlns="http://soap.sforce.com/2006/04/metadata">\n    <name>{REPORT_FOLDER_LABEL}</name>\n</ReportFolder>\n')
# the dashboard folder file MUST be <Folder>.dashboardFolder-meta.xml (a plain -meta.xml deploys as a report folder)
open(f'{BASE}/dashboards/{DASH_FOLDER}.dashboardFolder-meta.xml', 'w').write(f'<?xml version="1.0" encoding="UTF-8"?>\n<DashboardFolder xmlns="http://soap.sforce.com/2006/04/metadata">\n    <name>{DASH_FOLDER_LABEL}</name>\n</DashboardFolder>\n')

CT = f'{P}_Assets_with_Asset_Actions__c'
MOTION = f'{P}_Motion__c'

def col(f, agg=None):
    a = f'\n        <aggregateTypes>{agg}</aggregateTypes>' if agg else ''
    return f'    <columns>{a}\n        <field>{f}</field>\n    </columns>\n'
def crit(c, op, v):
    return f'        <criteriaItems>\n            <column>{c}</column>\n            <columnToColumn>false</columnToColumn>\n            <isUnlocked>true</isUnlocked>\n            <operator>{op}</operator>\n            <value>{v}</value>\n        </criteriaItems>\n'
def grp(tag, f):
    return f'    <{tag}>\n        <dateGranularity>Day</dateGranularity>\n        <field>{f}</field>\n        <sortOrder>Asc</sortOrder>\n    </{tag}>\n'
def report(api, name, desc, rtype, fmt, cols, crits, down=(), across=(), extra=''):
    x = '<?xml version="1.0" encoding="UTF-8"?>\n<Report xmlns="http://soap.sforce.com/2006/04/metadata">\n'
    x += ''.join(cols)
    x += f'    <description>{desc}</description>\n'
    x += '    <filter>\n' + ''.join(c for c in crits if c) + '    </filter>\n'
    x += f'    <format>{fmt}</format>\n'
    x += ''.join(grp('groupingsAcross', g) for g in across)
    x += ''.join(grp('groupingsDown', g) for g in down)
    x += f'    <name>{name}</name>\n    <reportType>{rtype}</reportType>\n    <scope>organization</scope>\n    <showDetails>true</showDetails>\n'
    x += extra + '</Report>\n'
    if rtype == CT:
        # custom report type columns use Asset$Field / Asset.AssetActions$Field, and need an all-time window
        x = x.replace('</Report>', '    <timeFrameFilter>\n        <dateColumn>Asset$LifecycleStartDate</dateColumn>\n        <interval>INTERVAL_CUSTOM</interval>\n    </timeFrameFilter>\n</Report>')
        for a, b in [('Asset.Account.Name__lookup', 'Asset$Account.Name'), ('Asset.Parent.Name__lookup', 'Asset$Parent.Name'), ('AssetAction.', 'Asset.AssetActions$'), ('Asset.Product2.', 'Asset$Product2.'), ('Asset.Name', 'Asset$Name'), ('Asset.Current', 'Asset$Current'), ('Asset.Lifecycle', 'Asset$Lifecycle')]:
            x = x.replace('<field>' + a, '<field>' + b).replace('<column>' + a, '<column>' + b)
    open(f'{D}/{REPORT_FOLDER}/{api}.report-meta.xml', 'w').write(x)

SKU = crit('Asset.Product2.ProductCode', 'startsWith', SKU_CODE_PREFIX) if SKU_CODE_PREFIX else ''
SKU_Q = crit('QLI.PRODUCT.PRODUCT_CODE', 'startsWith', SKU_CODE_PREFIX) if SKU_CODE_PREFIX else ''
INIT = crit('AssetAction.CategoryEnum', 'equals', 'Initial Sale')

report(f'{P}_SKU_Pipeline', 'SKU Pipeline', 'Quote lines by SKU: quantity, discount and value quoted.', 'QuoteProduct', 'Summary',
       [col('QUOTE_NAME'), col('ACCOUNT_NAME'), col('QLI.QUANTITY', 'Sum'), col('QLI.DISCOUNT'), col('QLI.TOTAL_PRICE', 'Sum')],
       [SKU_Q, crit('QLI.TOTAL_PRICE', 'greaterThan', '0')], down=['QLI.PRODUCT.NAME'],
       extra='    <timeFrameFilter>\n        <dateColumn>CLOSE_DATE</dateColumn>\n        <interval>INTERVAL_CUSTOM</interval>\n    </timeFrameFilter>\n')
report(f'{P}_SKUs_by_Account', 'SKUs by Account', 'What each customer owns: current seats per SKU (top-level assets).', CT, 'Matrix',
       [col('Asset.CurrentQuantity', 'Sum')],
       [SKU, INIT, crit('Asset.Parent.Name__lookup', 'equals', '')], down=['Asset.Account.Name__lookup'], across=['Asset.Name'])
report(f'{P}_Expansion_by_SKU', 'Expansion by SKU', 'Mid-term expansion by SKU: new product vs more seats (asset actions).', CT, 'Summary',
       [col('Asset.Account.Name__lookup'), col('AssetAction.QuantityChange', 'Sum'), col('AssetAction.Amount', 'Sum'), col('AssetAction.MrrChange', 'Sum')],
       [SKU, crit(f'AssetAction.{MOTION}', 'equals', 'More seats,New product (mid-term)'), crit('AssetAction.Amount', 'greaterThan', '0')],
       down=['Asset.Name', f'AssetAction.{MOTION}'])
report(f'{P}_Bundle_Entitlements', f'{BUNDLE_LABEL} Entitlements', f'One {BUNDLE_LABEL.lower()} purchase, many entitlements: bundle children as separate assets.', CT, 'Summary',
       [col('Asset.Name'), col('Asset.Product2.ProductCode'), col('Asset.CurrentQuantity', 'Sum'), col('Asset.CurrentMrr', 'Sum')],
       [SKU, INIT, crit('Asset.Parent.Name__lookup', 'notEqual', '')], down=['Asset.Account.Name__lookup', 'Asset.Parent.Name__lookup'])
report(f'{P}_What_They_Bought', 'What They Bought', 'What did they buy, when: SKUs per customer with term dates and MRR.', CT, 'Summary',
       [col('Asset.Name'), col('Asset.Product2.ProductCode'), col('Asset.CurrentQuantity', 'Sum'), col('Asset.LifecycleStartDate'), col('Asset.LifecycleEndDate'), col('Asset.CurrentMrr', 'Sum')],
       [SKU, INIT, crit('Asset.Parent.Name__lookup', 'equals', '')], down=['Asset.Account.Name__lookup'])

DASH = r"""<?xml version="1.0" encoding="UTF-8"?>
<Dashboard xmlns="http://soap.sforce.com/2006/04/metadata">
    <backgroundEndColor>#FFFFFF</backgroundEndColor>
    <backgroundFadeDirection>Diagonal</backgroundFadeDirection>
    <backgroundStartColor>#FFFFFF</backgroundStartColor>
    <dashboardType>SpecifiedUser</dashboardType>
    <description>SKU visibility: what customers quoted, bought and expanded, by SKU.</description>
    <isGridLayout>false</isGridLayout>
    <leftSection>
        <columnSize>Medium</columnSize>
        <components>
            <autoselectColumnsFromReport>true</autoselectColumnsFromReport>
            <chartAxisRange>Auto</chartAxisRange>
            <componentType>Bar</componentType>
            <displayUnits>Auto</displayUnits>
            <drillEnabled>false</drillEnabled>
            <drillToDetailEnabled>false</drillToDetailEnabled>
            <enableHover>true</enableHover>
            <expandOthers>false</expandOthers>
            <header>Quoted value by SKU</header>
            <legendPosition>Bottom</legendPosition>
            <report>{REPORT_FOLDER}/{P}_SKU_Pipeline</report>
            <showPercentage>false</showPercentage>
            <showValues>true</showValues>
            <sortBy>RowLabelAscending</sortBy>
            <useReportChart>false</useReportChart>
        </components>
        <components>
            <autoselectColumnsFromReport>true</autoselectColumnsFromReport>
            <componentType>Table</componentType>
            <displayUnits>Auto</displayUnits>
            <header>What they bought (by customer)</header>
            <indicatorHighColor>#54C254</indicatorHighColor>
            <indicatorLowColor>#C25454</indicatorLowColor>
            <indicatorMiddleColor>#C2C254</indicatorMiddleColor>
            <report>{REPORT_FOLDER}/{P}_What_They_Bought</report>
            <sortBy>RowLabelAscending</sortBy>
        </components>
    </leftSection>
    <middleSection>
        <columnSize>Medium</columnSize>
        <components>
            <autoselectColumnsFromReport>true</autoselectColumnsFromReport>
            <chartAxisRange>Auto</chartAxisRange>
            <componentType>BarStacked</componentType>
            <displayUnits>Auto</displayUnits>
            <drillEnabled>false</drillEnabled>
            <drillToDetailEnabled>false</drillToDetailEnabled>
            <enableHover>true</enableHover>
            <expandOthers>false</expandOthers>
            <header>Expansion by SKU: new product vs more seats</header>
            <legendPosition>Bottom</legendPosition>
            <report>{REPORT_FOLDER}/{P}_Expansion_by_SKU</report>
            <showPercentage>false</showPercentage>
            <showValues>true</showValues>
            <sortBy>RowLabelAscending</sortBy>
            <useReportChart>false</useReportChart>
        </components>
        <components>
            <autoselectColumnsFromReport>true</autoselectColumnsFromReport>
            <componentType>Metric</componentType>
            <displayUnits>Auto</displayUnits>
            <header>MRR under management</header>
            <indicatorHighColor>#54C254</indicatorHighColor>
            <indicatorLowColor>#C25454</indicatorLowColor>
            <indicatorMiddleColor>#C2C254</indicatorMiddleColor>
            <metricLabel>Monthly recurring revenue</metricLabel>
            <report>{REPORT_FOLDER}/{P}_What_They_Bought</report>
        </components>
    </middleSection>
    <rightSection>
        <columnSize>Medium</columnSize>
        <components>
            <autoselectColumnsFromReport>true</autoselectColumnsFromReport>
            <chartAxisRange>Auto</chartAxisRange>
            <componentType>BarStacked</componentType>
            <displayUnits>Auto</displayUnits>
            <drillEnabled>false</drillEnabled>
            <drillToDetailEnabled>false</drillToDetailEnabled>
            <enableHover>true</enableHover>
            <expandOthers>false</expandOthers>
            <header>Seats by customer and SKU</header>
            <legendPosition>Right</legendPosition>
            <report>{REPORT_FOLDER}/{P}_SKUs_by_Account</report>
            <showPercentage>false</showPercentage>
            <showValues>true</showValues>
            <sortBy>RowLabelAscending</sortBy>
            <useReportChart>false</useReportChart>
        </components>
        <components>
            <autoselectColumnsFromReport>true</autoselectColumnsFromReport>
            <componentType>Table</componentType>
            <displayUnits>Auto</displayUnits>
            <header>Bundle entitlements</header>
            <indicatorHighColor>#54C254</indicatorHighColor>
            <indicatorLowColor>#C25454</indicatorLowColor>
            <indicatorMiddleColor>#C2C254</indicatorMiddleColor>
            <report>{REPORT_FOLDER}/{P}_Bundle_Entitlements</report>
            <sortBy>RowLabelAscending</sortBy>
        </components>
    </rightSection>
    <runningUser>{RUNNING_USER}</runningUser>
    <textColor>#000000</textColor>
    <title>{DASHBOARD_TITLE}</title>
    <titleColor>#000000</titleColor>
    <titleSize>12</titleSize>
</Dashboard>
"""
dash = (DASH.replace('{REPORT_FOLDER}', REPORT_FOLDER).replace('{P}', P)
            .replace('{RUNNING_USER}', RUNNING_USER).replace('{DASHBOARD_TITLE}', DASHBOARD_TITLE)
            .replace('Bundle entitlements', f'{BUNDLE_LABEL} entitlements'))
open(f'{BASE}/dashboards/{DASH_FOLDER}/{DASHBOARD}.dashboard-meta.xml', 'w').write(dash)
print('ok', sorted(os.listdir(f'{D}/{REPORT_FOLDER}')), DASHBOARD)
