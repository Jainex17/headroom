"""Builds the rooms in Blender, works out how the light bounces in them, and saves one small model per room.
Usage: <python with bpy> build.py <cache folder> <output folder> [wide|tall] [room numbers, such as 0,3] [samples]

Everything is in the units of src/layout.ts: x to the right, y up, z to the viewer. The sun is not in the light that is
saved, only what it does after it hits something. The page adds the sun itself, because its shadows have to move.
"""
import math, os, sys
import bpy, bmesh
import numpy as np
from mathutils import Matrix, Vector

cache, out = sys.argv[1:3]
SHAPES = [sys.argv[3]] if len(sys.argv) > 3 and sys.argv[3] != 'both' else ['wide', 'tall']
ROOMS = [int(v) for v in sys.argv[4].split(',')] if len(sys.argv) > 4 else range(6)
SAMPLES = int(sys.argv[5]) if len(sys.argv) > 5 else 256
# The same numbers as in src/layout.ts.
LAYOUT = {'wide': dict(W=18.0, H=8.6, D=7.0, wall=0.7, slab=3.8, radius=1.5), 'tall': dict(W=7.5, H=11.0, D=6.0, wall=0.45, slab=6.5, radius=1.1)}
def V(x, y, z): return Vector((x, -z, y))

def clear():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene; s.render.engine = 'CYCLES'; s.cycles.samples = SAMPLES; s.cycles.use_denoising = False; s.cycles.max_bounces = 6; s.render.threads_mode = 'FIXED'; s.render.threads = 6

mats = {}
def material(name, color=(1, 1, 1), rough=0.8, metal=0.0, avg=None):
    """`name` tells the page which scan to use. `avg` is the mean color of the scan, for the light that bounces off it."""
    key = f'{name}|{color}|{rough}|{metal}'
    if key in mats: return mats[key]
    m = bpy.data.materials.new(name); m.use_nodes = True; b = m.node_tree.nodes['Principled BSDF']
    b.inputs['Base Color'].default_value = (*color, 1); b.inputs['Roughness'].default_value = rough; b.inputs['Metallic'].default_value = metal
    m['avg'] = avg or (1, 1, 1); mats[key] = m
    return m

def obj(name, bm, mat, bevel=0.0, segments=2, smooth=True):
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free(); o = bpy.data.objects.new(name, me); bpy.context.collection.objects.link(o); me.materials.append(mat)
    if bevel:
        b = o.modifiers.new('b', 'BEVEL'); b.width = bevel; b.segments = segments; b.limit_method = 'ANGLE'; b.angle_limit = math.radians(40); b.harden_normals = True
    if smooth:
        for p in me.polygons: p.use_smooth = True
    apply(o); return o
def apply(o):
    bpy.ops.object.select_all(action='DESELECT'); o.select_set(True); bpy.context.view_layer.objects.active = o
    for m in list(o.modifiers): bpy.ops.object.modifier_apply(modifier=m.name)

def box(name, x0, x1, y0, y1, z0, z1, mat, bevel=0.03, step=None):
    bm = bmesh.new(); bmesh.ops.create_cube(bm, size=1)
    for v in bm.verts: v.co = V(x0 + (v.co.x + .5) * (x1 - x0), y0 + (v.co.y + .5) * (y1 - y0), z0 + (v.co.z + .5) * (z1 - z0))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    o = obj(name, bm, mat, bevel)
    if step: cut(o, step)
    return o
def cut(o, step):
    """Adds points along long faces, so that the saved light has somewhere to live."""
    bm = bmesh.new(); bm.from_mesh(o.data); lo = [min(v.co[i] for v in bm.verts) for i in range(3)]; hi = [max(v.co[i] for v in bm.verts) for i in range(3)]
    for i in range(3):
        n = int((hi[i] - lo[i]) / step)
        for k in range(1, n + 1):
            at = [0, 0, 0]; at[i] = lo[i] + (hi[i] - lo[i]) * k / (n + 1); normal = [0, 0, 0]; normal[i] = 1
            bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=at, plane_no=normal)
    bm.to_mesh(o.data); bm.free()
def sheet(name, origin, u, v, mat, step=0.3, fine=0.0):
    """A flat wall. Points are closer together near its edges, where the light changes most."""
    def cuts(n):
        k = max(2, int(n / step)); t = np.linspace(0, 1, k + 1); return t + 0.11 * np.sin(2 * np.pi * t) * -1 * 0.8
    a, b = Vector(u), Vector(v); bm = bmesh.new(); S, T = cuts(a.length), cuts(b.length); o0 = Vector(origin)
    grid = [[bm.verts.new(V(*(o0 + a * s + b * t))) for s in S] for t in T]
    for j in range(len(T) - 1):
        for i in range(len(S) - 1): bm.faces.new((grid[j][i], grid[j][i + 1], grid[j + 1][i + 1], grid[j + 1][i]))
    return obj(name, bm, mat, smooth=False)

def rounded(w, h, r, x, y, n=10):
    pts = []
    for cx, cy, a in ((x + w - r, y + r, -90), (x + w - r, y + h - r, 0), (x + r, y + h - r, 90), (x + r, y + r, 180)):
        for k in range(n + 1):
            t = math.radians(a + 90 * k / n); pts.append((cx + r * math.cos(t), cy + r * math.sin(t)))
    return pts
def frame(name, outer, inner, z0, z1, mat, bevel):
    """A board with an opening."""
    cu = bpy.data.curves.new(name, 'CURVE'); cu.dimensions = '2D'; cu.fill_mode = 'BOTH'; cu.extrude = (z1 - z0) / 2
    for pts in (outer, inner):
        sp = cu.splines.new('POLY'); sp.points.add(len(pts) - 1); sp.use_cyclic_u = True
        for p, (x, y) in zip(sp.points, pts): p.co = (x, y, 0, 1)
    o = bpy.data.objects.new(name, cu); bpy.context.collection.objects.link(o); bpy.ops.object.select_all(action='DESELECT'); o.select_set(True); bpy.context.view_layer.objects.active = o; bpy.ops.object.convert(target='MESH')
    o.data.transform(Matrix(((1, 0, 0, 0), (0, 0, -1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))); o.data.transform(Matrix.Translation((0, -(z0 + z1) / 2, 0)))
    o.data.materials.clear(); o.data.materials.append(mat)
    bm = bmesh.new(); bm.from_mesh(o.data); bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4); bmesh.ops.recalc_face_normals(bm, faces=bm.faces); bm.to_mesh(o.data); bm.free()
    b = o.modifiers.new('b', 'BEVEL'); b.width = bevel; b.segments = 4; b.limit_method = 'ANGLE'; b.angle_limit = math.radians(50); b.harden_normals = True
    for p in o.data.polygons: p.use_smooth = True
    apply(o); return o
def tube(name, pts, r, mat, cyclic=False, sides=6):
    cu = bpy.data.curves.new(name, 'CURVE'); cu.dimensions = '3D'; cu.bevel_depth = r; cu.bevel_resolution = sides // 2; cu.use_fill_caps = True
    sp = cu.splines.new('POLY'); sp.points.add(len(pts) - 1); sp.use_cyclic_u = cyclic
    for p, q in zip(sp.points, pts): p.co = (*V(*q), 1)
    o = bpy.data.objects.new(name, cu); bpy.context.collection.objects.link(o); bpy.ops.object.select_all(action='DESELECT'); o.select_set(True); bpy.context.view_layer.objects.active = o; bpy.ops.object.convert(target='MESH'); o.data.materials.clear(); o.data.materials.append(mat)
    for p in o.data.polygons: p.use_smooth = True
    return o
def disc(name, x, y, z, r, h, mat, bevel=0.03, axis='y', n=48):
    bm = bmesh.new(); bmesh.ops.create_cone(bm, cap_ends=True, segments=n, radius1=r, radius2=r, depth=h)
    turn = Matrix() if axis == 'y' else Matrix.Rotation(math.pi / 2, 4, 'X') if axis == 'z' else Matrix.Rotation(math.pi / 2, 4, 'Y')
    bmesh.ops.transform(bm, matrix=Matrix.Translation(V(x, y, z)) @ turn, verts=bm.verts); return obj(name, bm, mat, bevel)

def screw(x, y, z, r, mat):
    bm = bmesh.new(); bmesh.ops.create_uvsphere(bm, u_segments=20, v_segments=10, radius=r)
    for v in bm.verts: v.co = V(x + v.co.x, y + v.co.z, z + v.co.y * -.55)
    o = obj('screw', bm, mat); a = math.radians(hash((round(x, 1), round(y, 1))) % 180); w = Vector((math.cos(a) * r * .8, math.sin(a) * r * .8, 0))
    box('slot', x - .008, x + .008, y - r * .8, y + r * .8, z + r * .5, z + r * .56, material('slot', (.05, .04, .03), .9), 0)
def prop(name, x, y, z, height=None, width=None, turn=0.0, tris=5000, tip=(0, 0), only=None, tint=(1, 1, 1)):
    """A scanned model from Poly Haven, made lighter and set on the floor at x, y, z."""
    before = set(bpy.data.objects); bpy.ops.import_scene.gltf(filepath=f'{cache}/mod/{name}/{name}.gltf'); new = [o for o in bpy.data.objects if o not in before]
    for o in new:
        for s in o.data.materials if o.type == 'MESH' else (): pass
    meshes = [o for o in new if o.type == 'MESH' and (not only or any(k in o.name for k in only))]
    for o in new:
        if o not in meshes and o.type == 'MESH': bpy.data.objects.remove(o)
    bpy.ops.object.select_all(action='DESELECT')
    for o in meshes:
        m = o.matrix_world.copy(); o.parent = None; o.matrix_world = m; o.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    if len(meshes) > 1: bpy.ops.object.join()
    o = bpy.context.view_layer.objects.active; bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    # Glass would need a second pass in every frame, so the pictures hang without it.
    flat = [k for k, m in enumerate(o.data.materials) if m and 'frame' in name and m.name.split('.')[0].split('_')[-1] in ('glass', 'artwork')]
    if flat:
        bm = bmesh.new(); bm.from_mesh(o.data); bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.material_index in flat], context='FACES'); bm.to_mesh(o.data); bm.free()
    count = sum(len(p.vertices) - 2 for p in o.data.polygons)
    if count > tris:
        d = o.modifiers.new('d', 'DECIMATE'); d.ratio = tris / count; apply(o)
    co = np.array([v.co for v in o.data.vertices]); lo, hi = co.min(0), co.max(0); k = height / (hi[2] - lo[2]) if height else width / (hi[0] - lo[0])
    o.data.transform(Matrix.Translation((-(lo[0] + hi[0]) / 2, -(lo[1] + hi[1]) / 2, -lo[2]))); o.data.transform(Matrix.Scale(k, 4)); o.data.transform(Matrix.Rotation(turn, 4, 'Z') @ Matrix.Rotation(tip[0], 4, 'X') @ Matrix.Rotation(tip[1], 4, 'Y')); o.data.transform(Matrix.Translation(V(x, y, z)))
    for i, m in enumerate(o.data.materials):
        kind = next((k for k in ('glass', 'bulb', 'dirt', 'leaves') if m and k in m.name.lower()), '')
        n = bpy.data.materials.new(f'prop:{name}:{m.name if m else i}'); n.use_nodes = True; b = n.node_tree.nodes['Principled BSDF']; b.inputs['Base Color'].default_value = (*(.45 * t for t in tint), 1); n['avg'] = (1, 1, 1); n['tint'] = tint; void = kind
        o.data.materials[i] = n
    o.name = name; o['prop'] = True
    print('  ', name, 'size', [round(float(v) * k, 2) for v in (hi - lo)], 'tris', sum(len(p.vertices) - 2 for p in o.data.polygons), [m.name for m in o.data.materials])
    return o

def area(x, y, z, size, power, color, aim):
    l = bpy.data.lights.new('a', 'AREA'); l.shape = 'RECTANGLE'; l.size, l.size_y = size; l.energy = power; l.color = color; o = bpy.data.objects.new('a', l); bpy.context.collection.objects.link(o); o.location = V(x, y, z)
    o.rotation_euler = (V(*aim) - o.location).to_track_quat('-Z', 'Y').to_euler(); return o
def lamp(x, y, z, power, color, size=0.3):
    l = bpy.data.lights.new('p', 'POINT'); l.energy = power; l.color = color; l.shadow_soft_size = size; o = bpy.data.objects.new('p', l); bpy.context.collection.objects.link(o); o.location = V(x, y, z); return o

# ---------------------------------------------------------------- the rooms
AVG = {'walnut': (.16, .1, .07), 'parquet': (.22, .13, .07), 'laminate': (.33, .24, .16), 'concrete': (.14, .13, .12), 'plaster': (.34, .27, .2), 'clay': (.2, .12, .06), 'brick': (.5, .45, .42), 'planks': (.06, .05, .04), 'oak': (.3, .18, .09), 'wool': (.2, .2, .2)}
def mat(scan, color=(1, 1, 1), rough=.8, metal=0.0): return material(scan, color, rough, metal, None if ':' in scan else AVG.get(scan))

def shell(i, L):
    W, H, D, wall, slab, R = (L[k] for k in ('W', 'H', 'D', 'wall', 'slab', 'radius')); roof = wall if i == 0 else 0
    wood = mat('walnut', (.1, .07, .055), .5); brass = mat('brass', (.83, .55, .27), .28, 1.0)
    X = W / 2 + wall; top = H + roof
    outer = [(-X, -slab), (X, -slab)] + ([(X - R * 1.25 + R * 1.25 * math.cos(math.radians(a)), top - R * 1.25 + R * 1.25 * math.sin(math.radians(a))) for a in range(0, 181, 9) if a <= 90] + [(-X + R * 1.25 + R * 1.25 * math.cos(math.radians(a)), top - R * 1.25 + R * 1.25 * math.sin(math.radians(a))) for a in range(90, 181, 9)] if i == 0 else [(X, top), (-X, top)])
    f = frame('front', outer, rounded(W, H, R, -W / 2, 0), D / 2 - .55, D / 2, wood, .11); cut(f, 1.6)
    # A thin line of brass in the edge of the opening, and one around the text.
    tube('ring', [(x, y, D / 2 - .005) for x, y in rounded(W + .44, H + .44, R + .22, -W / 2 - .22, -.22, 12)], .04, brass, True)
    for s in (-1, 1): box('side', s * X - (wall - .34 if s > 0 else 0), s * X + (0 if s > 0 else wall - .34), -slab + .02, top - (R * 1.9 if i == 0 else .02), -D / 2 - .4, D / 2 - .5, wood, .05)
    box('back', -X, X, -slab + .02, top - (R * 1.9 if i == 0 else .02), -D / 2 - .7, -D / 2 - .4, wood, .05)
    for sx in (-1, 1):
        for y in (-slab + .42, -.5): screw(sx * (X - .36), y, D / 2, .085, brass)

def interior(i, L, floor, wall, side=None, base=(.82, .76, .7), wainscot=None, ceiling=(.7, .66, .62)):
    W, H, D = L['W'], L['H'], L['D']; # The top room has round corners outside, so its walls stay close to the opening.
    x = W / 2 + (.3 if i else .06); h = H + (.3 if i else .06); z0, z1 = -D / 2, D / 2 - .5; paint = mat('oak:paint', base or (1, 1, 1), .55)
    sheet('floor', (-x, .06, D / 2 - .1), (2 * x, 0, 0), (0, 0, z0 - D / 2 + .1), floor); sheet('wall', (-x, 0, z0), (2 * x, 0, 0), (0, h, 0), wall)
    sheet('left', (-x, 0, z1), (0, 0, z0 - z1), (0, h, 0), side or wall); sheet('right', (x, 0, z0), (0, 0, z1 - z0), (0, h, 0), side or wall)
    sheet('ceiling', (-x, h, z0), (2 * x, 0, 0), (0, 0, z1 - z0), mat('plaster', ceiling, .9), .5)
    if base:
        for a, (x0, x1, za, zb) in enumerate(((-x, x, z0, z0 + .13), (-x, -x + .13, z0, z1), (x - .13, x, z0, z1))): box('skirting', x0, x1, .05, .62, za, zb, paint, .05, 1.0); box('shoe', x0 - 0, x1, .05, .17, za + (0 if a else .1), zb + (.1 if a == 0 else 0), paint, .04, 1.0) if a == 0 else None
    if wainscot:
        top, colour = wainscot; p = mat('oak:paint', colour, .55); n = max(3, round(2 * x / 2.3)); w = 2 * x / n
        sheet('panel', (-x, 0, z0 + .05), (2 * x, 0, 0), (0, top, 0), p, .3); box('rail', -x, x, top - .05, top + .13, z0, z0 + .26, p, .05, 1.0)
        for k in range(n):
            a, b = -x + k * w + .28, -x + (k + 1) * w - .28
            for (x0, x1, y0, y1) in ((a, b, .9, 1.02), (a, b, top - .42, top - .3), (a, a + .12, .9, top - .3), (b - .12, b, .9, top - .3)): box('bead', x0, x1, y0, y1, z0 + .04, z0 + .13, p, .035, 1.2)
        for s in (-1, 1): box('siderail', s * x - (.26 if s > 0 else 0), s * x + (0 if s > 0 else .26), top - .05, top + .13, z0, z1, p, .05, 1.0); sheet('sidepanel', (s * (x - .05), 0, z1 if s < 0 else z0), (0, 0, (z0 - z1) if s < 0 else (z1 - z0)), (0, top, 0), p, .4)
def crown(L, color, more=.3):
    x = L['W'] / 2 + more; y = L['H'] + more; z0 = -L['D'] / 2; p = mat('oak:paint', color, .55); box('crown', -x, x, y - .5, y, z0, z0 + .16, p, .06, 1.0); box('crown2', -x, x, y - .24, y, z0, z0 + .34, p, .08, 1.0)
def rug(x, z, rx, rz, color, round_=True):
    n = 64; bm = bmesh.new(); top = bm.verts.new(V(x, .15, z)); rings = []
    for f, y in ((.35, .15), (.7, .15), (.93, .15), (.985, .135), (1, .08)):
        rings.append([bm.verts.new(V(x + math.cos(t) * rx * f, y, z - math.sin(t) * rz * f)) for t in np.linspace(0, 2 * math.pi, n, False)])
    for k in range(n): bm.faces.new((top, rings[0][k], rings[0][(k + 1) % n]))
    for a, b in zip(rings, rings[1:]):
        for k in range(n): bm.faces.new((a[k], b[k], b[(k + 1) % n], a[(k + 1) % n]))
    return obj('rug', bm, mat('wool', color, 1.0))

def room(i, shape):
    L = LAYOUT[shape]; W, H, D = L['W'], L['H'], L['D']; wide = shape == 'wide'; z0 = -D / 2; lights = []
    shell(i, L); steel = mat('metal', (.24, .23, .225), .42, .85); brass = mat('brass', (.83, .55, .27), .28, 1.0)
    # The rooms stay plain on purpose: one soft color per room, so that Buddy and the things it plays with stand out.
    def plain(wall, floor, scan='laminate', base=None): interior(i, L, mat(scan, floor, .7), mat('plaster', wall, .95), base=base or tuple(c * .27 for c in wall), ceiling=tuple(c * .3 for c in wall))
    if i == 0: plain((.5, .36, .29), (.62, .5, .43))
    if i == 1: plain((1.5, 1.38, 1.26), (.8, .7, .62))
    if i == 2: plain((.95, .42, .27), (1.15, .6, .42), 'concrete')
    if i == 3: plain((1.5, 1.3, 1.14), (.8, .68, .58))
    if i == 4: plain((.92, .88, .82), (1.0, .93, .86), 'concrete')
    if i == 5:
        plain((.42, .3, .38), (.62, .46, .5)); lx = -W * (.32 if wide else .2)
        prop('modern_ceiling_lamp_01', lx, H - (2.9 if wide else 3.4), .2, height=3.2 if wide else 3.7, tris=4000)
        ww, wh = (4.4, 4.2) if wide else (2.9, 3.3); wx = W / 2 - (3.7 if wide else 2.1); wy = H - wh / 2 - (1.2 if wide else 1.0); white = mat('oak:paint', (.62, .52, .5), .5)
        for a, b, c, d in ((wx - ww / 2 - .3, wx - ww / 2 + .02, wy - wh / 2 - .3, wy + wh / 2 + .3), (wx + ww / 2 - .02, wx + ww / 2 + .3, wy - wh / 2 - .3, wy + wh / 2 + .3), (wx - ww / 2, wx + ww / 2, wy + wh / 2 - .02, wy + wh / 2 + .3), (wx - ww / 2, wx + ww / 2, wy - wh / 2 - .3, wy - wh / 2 + .02)): box('window', a, b, c, d, z0, z0 + .32, white, .05)
        box('sill', wx - ww / 2 - .5, wx + ww / 2 + .5, wy - wh / 2 - .42, wy - wh / 2 - .26, z0, z0 + .62, white, .05); box('bar', wx - .07, wx + .07, wy - wh / 2, wy + wh / 2, z0 + .08, z0 + .22, white, .03); box('bar', wx - ww / 2, wx + ww / 2, wy - .07, wy + .07, z0 + .08, z0 + .22, white, .03)
    return L

def light(i, L):
    """Returns the sets of light to save. Only the night room has two: the moon, and the lamp."""
    W, H, D = L['W'], L['H'], L['D']; w = bpy.data.worlds.new('w'); bpy.context.scene.world = w; w.use_nodes = True; bg = w.node_tree.nodes['Background']
    s = bpy.data.lights.new('sun', 'SUN'); s.angle = .1; s.color = (1, .87, .76); sun = bpy.data.objects.new('sun', s); bpy.context.collection.objects.link(sun); sun.rotation_euler = (-V(-17, 10, 37)).to_track_quat('-Z', 'Y').to_euler()
    if i < 5:
        bg.inputs[0].default_value = (1, .86, .76, 1); bg.inputs[1].default_value = .75; s.energy = 3.0
        soft = area(-W * .15, H * 1.15, D / 2 + 9, (W * 1.1, 7), 2300 if W > 10 else 1500, (1, .92, .85), (0, H * .4, -1))
        return [('light', [soft, sun], sun, .75)]
    bg.inputs[0].default_value = (.45, .5, .85, 1); s.energy = 0
    wide = W > 10; wx = W / 2 - (3.7 if wide else 2.1); wy = H - (4.2 if wide else 3.3) / 2 - 1.1; moon = area(wx, wy, -D / 2 + .5, (3.6 if wide else 2.4, 3.4), 60, (.55, .65, 1), (wx - 3, 0, 2)); front = area(0, H, D / 2 + 9, (W, 6), 120, (.6, .62, 1), (0, H * .4, -1))
    bulb = lamp(-W * (.32 if wide else .2), H - (3.15 if wide else 3.7), .2, 260 if wide else 200, (1, .62, .34), .35)
    return [('light', [moon, front], None, .1), ('lamp', [bulb], None, 0)]

def unwrap(o):
    """Boards and walls get their pattern from their place in the room, so it has the same size everywhere."""
    me = o.data; uv = me.uv_layers.new(name='UVMap') if not me.uv_layers else me.uv_layers[0]; scan = me.materials[0].name.split('.')[0].split(':')[0]
    size = {'walnut': 9, 'parquet': 6.5, 'laminate': 7, 'concrete': 9, 'plaster': 7, 'brick': 7.5, 'planks': 7, 'oak': 5, 'wool': 2.2}.get(scan, 5)
    for p in me.polygons:
        n = p.normal; a = max(range(3), key=lambda k: abs(n[k]))
        for l in p.loop_indices:
            c = me.vertices[me.loops[l].vertex_index].co; u, v = ((-c.y, c.z), (c.x, c.z), (c.x, -c.y))[a]
            # The grain of the painted boards runs along them, and that of the floor from left to right.
            uv.data[l].uv = (v / size, u / size) if scan == 'oak' and o.dimensions.z < o.dimensions.x else (u / size, v / size)

def bake(objects, sets):
    scene = bpy.context.scene; everything = [l for _, ls, _, _ in sets for l in ls]; bg = scene.world.node_tree.nodes['Background']
    shared = {m.name: m for o in objects for m in o.data.materials}.values()
    for m in shared:
        b = m.node_tree.nodes['Principled BSDF']; c = b.inputs['Base Color'].default_value; m['page'] = list(c)[:3]; a = m['avg']; m['metal'] = b.inputs['Metallic'].default_value
        b.inputs['Base Color'].default_value = (*(min(.85, c[k] * a[k]) for k in range(3)), 1); b.inputs['Metallic'].default_value = 0
    result = {}
    for name, ls, sun, world in sets:
        for o in objects:
            if name in o.data.color_attributes: o.data.color_attributes.remove(o.data.color_attributes[name])
        total = {o.name: 0 for o in objects}
        # The first round leaves out the sun. The second one has only what the sun does after its first hit.
        for lit, passes in (([l for l in ls if l is not sun], {'DIRECT', 'INDIRECT'}),) + ((([sun], {'INDIRECT'}),) if sun else ()):
            for l in everything: l.hide_render = l not in lit
            bg.inputs[1].default_value = world if 'DIRECT' in passes else 0
            for o in objects:
                if 'bake' in o.data.color_attributes: o.data.color_attributes.remove(o.data.color_attributes['bake'])
                o.data.color_attributes.active_color = o.data.color_attributes.new('bake', 'FLOAT_COLOR', 'POINT')
            bpy.ops.object.select_all(action='DESELECT')
            for o in objects: o.select_set(True)
            bpy.context.view_layer.objects.active = objects[0]
            bpy.ops.object.bake(type='DIFFUSE', pass_filter=passes, target='VERTEX_COLORS')
            for o in objects:
                d = np.zeros(len(o.data.vertices) * 4, np.float32); o.data.color_attributes['bake'].data.foreach_get('color', d); total[o.name] = total[o.name] + d.reshape(-1, 4)[:, :3]
        # The front is seen from close by and has few points, so its light becomes one smooth slope.
        for o in objects:
            if o.name.startswith('front'):
                n = np.array([v.normal for v in o.data.vertices]); co = np.array([v.co for v in o.data.vertices]); flat = n[:, 1] < -.9; A = np.c_[np.ones(len(co)), co[:, 0], co[:, 2]]
                for k in range(3):
                    y = total[o.name][:, k]; keep = flat & (y > np.median(y[flat]) * .7); fit, *_ = np.linalg.lstsq(A[keep], y[keep], rcond=None); y[flat] = (A @ fit)[flat]
        # Where two boards meet, a corner point can lie inside the other one and gets no light. It takes the light of its neighbors.
        for o in objects:
            if o.name.split('.')[0] in ('skirting', 'shoe', 'window', 'sill', 'bar'):
                E = np.array([e.vertices for e in o.data.edges]); L_ = total[o.name]
                for _ in range(6):
                    y = L_.sum(1); best = np.zeros(len(y)); np.maximum.at(best, E[:, 0], y[E[:, 1]]); np.maximum.at(best, E[:, 1], y[E[:, 0]]); dark = y < best * .55
                    if not dark.any(): break
                    new, n = np.zeros_like(L_), np.zeros(len(y))
                    for i, j in ((0, 1), (1, 0)): ok = ~dark[E[:, j]]; np.add.at(new, E[ok, i], L_[E[ok, j]]); np.add.at(n, E[ok, i], 1)
                    fix = dark & (n > 0); L_[fix] = new[fix] / n[fix, None]
        result[name] = total
    for o in objects:
        o.data.color_attributes.remove(o.data.color_attributes['bake'])
        for name in result:
            # Half of the real value, because the file holds nothing above 1.
            a = o.data.color_attributes.new(name, 'FLOAT_COLOR', 'POINT'); v = np.clip(result[name][o.name] * .5, 0, 1); a.data.foreach_set('color', np.concatenate([v, np.ones((len(v), 1))], 1).astype(np.float32).ravel())
        o.data.color_attributes.active_color = o.data.color_attributes[next(iter(result))]; o.data.color_attributes.render_color_index = 0
    for m in shared: b = m.node_tree.nodes['Principled BSDF']; b.inputs['Base Color'].default_value = (*(c / 2.5 for c in m['page']), 1); b.inputs['Metallic'].default_value = m['metal']
    for name in result: v = np.concatenate([x for x in result[name].values()]); print('   light', name, 'mean', v.mean(0).round(3), 'most', v.max(0).round(2))

os.makedirs(out, exist_ok=True)
for shape in SHAPES:
    for i in ROOMS:
        print(f'{shape} room {i}'); clear(); mats.clear(); L = room(i, shape); objects = [o for o in bpy.data.objects if o.type == 'MESH']
        for o in objects:
            if 'prop' not in o: unwrap(o)
        bake(objects, light(i, L))
        # One object per material, so that the page has little to draw.
        groups = {}
        for o in objects: groups.setdefault(o.data.materials[0].name if len(o.data.materials) == 1 else o.name, []).append(o)
        for g in groups.values():
            if len(g) > 1:
                bpy.ops.object.select_all(action='DESELECT')
                for o in g: o.select_set(True)
                bpy.context.view_layer.objects.active = g[0]; bpy.ops.object.join()
        bpy.ops.object.select_all(action='DESELECT')
        for o in bpy.data.objects:
            if o.type == 'MESH': o.select_set(True)
        bpy.ops.export_scene.gltf(filepath=f'{out}/{shape}-{i}.glb', export_format='GLB', use_selection=True, export_yup=True, export_apply=True, export_all_vertex_colors=True, export_vertex_color='ACTIVE', export_materials='EXPORT', export_image_format='NONE', export_animations=False)
        print('   saved', os.path.getsize(f'{out}/{shape}-{i}.glb') // 1024, 'KB')
