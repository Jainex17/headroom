"""Makes the scans small enough for the web. Usage: python3 textures.py <cache folder> <output folder>"""
import glob, json, os, sys
import numpy as np
from PIL import Image
cache, out = sys.argv[1:3]; os.makedirs(out, exist_ok=True)
SCANS = {'walnut': ('smoked_walnut_veneer', 1024), 'laminate': ('laminate_floor_02', 1024), 'concrete': ('brushed_concrete', 768), 'plaster': ('beige_wall_001', 512), 'oak': ('oak_veneer_01', 768)}
def save(im, path, q): im.save(path, 'WEBP', quality=q, method=6)
for name, (src, size) in SCANS.items():
    d = Image.open(f'{cache}/tex/{src}_diff.jpg').convert('RGB').resize((size, size), Image.LANCZOS)
    if name == 'brick':
        # The paint is blue. Only its light and dark parts are of use, the room picks the color.
        g = np.asarray(d.convert('L'), np.float32); g = np.clip((g - 25) * 1.25, 12, 245); d = Image.fromarray(np.stack([g] * 3, -1).astype(np.uint8))
    if name == 'wool':
        g = np.asarray(d.convert('L'), np.float32); g = np.clip(g * 1.9, 0, 255); d = Image.fromarray(np.stack([g] * 3, -1).astype(np.uint8))
    save(d, f'{out}/{name}.webp', 72); save(Image.open(f'{cache}/tex/{src}_nor.jpg').convert('RGB').resize((size, size), Image.LANCZOS), f'{out}/{name}-n.webp', 62)
for folder in sorted(glob.glob(f'{cache}/mod/*')):
    name = os.path.basename(folder); g = json.load(open(f'{folder}/{name}.gltf')); images = [i['uri'] for i in g['images']]
    def pick(t): return images[g['textures'][t['index']]['source']] if t else None
    for m in g['materials']:
        p = m.get('pbrMetallicRoughness', {}); key = m['name']
        for kind, file, q in (('', pick(p.get('baseColorTexture')), 74), ('-n', pick(m.get('normalTexture')), 60), ('-r', pick(p.get('metallicRoughnessTexture')), 55)):
            if file: save(Image.open(f'{folder}/{file}').convert('RGB').resize((512, 512), Image.LANCZOS), f'{out}/{key}{kind}.webp', q)
print(sum(os.path.getsize(f) for f in glob.glob(f'{out}/*.webp')) // 1024, 'KB in', len(glob.glob(f'{out}/*.webp')), 'pictures')
