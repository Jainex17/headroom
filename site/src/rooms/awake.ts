import * as T from 'three'
import { Buddy } from '../buddy'
import { C, type Layout, damp, mix } from '../layout'
import { clay, gloss, contact, mesh, paint, roundRect } from '../shapes'
import { Label } from '../label'
import { lampLight } from '../set'
import { sound } from '../sound'
import { type Ctx, FLOOR, Room } from './room'

/** Night. The cup keeps Buddy and the light on. */
export class Awake extends Room {
  buddy: Buddy
  on = true
  private cup = new T.Group()
  private bright: T.PointLight
  private bulb: T.MeshStandardMaterial
  private steam: T.Mesh[] = []
  private zs: Label[] = []
  private power = 1
  private wob = 0
  private label: Label

  constructor(l: Layout) {
    super(l, 5)
    const { W, H, D } = l, k = l.portrait ? 0.72 : 1.12
    // The window and the moon.
    const ww = l.portrait ? 2.9 : 4.4, wh = l.portrait ? 3.3 : 4.2, wx = l.portrait ? W / 2 - 2.1 : W / 2 - 3.7, wy = H - wh / 2 - (l.portrait ? 1 : 1.2), wz = -D / 2 + 0.06
    const sky = paint(ww * 100, wh * 100, 2.4, c => {
      const g = c.createLinearGradient(0, 0, 0, wh * 100); g.addColorStop(0, '#1b1c2b'); g.addColorStop(1, '#6b4a50'); c.fillStyle = g; c.fillRect(0, 0, ww * 100, wh * 100)
      for (let i = 0; i < 46; i++) { c.globalAlpha = 0.3 + (i * 37 % 60) / 100; c.fillStyle = '#fff3ea'; c.beginPath(); c.arc(i * 173.3 % (ww * 100), i * 97.7 % (wh * 82), 0.8 + i % 3 * 0.6, 0, 7); c.fill() }
    })
    const pane = new T.Mesh(plateGeo(ww, wh, 0.7), new T.MeshBasicMaterial({ map: sky })); pane.position.set(wx, wy, wz); this.add(pane)
    const moon = new T.Mesh(new T.SphereGeometry(l.portrait ? 0.5 : 0.72, 48, 32), new T.MeshStandardMaterial({ color: 0xfff1de, emissive: 0xffe2c0, emissiveIntensity: 0.75, roughness: 1 }))
    moon.position.set(wx + ww * 0.17, wy + wh * 0.17, wz + 0.1); moon.scale.z = 0.25; this.add(moon)
    // The cup, turned like on a wheel.
    const pts: [number, number][] = [[0, 0], [0.95, 0], [1.05, 0.08], [1.42, 1.2], [1.55, 2.2], [1.55, 2.34], [1.46, 2.34], [1.44, 2.2], [1.3, 1.2], [0.9, 0.25], [0, 0.25]]
    const cream = gloss(C.cream, 0.35)
    this.cup.add(mesh(new T.LatheGeometry(new T.SplineCurve(pts.map(p => new T.Vector2(...p))).getPoints(80), 90), cream))
    const ear = mesh(new T.TorusGeometry(0.62, 0.15, 18, 48, Math.PI * 1.15), cream, 1.38, 1.25, 0); ear.rotation.z = -Math.PI / 2 - 0.25; this.cup.add(ear)
    const coffee = mesh(new T.CircleGeometry(1.43, 60), new T.MeshStandardMaterial({ color: 0x2a140b, roughness: 0.2 }), 0, 2.05, 0); coffee.rotation.x = -Math.PI / 2; this.cup.add(coffee)
    const dish = new T.LatheGeometry([[0, 0], [1.3, 0], [2.15, 0.22], [2.2, 0.3], [1.3, 0.12], [0, 0.12]].map(p => new T.Vector2(p[0], p[1])), 90)
    this.cup.add(mesh(dish, clay(C.clay, 0.45), 0, -0.12, 0))
    const wisp = new T.MeshBasicMaterial({ color: 0xffe9da, transparent: true, opacity: 0.16, depthWrite: false })
    for (let i = 0; i < 3; i++) { const s = new T.Mesh(new T.PlaneGeometry(0.34, 2.6, 1, 24), wisp.clone()); s.material.side = T.DoubleSide; s.position.set((i - 1) * 0.62, 3.6, (i % 2) * 0.3); s.userData.base = s.geometry.attributes.position.array.slice(); this.steam.push(s); this.cup.add(s) }
    this.cup.position.set(l.portrait ? W / 2 - 1.75 : W * 0.13, FLOOR + 0.12, l.portrait ? 1.4 : 1.5); this.cup.scale.setScalar(k)
    this.cup.rotation.y = -0.35
    const under = contact(6, 5.4); under.position.y = -0.11; this.cup.add(under)
    this.add(this.cup)

    // The lamp itself is part of the set. Here is only its bulb and its light.
    const lx = l.portrait ? -W * 0.2 : -W * 0.32, ly = H - (l.portrait ? 3.75 : 3.2)
    this.bulb = new T.MeshStandardMaterial({ color: 0xffe3c4, emissive: 0xffc48c, emissiveIntensity: 2 })
    const b = new T.Mesh(new T.SphereGeometry(0.26, 24, 18), this.bulb); b.position.set(lx, ly + 0.25, 0.2); this.add(b)
    this.bright = new T.PointLight(0xffb27a, 100, 18, 1.5); this.bright.position.set(lx + 0.8, ly - 0.2, 2.6)
    this.lamp = this.bright

    this.buddy = new Buddy(l.portrait ? 3 : 4, l.portrait ? 2.4 : 3, l.portrait ? 2.2 : 2.8)
    this.buddy.position.set(lx, FLOOR, 0.1); this.add(this.buddy)
    for (let i = 0; i < 3; i++) { const z = new Label(i ? 'z' : 'Z', 0.8, clay(C.peach, 0.5), 'center'); this.zs.push(z); this.add(z) }
    this.label = new Label('2h', l.portrait ? 1.05 : 1.3, new T.MeshStandardMaterial({ color: C.peach, emissive: C.peach, emissiveIntensity: 0.5 }))
    this.label.position.set(l.portrait ? -W / 2 + 0.6 : lx + 2, H - (l.portrait ? 5.9 : 2.3), -D / 2 + 0.06); this.add(this.label)
  }

  update(c: Ctx) {
    this.power = damp(this.power, this.on ? 1 : 0, 9, c.dt)
    const p = this.power, b = this.buddy, h = this.l.portrait ? 2.4 : 3
    lampLight.value = p; this.bright.intensity = mix(0.5, 42, p); this.bulb.emissiveIntensity = mix(0.02, 2, p)
    b.mood = this.on ? 'wide' : 'asleep'
    b.target = this.on ? h * 1.08 : h * (0.82 + (c.calm ? 0 : 0.05 * Math.sin(c.t * 1.8)))
    b.leanTo = this.on || c.calm ? 0 : 0.25
    b.look.set(this.on ? c.pointer.x * 1.2 : 0, this.on ? c.pointer.y : -0.3)
    b.update(c.dt, c.t)
    const until = ['2h', 'until 5pm', 'while Slack'][Math.min(2, Math.floor(c.p * 3))]
    this.label.set(this.on ? until : 'asleep')
    this.wob = damp(this.wob, 0, 3, c.dt); this.cup.rotation.z = Math.sin(c.t * 16) * 0.09 * this.wob
    this.steam.forEach((s, i) => {
      const a = s.geometry.attributes.position, o = s.userData.base as Float32Array
      for (let j = 0; j < a.count; j++) { const y = o[j * 3 + 1] + 1.3, f = y / 2.6; a.setX(j, o[j * 3] * (1 - f * 0.5) * (0.3 + Math.sin(f * Math.PI)) + Math.sin(y * 2.1 - c.t * 1.9 + i * 2) * 0.26 * f) }
      a.needsUpdate = true; (s.material as T.MeshBasicMaterial).opacity = 0.2 * p
    })
    this.zs.forEach((z, i) => {
      const f = (c.t * 0.32 + i / 3) % 1, s = (1 - p) * Math.sin(f * Math.PI) * (0.7 + f * 0.7)
      z.position.set(b.position.x + 1 + f * 1.3 + Math.sin(f * 7) * 0.2, h + f * 2.6, 0.9); z.scale.setScalar(Math.max(0.0001, s)); z.rotation.z = Math.sin(f * 5) * 0.25; z.visible = s > 0.01
    })
  }
  hot(ray: T.Raycaster) { return ray.intersectObject(this.cup, true).length > 0 }
  press(ray: T.Raycaster) { if (!this.hot(ray)) return false; this.action(); return true }
  action() { this.on = !this.on; this.wob = 1; this.buddy.poke(this.on ? -1 : 0.5); sound.play('clink'); return this.on ? 'Your Mac stays awake' : 'Your Mac may sleep again' }
}

function plateGeo(w: number, h: number, r: number) {
  const g = new T.ShapeGeometry(roundRect(w, h, r) as T.Shape, 12), p = g.attributes.position, uv = g.attributes.uv
  for (let i = 0; i < p.count; i++) uv.setXY(i, p.getX(i) / w + 0.5, p.getY(i) / h + 0.5)
  return g
}
