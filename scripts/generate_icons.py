"""Generate Nearbind icons. Requires Pillow and CairoSVG."""
from pathlib import Path
from io import BytesIO
import json
import shutil
import xml.etree.ElementTree as ET

import resvg_py
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
OUT = Path(r"C:\Users\chand\Downloads\NearBind")
BRAND = OUT / "assets" / "brand"
BRAND.mkdir(parents=True, exist_ok=True)
(ROOT / 'assets' / 'brand').mkdir(parents=True, exist_ok=True)

BG = '<rect width="1024" height="1024" rx="225" fill="url(#bg)"/><circle cx="510" cy="490" r="390" fill="url(#halo)" opacity=".5"/>'
DEFS = '''<defs><linearGradient id="bg" x2="1" y2="1"><stop stop-color="#0B1020"/><stop offset="1" stop-color="#111827"/></linearGradient><radialGradient id="halo"><stop stop-color="#3542A0" stop-opacity=".55"/><stop offset="1" stop-color="#0B1020" stop-opacity="0"/></radialGradient><linearGradient id="accent" x2="1" y2="1"><stop stop-color="#22D3EE"/><stop offset="1" stop-color="#6366F1"/></linearGradient></defs>'''

# Heavy geometry stays legible at favicon size. Concept 1 is the selected master.
MARKS = [
    '<rect x="200" y="275" width="530" height="365" rx="64" fill="none" stroke="white" stroke-width="76"/><rect x="585" y="440" width="210" height="340" rx="65" fill="#111827" stroke="white" stroke-width="72"/><path d="M315 730 Q430 820 530 720" fill="none" stroke="url(#accent)" stroke-width="78" stroke-linecap="round"/>',
    '<rect x="200" y="280" width="500" height="360" rx="60" fill="none" stroke="white" stroke-width="80"/><rect x="590" y="420" width="210" height="370" rx="65" fill="#111827" stroke="url(#accent)" stroke-width="75"/>',
    '<path d="M210 510 A300 300 0 0 1 730 310" fill="none" stroke="white" stroke-width="90" stroke-linecap="round"/><path d="M810 510 A300 300 0 0 1 290 710" fill="none" stroke="url(#accent)" stroke-width="90" stroke-linecap="round"/>',
    '<rect x="195" y="360" width="630" height="300" rx="110" fill="none" stroke="white" stroke-width="84"/><circle cx="360" cy="510" r="54" fill="url(#accent)"/><circle cx="665" cy="510" r="54" fill="url(#accent)"/>',
    '<path d="M225 420 Q385 235 515 420 Q645 605 800 420" fill="none" stroke="white" stroke-width="105" stroke-linecap="round"/><path d="M225 610 Q385 425 515 610 Q645 795 800 610" fill="none" stroke="url(#accent)" stroke-width="85" stroke-linecap="round"/>',
    '<circle cx="320" cy="510" r="120" fill="none" stroke="white" stroke-width="85"/><circle cx="700" cy="510" r="120" fill="none" stroke="white" stroke-width="85"/><path d="M440 510 H580" stroke="url(#accent)" stroke-width="85"/>',
    '<path d="M230 345 H720 V565 H430" fill="none" stroke="white" stroke-width="90" stroke-linecap="round" stroke-linejoin="round"/><path d="M790 680 H300 V460 H590" fill="none" stroke="url(#accent)" stroke-width="90" stroke-linecap="round" stroke-linejoin="round"/>',
    '<path d="M235 350 H790 V665 H235 Z" fill="none" stroke="white" stroke-width="85" stroke-linejoin="round"/><path d="M390 510 H635 M550 430 L635 510 L550 590" fill="none" stroke="url(#accent)" stroke-width="75" stroke-linecap="round" stroke-linejoin="round"/>',
    '<circle cx="510" cy="510" r="300" fill="none" stroke="white" stroke-width="80"/><path d="M310 510 H710 M610 410 L710 510 L610 610" fill="none" stroke="url(#accent)" stroke-width="85" stroke-linecap="round" stroke-linejoin="round"/>',
    '<path d="M280 300 V720 H510 M745 300 V720 H515" fill="none" stroke="white" stroke-width="90" stroke-linecap="round" stroke-linejoin="round"/><circle cx="510" cy="510" r="68" fill="url(#accent)"/>',
    '<path d="M240 510 L510 245 L780 510 L510 775 Z" fill="none" stroke="white" stroke-width="85" stroke-linejoin="round"/><path d="M380 510 H650" stroke="url(#accent)" stroke-width="80" stroke-linecap="round"/>',
    '<rect x="250" y="245" width="525" height="525" rx="150" fill="none" stroke="white" stroke-width="85"/><path d="M330 510 H695 M590 410 L695 510 L590 610" fill="none" stroke="url(#accent)" stroke-width="80" stroke-linecap="round" stroke-linejoin="round"/>',
    '<path d="M260 360 Q510 165 760 360 M260 660 Q510 855 760 660" fill="none" stroke="white" stroke-width="92" stroke-linecap="round"/><path d="M340 510 H680" stroke="url(#accent)" stroke-width="95" stroke-linecap="round"/>',
    '<rect x="245" y="250" width="300" height="525" rx="70" fill="none" stroke="white" stroke-width="82"/><rect x="505" y="250" width="275" height="525" rx="70" fill="none" stroke="url(#accent)" stroke-width="82"/>',
    '<path d="M240 330 H600 Q785 330 785 510 Q785 690 600 690 H240" fill="none" stroke="white" stroke-width="90" stroke-linecap="round"/><path d="M240 510 H625" stroke="url(#accent)" stroke-width="88" stroke-linecap="round"/>',
]

def svg(mark, tray=False):
    body = mark if not tray else '<path d="M220 340 H650 V580 H430 M805 690 H575 V480" fill="none" stroke="white" stroke-width="115" stroke-linecap="round" stroke-linejoin="round"/>'
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">{DEFS}{"" if tray else BG}{body}</svg>'

def png(source, size, path, opaque=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    raw = resvg_py.svg_to_bytes(svg_string=source, width=size, height=size)
    im = Image.open(BytesIO(raw)).convert('RGBA')
    if opaque:
        base = Image.new('RGB', im.size, '#0B1020')
        base.paste(im, mask=im.getchannel('A'))
        im = base
    im.save(path)
    return im

master = svg(MARKS[0])
tray = svg('', True)
(BRAND / 'nearbind-icon.svg').write_text(master, encoding='utf-8')
(BRAND / 'nearbind-tray.svg').write_text(tray, encoding='utf-8')
shutil.copy2(BRAND / 'nearbind-icon.svg', ROOT / 'assets' / 'brand' / 'nearbind-icon.svg')
shutil.copy2(BRAND / 'nearbind-tray.svg', ROOT / 'assets' / 'brand' / 'nearbind-tray.svg')
for i, mark in enumerate(MARKS, 1):
    (OUT / 'concepts').mkdir(exist_ok=True)
    (OUT / 'concepts' / f'{i:02d}.svg').write_text(svg(mark), encoding='utf-8')
preview = '<!doctype html><meta charset="utf-8"><title>Nearbind icon concepts</title><style>body{background:#080c18;color:white;font:16px system-ui;margin:32px}main{display:grid;grid-template-columns:repeat(auto-fit,minmax(270px,1fr));gap:20px}.card{background:#151d30;border:1px solid #30405c;border-radius:20px;padding:20px}.samples{display:flex;align-items:center;gap:16px}.samples img{image-rendering:auto}</style><h1>Nearbind · 15 icon concepts</h1><p>Concept 01 is the current master. Compare at 16, 64, and 256 pixels.</p><main>'
for i in range(1,16):
    preview += f'<div class="card"><h2>Concept {i:02d}</h2><div class="samples">'+''.join(f'<img src="concepts/{i:02d}.svg" width="{s}" height="{s}">' for s in (16,64,256))+'</div></div>'
(OUT / 'icon-preview.html').write_text(preview+'</main>', encoding='utf-8')

# Windows and web UI
desktop = ROOT / 'desktop'
sizes = (16,24,32,48,64,128,256)
frames = [png(master,s,OUT / 'windows' / f'icon-{s}.png') for s in sizes]
frames[-1].save(desktop / 'icon.ico', format='ICO', sizes=[(s,s) for s in sizes])
shutil.copy2(desktop / 'icon.ico', OUT / 'windows' / 'icon.ico')
for s in (16,32,64):
    png(master,s,desktop / 'public' / f'nearbind-{s}.png')
    png(tray,s,desktop / 'public' / f'nearbind-tray-{s}.png')
png(master,256,desktop / 'public' / 'icon.png')

# Apple icon catalogs
for platform in ('ios','macosApp'):
    cat = ROOT / platform / 'Assets.xcassets' / 'AppIcon.appiconset'
    cat.mkdir(parents=True, exist_ok=True)
    entries=[]
    if platform=='ios':
        png(master,1024,cat / 'AppIcon-1024.png',True)
        entries=[{'filename':'AppIcon-1024.png','idiom':'universal','platform':'ios','size':'1024x1024'}]
    else:
        for s in (16,32,128,256,512):
            for scale in (1,2):
                name=f'AppIcon-{s}x{scale}.png'
                png(master,s*scale,cat/name)
                entries.append({'filename':name,'idiom':'mac','scale':f'{scale}x','size':f'{s}x{s}'})
        for s in (18,36): png(tray,s,ROOT/platform/f'NearbindMenuTemplate-{s}.png')
    (cat/'Contents.json').write_text(json.dumps({'images':entries,'info':{'author':'xcode','version':1}},indent=2),encoding='utf-8')
    shutil.copytree(cat,OUT/platform/'AppIcon.appiconset',dirs_exist_ok=True)

# Android adaptive layers and legacy icons
res=ROOT/'android'/'app'/'src'/'main'/'res'
vector='''<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108"><path android:fillColor="#FFFFFFFF" android:pathData="M31,38 L69,38 Q73,38 73,42 L73,63 L62,63 M70,52 L78,52 Q82,52 82,56 L82,76 Q82,80 78,80 L68,80 Q64,80 64,76 L64,56 Q64,52 68,52 Z" android:strokeColor="#FFFFFFFF" android:strokeWidth="2"/><path android:fillColor="#00000000" android:pathData="M32,71 Q43,79 54,70" android:strokeColor="#FF22D3EE" android:strokeWidth="7" android:strokeLineCap="round"/></vector>'''
mono='''<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108"><path android:fillColor="#FFFFFFFF" android:pathData="M28,34 H72 V62 H58 M67,48 H80 V79 H67 Z"/></vector>'''
background='''<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108"><path android:fillColor="#FF0B1020" android:pathData="M0,0 H108 V108 H0 Z"/></vector>'''
for name,data in [('ic_launcher_foreground',vector),('ic_launcher_monochrome',mono),('ic_launcher_background',background),('ic_nearbind_status',mono)]:
    path=res/'drawable'/f'{name}.xml';path.parent.mkdir(parents=True,exist_ok=True);path.write_text(data,encoding='utf-8');ET.parse(path)
adaptive=res/'mipmap-anydpi-v26';adaptive.mkdir(exist_ok=True)
adaptive_xml='<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android"><background android:drawable="@drawable/ic_launcher_background"/><foreground android:drawable="@drawable/ic_launcher_foreground"/><monochrome android:drawable="@drawable/ic_launcher_monochrome"/></adaptive-icon>'
for n in ('ic_launcher','ic_launcher_round'):(adaptive/f'{n}.xml').write_text(adaptive_xml,encoding='utf-8')
for density,size in [('mdpi',48),('hdpi',72),('xhdpi',96),('xxhdpi',144),('xxxhdpi',192)]:
    directory=res/f'mipmap-{density}'
    for n in ('ic_launcher','ic_launcher_round'):png(master,size,directory/f'{n}.png')
png(master,256,res/'drawable-nodpi'/'ic_clipshare_app.png')
shutil.copytree(res/'drawable',OUT/'android'/'drawable',dirs_exist_ok=True)
for d in res.glob('mipmap-*'):shutil.copytree(d,OUT/'android'/d.name,dirs_exist_ok=True)

# Extension icons in both copies
for extension in (ROOT/'browser-extension',ROOT/'desktop'/'browser-extension'):
    for s in (16,32,48,128):png(master,s,extension/'icons'/f'icon-{s}.png')
    for manifest in ('manifest.json','manifest.firefox.json'):
        p=extension/manifest;data=json.loads(p.read_text(encoding='utf-8'))
        data['icons']={str(s):f'icons/icon-{s}.png' for s in (16,32,48,128)}
        data['action']['default_icon']={str(s):f'icons/icon-{s}.png' for s in (16,32,48,128)}
        p.write_text(json.dumps(data,indent=2)+'\n',encoding='utf-8')
shutil.copytree(ROOT/'browser-extension'/'icons',OUT/'browser-extension'/'icons',dirs_exist_ok=True)

# Verify generated raster sizes and opaque App Store icon.
for p in OUT.rglob('*.png'):
    with Image.open(p) as im: assert im.width==im.height and im.width>0,p
with Image.open(ROOT/'ios'/'Assets.xcassets'/'AppIcon.appiconset'/'AppIcon-1024.png') as im:
    assert im.size==(1024,1024) and im.mode=='RGB'
for p in ROOT.rglob('AppIcon.appiconset/Contents.json'):json.loads(p.read_text(encoding='utf-8'))
for platform in ('ios','macosApp'):
    cat=ROOT/platform/'Assets.xcassets'/'AppIcon.appiconset'
    for entry in json.loads((cat/'Contents.json').read_text(encoding='utf-8'))['images']:
        target=cat/entry['filename']
        assert target.is_file(),target
        base=int(entry['size'].split('x')[0]);scale=int(entry.get('scale','1x')[0])
        with Image.open(target) as im: assert im.size==(base*scale,base*scale),target
for extension in (ROOT/'browser-extension',ROOT/'desktop'/'browser-extension'):
    for manifest in ('manifest.json','manifest.firefox.json'):
        data=json.loads((extension/manifest).read_text(encoding='utf-8'))
        for size,path in data['icons'].items():
            with Image.open(extension/path) as im: assert im.size==(int(size),int(size)),path
for path in (res/'drawable').glob('*.xml'):ET.parse(path)
for path in adaptive.glob('*.xml'):ET.parse(path)
for density,size in [('mdpi',48),('hdpi',72),('xhdpi',96),('xxhdpi',144),('xxxhdpi',192)]:
    for name in ('ic_launcher','ic_launcher_round'):
        with Image.open(res/f'mipmap-{density}'/f'{name}.png') as im:assert im.size==(size,size)
with Image.open(desktop/'icon.ico') as im:assert set(im.info['sizes'])=={(s,s) for s in sizes}
print(f'Generated {len(MARKS)} concepts and platform assets in {OUT}')
