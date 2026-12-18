# RC-50 helper for the two-stage template design.
#
#   clone  : Stage 2. Make <PFX>_Customer_Quote + <PFX>CustomerQuoteExtract/Transform from the QB base,
#            changing only brand surfaces (logo, colours, seller text, optional legal text). Placeholders,
#            mapper logic, formulas, filters and field paths are never touched.
#            python3 -I brand_clone.py clone brand.json
#   rekey  : Stage 1 path B. Give a golden mapper the target org's item record Ids (matched by
#            input/output field and sequence), new global keys, and keep the target's header settings.
#            python3 -I brand_clone.py rekey <golden.rpt-meta.xml> <target-retrieved.rpt-meta.xml> <out.rpt-meta.xml>
#   newkeys: Stage 1 path A. New global keys only (record Ids may stay; a fresh org tolerates them).
#            python3 -I brand_clone.py newkeys <in.rpt-meta.xml> <out.rpt-meta.xml>
#
# brand.json (see brand.example.json):
# { "prefix": "AC", "source": {"docx": "...", "meta": "...", "extract": "...", "transform": "..."},
#   "out": "force-app/main/default",
#   "logo": "acme-logo.png", "logoDescription": "Acme Corp logo",
#   "colors": {"primary": "FEC62E", "accent": "FEC62E", "dark": "111111", "light": null, "neutral": null},
#   "text": {"QuantumBit Solutions": "Acme Corp", "A Smartbyte Company": "Example tagline",
#            "Techno Drive": "", "Suite 800, 250 2nd Street SW": "333 N Green St", "Chicago, IL 60640": "Chicago, IL 60607",
#            "Business #: 834181141RT0001": "Business #: 12-3456789"} }
import html, json, os, re, struct, sys, uuid, zipfile

QB_COLORS = {'primary': ['4C94D8'], 'accent': ['4F81BD'], 'dark': ['182352'], 'light': ['F4F6F8', 'EFEFEF'], 'neutral': ['7F7F7F']}
ITEM = re.compile(r'<omniDataTransformItem>.*?</omniDataTransformItem>', re.S)

def newkeys(s):
    return re.sub(r'<globalKey>[^<]*</globalKey>', lambda m: f'<globalKey>{uuid.uuid4()}</globalKey>', s)

def item_sig(i):
    g = lambda t: (re.search(rf'<{t}>([^<]*)</{t}>', i) or [None, ''])[1]
    return tuple(g(t) for t in ('inputObjectName', 'inputFieldName', 'outputFieldName', 'outputObjectName', 'inputObjectQuerySequence',
                                'filterGroup', 'filterOperator', 'filterValue', 'formulaExpression', 'formulaResultPath',
                                'formulaSequence', 'outputCreationSequence', 'linkedObjectSequence'))

def rename_mapper(s, old, new):
    s = s.replace(f'<name>{old}</name>', f'<name>{new}</name>')
    s = re.sub(rf'<uniqueName>{old}_\d+</uniqueName>', f'<uniqueName>{new}_1</uniqueName>', s)
    s = re.sub(r'<versionNumber>[^<]*</versionNumber>', '<versionNumber>1.0</versionNumber>', s, count=1)
    # same-org clone: items must not point at the source mapper's records
    s = re.sub(r'\s*<omniDataTransformation>[^<]*</omniDataTransformation>', '', s)
    s = re.sub(r'\s*<omniDataTransformationId>[^<]*</omniDataTransformationId>', '', s)
    return newkeys(s)

def png_size(b):
    assert b[:8] == b'\x89PNG\r\n\x1a\n', 'logo must be a PNG'
    return struct.unpack('>II', b[16:24])

def clone(cfg):
    P, src, out = cfg['prefix'], cfg['source'], cfg.get('out', 'force-app/main/default')
    E, T, TPL = f'{P}CustomerQuoteExtract', f'{P}CustomerQuoteTransform', f'{P}_Customer_Quote'
    os.makedirs(f'{out}/omniDataTransforms', exist_ok=True); os.makedirs(f'{out}/documentTemplates', exist_ok=True)
    ex = open(src['extract']).read(); tr = open(src['transform']).read()
    old_e = re.search(r'<uniqueName>([^<]*)_\d+</uniqueName>', ex).group(1)
    old_t = re.search(r'<uniqueName>([^<]*)_\d+</uniqueName>', tr).group(1)
    open(f'{out}/omniDataTransforms/{E}_1.rpt-meta.xml', 'w').write(rename_mapper(ex, old_e, E))
    open(f'{out}/omniDataTransforms/{T}_1.rpt-meta.xml', 'w').write(rename_mapper(tr, old_t, T))

    m = open(src['meta']).read()
    m = m.replace(f'<extractOmniDataTransformName>{old_e}<', f'<extractOmniDataTransformName>{E}<')
    m = m.replace(f'<mapperOmniDataTransformName>{old_t}<', f'<mapperOmniDataTransformName>{T}<')
    m = re.sub(r'<name>[^<]*</name>', f'<name>{TPL}</name>', m, count=1)
    m = re.sub(r'<uniqueName>[^<]*</uniqueName>', f'<uniqueName>{TPL}_1</uniqueName>', m)
    m = re.sub(r'<versionNumber>[^<]*</versionNumber>', '<versionNumber>1</versionNumber>', m)
    m = m.replace('<isActive>true</isActive>', '<isActive>false</isActive>').replace('<status>Active</status>', '<status>Draft</status>')
    open(f'{out}/documentTemplates/{TPL}_1.dt-meta.xml', 'w').write(m)

    zin = zipfile.ZipFile(src['docx'])
    files = {n: zin.read(n) for n in zin.namelist()}
    cmap = {}
    for role, olds in QB_COLORS.items():
        new = (cfg.get('colors') or {}).get(role)
        if new:
            for o in olds: cmap[o] = new.lstrip('#').upper()
    texts = cfg.get('text') or {}
    logo_rel = None
    if cfg.get('logo'):
        rels = files.get('word/_rels/header1.xml.rels', b'').decode()
        hdr = files['word/header1.xml'].decode()
        rid = re.search(r'<a:blip r:embed="([^"]+)"', hdr).group(1)
        logo_rel = 'word/' + re.search(rf'Id="{rid}"[^>]*Target="([^"]+)"', rels).group(1)
    for n in list(files):
        if not re.match(r'word/(document|header\d*|footer\d*|styles)\.xml$', n): continue
        x = files[n].decode('utf8')
        for o, nw in cmap.items():
            x = re.sub(rf'(=")#?{o}(")', rf'\g<1>{nw}\2', x, flags=re.I)
        for o, nw in texts.items():
            x = x.replace('>' + html.escape(o, quote=False) + '<', '>' + html.escape(nw, quote=False) + '<')
        if logo_rel and n.startswith('word/header'):
            w, h = png_size(open(cfg['logo'], 'rb').read())
            def ext(mm):
                cy = int(mm.group(2)); return f'{mm.group(1)}cx="{int(cy * w / h)}" cy="{cy}"'
            x = re.sub(r'(<wp:extent )cx="\d+" cy="(\d+)"', ext, x)
            x = re.sub(r'(<a:ext )cx="\d+" cy="(\d+)"', ext, x)
            if cfg.get('logoDescription'):
                x = re.sub(r'descr="[^"]*"', 'descr="' + html.escape(cfg['logoDescription']) + '"', x)
        files[n] = x.encode('utf8')
    if logo_rel: files[logo_rel] = open(cfg['logo'], 'rb').read()
    dt = f'{out}/documentTemplates/{TPL}_1.dt'
    with zipfile.ZipFile(dt, 'w', zipfile.ZIP_DEFLATED) as zo:
        for n in zin.namelist(): zo.writestr(n, files[n])
    body = b''.join(v for k, v in files.items() if k.endswith('.xml')).decode('utf8', 'ignore')
    left = {o: len(re.findall(o, body, re.I)) for o in cmap}
    print('wrote', E, T, TPL, '| old colours left:', {k: v for k, v in left.items() if v} or 'none',
          '| text replaced:', sum(1 for o in texts if html.escape(o, quote=False) not in body), 'of', len(texts))

def rekey(golden, target, out):
    g, t = open(golden).read(), open(target).read()
    tid = {}   # signature -> queue of target record Ids (duplicates are matched in order, never reused)
    for i in ITEM.findall(t):
        rid = re.search(r'<omniDataTransformationId>([^<]*)', i)
        if rid: tid.setdefault(item_sig(i), []).append(rid.group(1))
    missing = 0
    def fix(mm):
        nonlocal missing
        i = mm.group(0); q = tid.get(item_sig(i)); new = q.pop(0) if q else None
        if new:
            i = re.sub(r'<omniDataTransformation>[^<]*<', f'<omniDataTransformation>{new}<', i)
            i = re.sub(r'<omniDataTransformationId>[^<]*<', f'<omniDataTransformationId>{new}<', i)
        else:
            missing += 1
            i = re.sub(r'\s*<omniDataTransformation(Id)?>[^<]*</omniDataTransformation(Id)?>', '', i)
        return i
    g = ITEM.sub(fix, g)
    for tag in ('targetOutputFileName', 'targetOutputDocumentIdentifier', 'fieldLevelSecurityEnabled'):
        tv = re.search(rf'<{tag}>([^<]*)</{tag}>', t)
        if tv and f'<{tag}>' in g: g = re.sub(rf'<{tag}>[^<]*</{tag}>', f'<{tag}>{tv.group(1)}</{tag}>', g)
    open(out, 'w').write(newkeys(g))
    print(f'rekeyed {len(ITEM.findall(g))} items; {missing} had no match in the target (Ids removed, created new)')

if __name__ == '__main__':
    cmd = sys.argv[1]
    if cmd == 'clone': clone(json.load(open(sys.argv[2])))
    elif cmd == 'rekey': rekey(*sys.argv[2:5])
    elif cmd == 'newkeys': open(sys.argv[3], 'w').write(newkeys(open(sys.argv[2]).read())); print('new keys written')
    else: sys.exit(__doc__ or 'clone | rekey | newkeys')
