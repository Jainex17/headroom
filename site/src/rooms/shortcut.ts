import * as T from 'three'
import { Buddy } from '../buddy'
import { C, type Layout, Spring, mix } from '../layout'
import { contact, gloss, mesh, metal, paint, plate, roundRect } from '../shapes'
import { sound } from '../sound'
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js'
import { type Ctx, FLOOR, Room } from './room'

// Where the window is in each picture, without the desktop around it.
const SHOTS: { file: string; size: [number, number]; crop: [number, number, number, number] }[] = [
  { file: 'apps', size: [1200, 920], crop: [41, 41, 1118, 838] },
  { file: 'clipboard', size: [1520, 1000], crop: [41, 41, 1438, 918] },
  { file: 'emoji', size: [920, 960], crop: [41, 41, 838, 878] },
]

/** Two keys on the floor. Buddy lands on them and the windows of the app swing up behind. */
export class Shortcut extends Room {
  buddy: Buddy
  private keys: { g: T.Group; y: Spring }[] = []
  private panels: { hinge: T.Group; a: Spring; delay: number }[] = []
  private open = false
  private since = 0
  private jump = 9
  private done = false
  private down = true
  private keyH: number

  constructor(l: Layout) {
    super(l, 1)
    const { W, H, D } = l, h = this.keyH = l.portrait ? 0.95 : 1.25, z = D / 2 - (l.portrait ? 1.35 : 1.75)
    const small = l.portrait ? 1.55 : 2.3, wide = l.portrait ? 4.1 : 7.2, gap = 0.22, left = -(small + gap + wide) / 2
    this.keys.push(this.key('⌥', 'option', small, h, left + small / 2, z), this.key('', 'space', wide, h, left + small + gap + wide / 2, z))

    const place = l.portrait
      ? [{ x: 0.1, y: 5.3, w: 5.9, r: 0, z: -0.3 }, { x: -0.5, y: 1.7, w: 5.3, r: 0.06, z: 0.15 }, { x: 1.75, y: 3.2, w: 3.1, r: -0.12, z: 0.75 }]
      : [{ x: 0, y: 2.35, w: Math.min(7.6, W * 0.41), r: 0, z: -2.3 }, { x: -W * 0.325, y: 1, w: Math.min(6.4, W * 0.35), r: 0.5, z: -0.6 }, { x: W * 0.345, y: 1, w: Math.min(4.5, W * 0.245), r: -0.5, z: -0.6 }]
    const loader = new T.TextureLoader()
    SHOTS.forEach((s, i) => {
      const o = place[i], w = o.w, hh = w * s.crop[3] / s.crop[2], r = w * 42 / s.crop[2]
      const map = loader.load(`${import.meta.env.BASE_URL}shots/${s.file}.webp`); map.colorSpace = T.SRGBColorSpace; map.anisotropy = 16
      const hinge = new T.Group(); hinge.position.set(o.x, o.y, o.z); hinge.rotation.y = o.r
      const body = new T.ExtrudeGeometry(roundRect(w + 0.1, hh + 0.1, r + 0.05) as T.Shape, { depth: 0.16, curveSegments: 14, bevelSize: 0.03, bevelThickness: 0.03, bevelSegments: 3 })
      const slab = mesh(body, metal(0x6d6662, 0.35), 0, hh / 2, -0.2)
      const face = new T.Mesh(plate(w, hh, r, s.size, s.crop), new T.MeshStandardMaterial({ map, emissiveMap: map, emissive: 0xffffff, emissiveIntensity: 0.55, roughness: 0.45 }))
      face.position.set(0, hh / 2, 0); face.receiveShadow = true
      hinge.add(slab, face)
      this.add(hinge)
      this.panels.push({ hinge, a: new Spring(1, 90, 11), delay: i * 0.1 })
    })
    this.buddy = new Buddy(l.portrait ? 1.8 : 2.3, l.portrait ? 1.4 : 1.8, l.portrait ? 1.35 : 1.7, false)
    this.add(this.buddy)
    void H
  }

  private key(big: string, name: string, w: number, h: number, x: number, z: number) {
    const d = this.l.portrait ? 1.7 : 2.3, g = new T.Group(); g.position.set(x, FLOOR, z)
    const geo: T.BufferGeometry = new RoundedBoxGeometry(w, h, d, 14, 0.24), p = geo.attributes.position
    // Keys get narrower to the top.
    for (let i = 0; i < p.count; i++) { const t = (p.getY(i) / h + 0.5) * 0.17; // The top of a key is hollow for the finger, and the long one is round instead.
      if (p.getY(i) > h * 0.49) { const e = Math.max(0, 1 - (p.getX(i) / (w / 2 - 0.25)) ** 2) * Math.max(0, 1 - (p.getZ(i) / (d / 2 - 0.25)) ** 2); p.setY(i, p.getY(i) - (big ? 0.13 : -0.05) * e) }
      p.setX(i, p.getX(i) - Math.sign(p.getX(i)) * t * 1); p.setZ(i, p.getZ(i) - Math.sign(p.getZ(i)) * t) }
    geo.computeVertexNormals()
    g.add(mesh(geo, gloss(C.cream, 0.45), 0, h / 2, 0))
    const ink = '#3b3735'
    const front = new T.Mesh(new T.PlaneGeometry(w * 0.9, h * 0.8), new T.MeshStandardMaterial({ transparent: true, roughness: 0.6, map: paint(w * 0.9 * 100, h * 80, 3, c => {
      c.fillStyle = ink; c.textBaseline = 'middle'
// The word and the sign stand in the middle together, and get smaller until they fit inside the sloped face.
      const word = (k: number) => `600 ${h * 32 * k}px "Rubik Variable"`, sign = (k: number) => `600 ${h * 36 * k}px system-ui`, full = w * 90
      const wide = (k: number) => { c.font = word(k); const a = c.measureText(name).width; if (!big) return [a, 0]; c.font = sign(k); return [a, c.measureText(big).width] }
      let k = 1; const gap = () => big ? h * 13 * k : 0, all = () => { const [a, b] = wide(k); return a + b + gap() }; while (all() > full * 0.74) k *= 0.97
      const [a] = wide(k), x = (full - all()) / 2; c.textAlign = 'left'; c.font = word(k); c.fillText(name, x, h * 40); if (big) { c.font = sign(k); c.fillText(big, x + a + gap(), h * 40) }
    }) }))
    front.position.set(0, h * 0.5, d / 2 - 0.075); front.rotation.x = -0.14
    const under = contact(w * 1.25, d * 1.5); under.position.set(x, FLOOR + 0.012, z); this.add(under)
    g.add(front); this.add(g)
    return { g, y: new Spring(0, 420, 20) }
  }

  toggle(on = !this.open) { if (on === this.open) return; this.open = on; this.since = 0; this.jump = 0; this.down = false }

  update(c: Ctx) {
    if (c.near > 0.9 && !this.done) { this.done = true; this.toggle(true) }
    if (c.near < 0.02) { this.done = false; this.open = false }
    this.since += c.dt; this.jump += c.dt
    const air = 0.55, f = Math.min(1, this.jump / air), up = this.jump < air ? 4 * f * (1 - f) * (this.l.portrait ? 1.1 : 1.9) : 0
    const down = this.jump > air && this.jump < air + 0.22
    if (down && !this.down) { this.down = true; sound.play('key'); sound.play('whoosh') }
    const space = this.keys[1], opt = this.keys[0]
    space.g.position.y = FLOOR + space.y.step(down ? -this.keyH * 0.42 : -0.04, c.dt)
    opt.g.position.y = FLOOR + opt.y.step(this.jump > air - 0.15 && down || (this.jump > air - 0.15 && this.jump < air + 0.3) ? -this.keyH * 0.4 : 0, c.dt)
    const b = this.buddy, base = this.l.portrait ? 1.35 : 1.8
    b.position.set(space.g.position.x + (this.l.portrait ? 0.9 : 1.7), space.g.position.y + this.keyH - 0.02 + up, space.g.position.z)
    b.target = this.jump < air ? mix(base * 1.25, base, f) : down ? base * 0.62 : base
    b.mood = this.jump < air + 0.25 ? 'wide' : 'happy'
    b.look.set(this.jump < 2 ? -0.8 : c.pointer.x, this.jump < 2 ? 0.9 : c.pointer.y * 0.7)
    b.leanTo = c.calm ? 0 : Math.sin(c.t * 1.4) * 0.05
    b.update(c.dt, c.t)
    const rise = this.since - air
    for (const p of this.panels) {
      const on = this.open ? rise > p.delay : rise < p.delay && this.since < 1 && this.jump < 1
      p.a.step(on ? 0 : 1, c.dt)
      p.hinge.rotation.x = -p.a.x * 1.62
      const s = Math.max(0.001, 1 - p.a.x * 0.45); p.hinge.scale.set(s, s, s)
      p.hinge.visible = p.a.x < 0.97
      if (!c.calm) p.hinge.rotation.z = Math.sin(c.t * 0.8 + p.delay * 20) * 0.006
    }
  }

  hot(ray: T.Raycaster) { return ray.intersectObjects([this.buddy.body, ...this.keys.map(k => k.g)], true).length > 0 }
  press(ray: T.Raycaster) { if (!this.hot(ray)) return false; this.toggle(); return true }
  action() { this.toggle(); return this.open ? 'The windows are open' : 'The windows are closed' }
}
