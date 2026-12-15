"""Rasterize the approved NearBind mark for app and website asset paths."""
from pathlib import Path
from PIL import Image
import json

root = Path(__file__).resolve().parents[1]
source = Path(r'C:\Users\chand\Downloads\nearbind-ag\01-All-Concepts\58-N-Tether-Arc.png')
logo = Image.open(source).convert('RGB')
assert logo.size == (1024, 1024)

def save(path, size):
    path.parent.mkdir(parents=True, exist_ok=True)
    logo.resize((size,size), Image.Resampling.LANCZOS).save(path)

save(root/'desktop/public/icon.png',256)
logo.save(root/'desktop/icon.ico',format='ICO',sizes=[(s,s) for s in (16,24,32,48,64,128,256)])
save(root/'android/app/src/main/res/drawable-nodpi/ic_clipshare_app.png',256)
save(root/'website/public/assets/logo/nearbind-icon.png',512)
for extension in (root/'browser-extension',root/'desktop/browser-extension'):
    for size in (16,32,48,128):save(extension/'icons'/f'icon-{size}.png',size)

for platform in ('ios','macosApp'):
    catalog=root/platform/'Assets.xcassets/AppIcon.appiconset'
    catalog.mkdir(parents=True,exist_ok=True)
    entries=[]
    if platform=='ios':
        save(catalog/'AppIcon-1024.png',1024)
        entries=[dict(filename='AppIcon-1024.png',idiom='universal',platform='ios',size='1024x1024')]
    else:
        for size in (16,32,128,256,512):
            for scale in (1,2):
                filename=f'AppIcon-{size}x{scale}.png'
                save(catalog/filename,size*scale)
                entries.append(dict(filename=filename,idiom='mac',scale=f'{scale}x',size=f'{size}x{size}'))
    (catalog/'Contents.json').write_text(json.dumps(dict(images=entries,info=dict(author='xcode',version=1)),indent=2),encoding='utf-8')

# Android legacy launcher assets. Adaptive layers can be added from this master.
for density,size in [('mdpi',48),('hdpi',72),('xhdpi',96),('xxhdpi',144),('xxxhdpi',192)]:
    for name in ('ic_launcher','ic_launcher_round'):
        save(root/'android/app/src/main/res'/f'mipmap-{density}'/f'{name}.png',size)
print('NearBind icon assets generated from',source)
