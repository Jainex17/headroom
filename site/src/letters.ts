import * as T from 'three'
import { C } from './layout'
import { wood } from './shapes'

/**
 * A word as one solid that fills the gap between Buddy's head and the ceiling.
 * The bars of the letters keep their thickness and only the stems stretch, until there is no
 * room left and everything is squeezed.
 */
type P = [x: number, y: number, r?: number]
const DESIGN = 8

function rounded(points: P[], step = 0.12) {
  const out: T.Vector2[] = [], n = points.length
  const ends = points.map((p, i) => {
    const v = new T.Vector2(p[0], p[1]), a = new T.Vector2(...points[(i + n - 1) % n].slice(0, 2) as [number, number]), b = new T.Vector2(...points[(i + 1) % n].slice(0, 2) as [number, number])
    const r = Math.min(p[2] ?? 0, v.distanceTo(a) / 2, v.distanceTo(b) / 2)
    return { v, r, from: v.clone().add(a.sub(v).setLength(r)), to: v.clone().add(b.sub(v).setLength(r)) }
  })
  ends.forEach((e, i) => {
    if (e.r) {
      // A cubic that is close to a circle, or a little squarer, like the corners of macOS.
      const k = 0.6, c1 = e.from.clone().lerp(e.v, k), c2 = e.to.clone().lerp(e.v, k), m = Math.max(3, Math.ceil(e.r * 1.6 / step))
      const curve = new T.CubicBezierCurve(e.from, c1, c2, e.to)
      for (let j = 0; j <= m; j++) out.push(curve.getPoint(j / m))
    } else out.push(e.v.clone())
    const next = ends[(i + 1) % n].from, last = out[out.length - 1].clone(), d = last.distanceTo(next), m = Math.ceil(d / step)
    for (let j = 1; j < m; j++) out.push(last.clone().lerp(next, j / m))
  })
  return out.filter((p, i) => p.distanceTo(out[(i + 1) % out.length]) > 1e-4)
}

function glyphs(w: number, b: number) {
  const s = w * 0.31, H = DESIGN, m = H / 2, R = b * 0.98, r = w * 0.07, q = w * 0.1, lo = m - b / 2, hi = m + b / 2
  const counter = (y0: number, y1: number, big = q): P[] => [[s, y0, big], [s, y1, big], [w - s, y1, big], [w - s, y0, big]]
  const leg = w * 0.24, c = w / 2
  return {
    H: [[[0, 0, r], [s, 0, r], [s, lo, q], [w - s, lo, q], [w - s, 0, r], [w, 0, r], [w, H, r], [w - s, H, r], [w - s, hi, q], [s, hi, q], [s, H, r], [0, H, r]]],
    E: [[[0, 0, r], [w, 0, r], [w, b, r], [s, b, q], [s, lo, q], [w * 0.9, lo, r], [w * 0.9, hi, r], [s, hi, q], [s, H - b, q], [w, H - b, r], [w, H, r], [0, H, r]]],
    A: [[[0, 0, r], [s, 0, r], [s, lo, q], [w - s, lo, q], [w - s, 0, r], [w, 0, r], [w, H, R], [0, H, R]], counter(hi, H - b)],
    D: [[[0, 0, r], [w, 0, R], [w, H, R], [0, H, r]], counter(b, H - b)],
    R: [[[0, 0, r], [s, 0, r], [s, lo, q], [w - s, lo, q], [w - s, 0, r], [w, 0, r], [w, m - b * 0.42, b * 0.3], [w * 0.84, m, 0.02], [w, m + b * 0.42, b * 0.3], [w, H, R], [0, H, r]], counter(hi, H - b)],
    O: [[[0, 0, R], [w, 0, R], [w, H, R], [0, H, R]], counter(b, H - b)],
    M: [[[0, 0, r], [leg, 0, r], [leg, H - b, q], [c - leg / 2, H - b, q], [c - leg / 2, lo, r], [c + leg / 2, lo, r], [c + leg / 2, H - b, q], [w - leg, H - b, q], [w - leg, 0, r], [w, 0, r], [w, H, R], [0, H, R]]],
  } as Record<string, P[][]>
}

export class Headroom extends T.Mesh<T.BufferGeometry, T.MeshPhysicalMaterial> {
  u = { uTop: { value: 8 }, uFloor: { value: 0 }, uHead: { value: new T.Vector3(0, 2, 3) }, uBar: { value: 0.5 }, /** Half the width, and the radius of the upper and lower corners. */ uRoom: { value: new T.Vector3(8, 1.7, 1.7) } }
  /** Width of one letter with its gap. */
  cell: number

  constructor(text: string, width: number, depth: number) {
    const gap = width * 0.011, n = text.length, w = (width - gap * (n - 1)) / n, b = w * 0.33
    const set = glyphs(w, b), shapes: T.Shape[] = []
    ;[...text].forEach((c, i) => {
      const x = -width / 2 + i * (w + gap), move = (p: P): P => [p[0] + x, p[1], p[2]]
      const [outer, ...holes] = set[c]
      const shape = new T.Shape(rounded(outer.map(move)))
      shape.holes.push(...holes.map(h => new T.Path(rounded(h.map(move)))))
      shapes.push(shape)
    })
    const bevel = Math.min(0.09, w * 0.06)
    const g = new T.ExtrudeGeometry(shapes, { depth: depth - bevel * 2, curveSegments: 1, bevelEnabled: true, bevelSize: bevel, bevelOffset: -bevel, bevelThickness: bevel, bevelSegments: 4 })
    g.translate(0, 0, -depth / 2 + bevel)
    smoothSides(g)
    super(g, wood(C.cream, 0.55, 0.16))
    this.cell = w + gap
    this.u.uBar.value = b
    this.castShadow = this.receiveShadow = true
    this.frustumCulled = false
    const patch = (m: T.Material) => {
      m.onBeforeCompile = s => {
        Object.assign(s.uniforms, this.u)
        s.vertexShader = HEAD + s.vertexShader
          .replace('#include <beginnormal_vertex>', '#include <beginnormal_vertex>\n objectNormal = gapNormal(position, objectNormal);')
          .replace('#include <begin_vertex>', `vec3 transformed = gapPoint(position); vBack = smoothstep(${(-depth / 2).toFixed(2)}, ${(depth * 0.42).toFixed(2)}, position.z);`)
        // The sides get darker to the back.
        s.fragmentShader = 'varying float vBack;\n' + s.fragmentShader.replace('#include <color_fragment>', 'diffuseColor.rgb *= mix(0.42, 1.0, vBack);')
      }
      m.customProgramCacheKey = () => 'gap'
    }
    patch(this.material)
    this.customDepthMaterial = new T.MeshDepthMaterial({ depthPacking: T.RGBADepthPacking })
    patch(this.customDepthMaterial)
  }

  /** `h`, `w` and `r` are the top of the head, half its width and the radius of its corners. */
  fit(top: number, head: { h: number; w: number; r: number }) {
    this.u.uTop.value = top
    this.u.uHead.value.set(head.r, head.h, head.w)
  }
}

const HEAD = /* glsl */ `
varying float vBack; uniform float uTop, uFloor, uBar; uniform vec3 uHead, uRoom;
const float DESIGN = ${DESIGN.toFixed(1)};
// How far a round corner takes the edge away at x.
float corner(float x, float halfWidth, float r) {
  r = max(r, 0.001);
  float d = clamp((abs(x) - halfWidth + r) / r, 0.0, 0.995);
  return r * (1.0 - sqrt(1.0 - d * d));
}
float under(float x) {
  float low = uFloor + corner(x, uRoom.x, uRoom.z);
  return abs(x) < uHead.z ? max(low, uHead.y - corner(x, uHead.z, uHead.x)) : low;
}
float over(float x) { return uTop - corner(x, uRoom.x, uRoom.y); }
// x: the height inside the gap, y: how much the letter is stretched there.
vec2 zone(float y, float room) {
  float k = min(1.0, room / (uBar * 4.1)), bar = uBar * k;
  float stem = (room - bar * 3.0) * 0.5, was = (DESIGN - uBar * 3.0) * 0.5, s = stem / was;
  if (y < uBar) return vec2(y * k, k);
  y -= uBar; if (y < was) return vec2(bar + y * s, s);
  y -= was; if (y < uBar) return vec2(bar + stem + y * k, k);
  y -= uBar; if (y < was) return vec2(bar * 2.0 + stem + y * s, s);
  return vec2(bar * 2.0 + stem * 2.0 + (y - was) * k, k);
}
vec3 gapPoint(vec3 p) {
  float b = under(p.x), z = zone(p.y, over(p.x) - b).x;
  return vec3(p.x, b + z, p.z);
}
vec3 gapNormal(vec3 p, vec3 n) {
  float e = 0.03, here = gapPoint(p).y;
  float a = (gapPoint(p + vec3(e, 0.0, 0.0)).y - gapPoint(p - vec3(e, 0.0, 0.0)).y) / (2.0 * e);
  float s = max(zone(p.y, over(p.x) - under(p.x)).y, 0.02);
  return normalize(vec3(n.x - a * n.y / s, n.y / s, n.z));
}
`

/** ExtrudeGeometry has one normal per face. This blends them where the edge is soft. */
function smoothSides(g: T.BufferGeometry) {
  const p = g.attributes.position, n = g.attributes.normal, map = new Map<string, number[]>()
  for (let i = 0; i < p.count; i++) {
    const k = `${Math.round(p.getX(i) * 2000)},${Math.round(p.getY(i) * 2000)},${Math.round(p.getZ(i) * 2000)}`
    const list = map.get(k); if (list) list.push(i); else map.set(k, [i])
  }
  const old = new Float32Array(n.array), limit = Math.cos(0.75)
  for (const list of map.values()) for (const i of list) {
    // The flat front stays flat.
    if (Math.abs(old[i * 3 + 2]) > 0.999) continue
    let x = 0, y = 0, z = 0
    for (const j of list) {
      const a = j * 3, b = i * 3
      if (old[a] * old[b] + old[a + 1] * old[b + 1] + old[a + 2] * old[b + 2] > limit) { x += old[a]; y += old[a + 1]; z += old[a + 2] }
    }
    const l = Math.hypot(x, y, z) || 1
    n.setXYZ(i, x / l, y / l, z / l)
  }
}
