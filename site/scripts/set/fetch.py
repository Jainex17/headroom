"""Downloads the free scans (Poly Haven, CC0) that the rooms are made of. Usage: python3 fetch.py <cache folder>"""
import json, os, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
cache = sys.argv[1]
TEXTURES = {k: '1k' for k in ('smoked_walnut_veneer', 'laminate_floor_02', 'oak_veneer_01', 'beige_wall_001', 'brushed_concrete')}
MODELS = ['modern_ceiling_lamp_01']
def get(url, path=None):
    args = ['curl', '-s', '-f', '-m', '120', '--retry', '3', '-A', 'asset-fetch', url]
    if path:
        if os.path.exists(path) and os.path.getsize(path): return
        os.makedirs(os.path.dirname(path), exist_ok=True); args += ['-o', path]
    r = subprocess.run(args, capture_output=True)
    if r.returncode: print('FAILED', url)
    return r.stdout
jobs = []
def texture(name, size):
    d = json.loads(get(f'https://api.polyhaven.com/files/{name}'))
    for kind, key in (('diff', 'Diffuse'), ('nor', 'nor_gl'), ('rough', 'Rough')): jobs.append((d[key][size]['jpg']['url'], f'{cache}/tex/{name}_{kind}.jpg'))
def model(name):
    g = json.loads(get(f'https://api.polyhaven.com/files/{name}'))['gltf']['1k']['gltf']
    jobs.append((g['url'], f'{cache}/mod/{name}/{name}.gltf'))
    for k, v in g['include'].items(): jobs.append((v['url'], f'{cache}/mod/{name}/{k}'))
with ThreadPoolExecutor(8) as pool:
    list(pool.map(lambda t: texture(*t), TEXTURES.items())); list(pool.map(model, MODELS)); list(pool.map(lambda j: get(*j), jobs))
print(len(jobs), 'files')
