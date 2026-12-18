# RC-30: make QB_Guided_Quote deployable in a SINGLE-currency org (no CurrencyIsoCode field).
# Usage: python3 strip_currency.py QB_Guided_Quote.flow-meta.xml   (rewrites the file in place)
# Multi-currency orgs (most QuantumBit trial orgs) deploy the file unchanged.
import re, sys
p = sys.argv[1]
s = open(p).read()
n0 = s.count('CurrencyIsoCode')
s = re.sub(r'\s*<filters>\s*<field>CurrencyIsoCode</field>.*?</filters>', '', s, flags=re.S)
s = re.sub(r'\s*<queriedFields>CurrencyIsoCode</queriedFields>', '', s)
open(p, 'w').write(s)
print('removed', n0 - s.count('CurrencyIsoCode'), 'references; left:', s.count('CurrencyIsoCode'))
