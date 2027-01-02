import * as T from 'three'
import { mergeVertices } from 'three/examples/jsm/utils/BufferGeometryUtils.js'
import { C, Spring, clamp01, damp, mix } from './layout'
import { clay, contact } from './shapes'
import { fur } from './fur'

export type Mood = 'happy' | 'squeezed' | 'wide' | 'asleep'

const ink = new T.MeshStandardMaterial({ color: C.ink, roughness: 0.12 })
const shine = new T.MeshBasicMaterial({ color: 0xffffff })
const tube = (pts: number[][], r: number) => new T.TubeGeometry(new T.CatmullRomCurve3(pts.map(p => new T.Vector3(p[0], p[1], p[2] ?? 0))), 24, r, 12)
const ball = new T.SphereGeometry(1, 36, 24)
const cap = new T.CapsuleGeometry(0.02, 0.085, 6, 14)
const smileGeo = tube([[-0.065, 0.014], [-0.035, -0.014], [0, -0.024], [0.035, -0.014], [0.065, 0.014]], 0.0145)
const closedGeo = tube([[-0.06, 0.01], [-0.03, -0.012], [0, -0.018], [0.03, -0.012], [0.06, 0.01]], 0.0145)
const dot = new T.SphereGeometry(0.0145, 14, 10)
const flatGeo = new T.CapsuleGeometry(0.0145, 0.05, 6, 12)

/** Buddy, soft and round. Its shape is worked out again whenever it grows or wobbles. */
export class Buddy extends T.Group {
  body: T.Mesh<T.BufferGeometry, T.MeshStandardMaterial>
  height: Spring
  target: number
  mood: Mood = 'happy'
  heat = 0
  pale = 0
  lean = new Spring(0, 120, 9)
  leanTo = 0
  look = new T.Vector2()
  private cube: Float32Array
  /** How long the fur is. */
  private pile: number
  private seen = new T.Vector2()
  private eyes: { open: T.Group; squint: T.Group; closed: T.Mesh; root: T.Group }[] = []
  private mouth = new T.Group(); private smile: T.Mesh; private flat: T.Mesh
  private blink = 2; private lid = 1; private wide = 1; private painted = ''

  constructor(public w: number, h: number, public d: number, grounded = true) {
    super()
    if (grounded) { const s = contact(w * 1.22, d * 1.5); s.position.y = 0.012; this.add(s) }
    this.height = new Spring(h); this.target = h
    const g = mergeVertices(new T.BoxGeometry(2, 2, 2, w > 5 ? 26 : 20, w > 5 ? 26 : 20, w > 5 ? 20 : 15).deleteAttribute('uv').deleteAttribute('normal'))
    this.cube = new Float32Array(g.attributes.position.array)
    g.setAttribute('normal', new T.BufferAttribute(new Float32Array(this.cube.length), 3))
    g.setAttribute('color', new T.BufferAttribute(new Float32Array(this.cube.length), 3))
    this.body = new T.Mesh(g, clay(0xffffff, 0.95, { vertexColors: true }))
    this.body.castShadow = this.body.receiveShadow = true
    this.body.frustumCulled = false
    this.add(this.body)
    // Where each point is at rest, for the fur.
    const rest = new Float32Array(this.cube.length), spot = new T.Vector3()
    for (let i = 0; i < rest.length; i += 3) { this.at(this.cube[i], this.cube[i + 1], this.cube[i + 2], h > 1 ? h : w * 0.7, spot); spot.toArray(rest, i) }
    this.pile = Math.max(0.05, w * 0.03)
    this.add(fur(g, rest, this.pile, w > 5 ? 18 : 12, 74 / Math.pow(w, 0.72)))
    for (const side of [-1, 1]) {
      const root = new T.Group(), open = new T.Group(), squint = new T.Group()
      const eye = new T.Mesh(ball, ink); eye.scale.set(0.065, 0.09, 0.03)
      const light = new T.Mesh(ball, shine); light.scale.set(0.022, 0.025, 0.012); light.position.set(0.02, 0.036, 0.024)
      open.add(eye, light)
      for (const up of [-1, 1]) { const c = new T.Mesh(cap, ink); c.rotation.z = side * up * 1.02; c.position.y = up * 0.026; squint.add(c) }
      const closed = new T.Mesh(closedGeo, ink)
      for (const x of [-1, 1]) { const e = new T.Mesh(dot, ink); e.position.set(x * 0.06, 0.01, 0); closed.add(e) }
      root.add(open, squint, closed); this.add(root)
      this.eyes.push({ open, squint, closed, root })
    }
    this.smile = new T.Mesh(smileGeo, ink); this.flat = new T.Mesh(flatGeo, ink); this.flat.rotation.z = Math.PI / 2
    for (const x of [-1, 1]) { const e = new T.Mesh(dot, ink); e.position.set(x * 0.065, 0.014, 0); this.smile.add(e) }
    this.mouth.add(this.smile, this.flat); this.add(this.mouth)
    this.update(0, 0)
  }

  /** A push from above. */
  poke(force = 1) { this.height.v -= force * 9; this.lean.v += (Math.random() - 0.5) * force * 2 }

  private at(px: number, py: number, pz: number, h: number, out: T.Vector3, nrm?: T.Vector3) {
    const hx = this.w / 2, hy = h / 2, hz = this.d / 2, most = Math.min(hx, hy, hz)
    const t = T.MathUtils.smoothstep(py, -0.7, 0.7)
    const r = Math.min(most * 0.98, mix(Math.min(this.w * 0.17, h * 0.3), Math.min(this.w * 0.27, h * 0.48), t))
    const qx = px * hx, qy = py * hy, qz = pz * hz
    const ix = T.MathUtils.clamp(qx, r - hx, hx - r), iy = T.MathUtils.clamp(qy, r - hy, hy - r), iz = T.MathUtils.clamp(qz, r - hz, hz - r)
    let nx = qx - ix, ny = qy - iy, nz = qz - iz
    const l = Math.hypot(nx, ny, nz) || 1; nx /= l; ny /= l; nz /= l
    const puff = (1 - px * px) * (1 - py * py), up = (py + 1) / 2
    const belly = 1 + 0.035 * Math.sin(up * Math.PI) * 1.2
    out.set((ix + nx * r) * belly + this.lean.x * up * up, iy + ny * r + hy, iz + nz * r + pz * puff * this.d * 0.05)
    nrm?.set(nx + px * 0.1 * (1 - Math.abs(px)), ny, nz).normalize()
  }

  update(dt: number, t: number) {
    const h = Math.max(0.3, this.height.step(this.target, dt))
    this.lean.step(this.leanTo, dt)
    const g = this.body.geometry, p = g.attributes.position as T.BufferAttribute, n = g.attributes.normal as T.BufferAttribute
    const a = new T.Vector3(), b = new T.Vector3(), c = this.cube
    for (let i = 0; i < p.count; i++) {
      this.at(c[i * 3], c[i * 3 + 1], c[i * 3 + 2], h, a, b)
      p.setXYZ(i, a.x, a.y, a.z); n.setXYZ(i, b.x, b.y, b.z)
    }
    p.needsUpdate = n.needsUpdate = true
    this.paint()
    this.face(dt, t, h)
  }

  private paint() {
    const key = this.heat.toFixed(2) + this.pale.toFixed(2)
    if (key === this.painted) return
    this.painted = key
    const col = this.body.geometry.attributes.color as T.BufferAttribute
    const white = new T.Color(0xefedea), low = new T.Color(C.bottom).lerp(new T.Color(0xc2150f), this.heat).lerp(white, this.pale), high = new T.Color(C.top).lerp(new T.Color(C.hot), this.heat).lerp(white, this.pale), c = new T.Color()
    const blush = new T.Color(0xe8553f)
    for (let i = 0; i < col.count; i++) {
      const x = this.cube[i * 3], y = this.cube[i * 3 + 1], z = this.cube[i * 3 + 2]
      c.copy(low).lerp(high, clamp01((y + 1) / 2))
      if (z > 0.99) c.lerp(blush, 0.55 * (1 - this.pale) * Math.exp(-(((Math.abs(x) - 0.56) / 0.15) ** 2 + ((y - 0.02) / 0.2) ** 2)))
      col.setXYZ(i, c.r, c.g, c.b)
    }
    col.needsUpdate = true
    this.body.material.emissive.set(C.hot); this.body.material.emissiveIntensity = this.heat * 0.18
  }

  private face(dt: number, t: number, h: number) {
    this.blink -= dt
    if (this.blink < 0) this.blink = 1.6 + Math.random() * 3.4
    const shut = this.mood !== 'wide' && this.blink < 0.13
    this.lid = damp(this.lid, shut ? 0.08 : 1, 38, dt)
    this.wide = damp(this.wide, this.mood === 'wide' ? 1.32 : 1, 9, dt)
    this.seen.x = damp(this.seen.x, this.look.x, 9, dt); this.seen.y = damp(this.seen.y, this.look.y, 9, dt)
    const s = Math.min(this.w, h * 1.5), squeezed = this.mood === 'squeezed', asleep = this.mood === 'asleep'
    const spot = new T.Vector3(), nrm = new T.Vector3(), front = new T.Vector3(0, 0, 1)
    // The face sits at 62% of the height, and lower when Buddy is tall, as in the icon.
    const mid = Math.max(0.62 * h, h - this.w * 0.36), gx = this.seen.x * 0.055 * s, gy = this.seen.y * 0.04 * s
    const place = (o: T.Object3D, x: number, y: number, size: number) => {
      this.at(T.MathUtils.clamp((x + gx) / (this.w / 2), -0.96, 0.96), T.MathUtils.clamp((y + gy) / h * 2 - 1, -0.96, 0.96), 1, h, spot, nrm)
      o.position.copy(spot).addScaledVector(nrm, this.pile * 0.75); o.quaternion.setFromUnitVectors(front, nrm); o.scale.setScalar(size)
    }
    this.eyes.forEach((e, i) => {
      place(e.root, (i ? 1 : -1) * 0.155 * s, mid, s)
      e.open.visible = !squeezed && !asleep; e.squint.visible = squeezed; e.closed.visible = asleep
      e.open.scale.set(this.wide, this.lid * this.wide, 1)
    })
    place(this.mouth, 0, mid - 0.145 * s, s * (asleep ? 0.7 : 1))
    this.smile.visible = this.mood === 'happy' || asleep; this.flat.visible = !this.smile.visible
    void t
  }
}
