import * as T from 'three'
import { Buddy } from '../buddy'
import { C, type Layout, clamp01, damp, mix } from '../layout'
import { box, contact, gloss, mesh, metal, wood } from '../shapes'
import { Label } from '../label'
import { sound } from '../sound'
import { type Ctx, FLOOR, Room } from './room'

/** A running wheel. The faster the page scrolls, the harder Buddy works and the hotter it gets. */
export class Cpu extends Room {
  buddy: Buddy
  private wheel = new T.Group()
  private load = 0.3
  private phase = 0
  private label: Label
  private glow: T.PointLight
  private steam: T.InstancedMesh
  private puffs: { p: T.Vector3; life: number; s: number }[] = []
  private due = 0
  private r: number
  private boost = 0

  constructor(l: Layout) {
    super(l, 2)
    const r = this.r = l.portrait ? Math.min(l.W / 2 - 0.45, 3) : 3.55, x = l.portrait ? 0 : -l.W * 0.17, y = FLOOR + r + 0.45
    const dark = metal(0x3a3634, 0.45), cream = gloss(0xe9dfd4, 0.4), oak = wood(0xffffff, 0.55, 1, true), steel = metal(0xb9b2ab, 0.3), d = l.portrait ? 2.2 : 2.7
    this.wheel.position.set(x, y, 0.3)
    for (const z of [-d / 2, d / 2]) this.wheel.add(mesh(new T.TorusGeometry(r, 0.17, 18, 110), cream, 0, 0, z))
    const n = 30, rungs = new T.InstancedMesh(box(0.44, 0.13, d, 0.05, 3), oak, n), m = new T.Matrix4(), q = new T.Quaternion()
    for (let i = 0; i < n; i++) { const a = i / n * Math.PI * 2; m.compose(new T.Vector3(Math.cos(a) * r, Math.sin(a) * r, 0), q.setFromAxisAngle(new T.Vector3(0, 0, 1), a + Math.PI / 2), new T.Vector3(1, 1, 1)); rungs.setMatrixAt(i, m) }
    rungs.castShadow = rungs.receiveShadow = true
    this.wheel.add(rungs)
    for (let i = 0; i < 3; i++) { const s = mesh(box(r * 2, 0.17, 0.17, 0.08, 3), cream, 0, 0, -d / 2); s.rotation.z = i * Math.PI / 3; this.wheel.add(s) }
    const hub = mesh(new T.CylinderGeometry(0.42, 0.42, 0.5, 32), dark, 0, 0, -d / 2); hub.rotation.x = Math.PI / 2; this.wheel.add(hub)
    const nuts = new T.InstancedMesh(new T.SphereGeometry(0.075, 14, 10), steel, n * 2)
    for (let i = 0; i < n * 2; i++) { const a = i / 2 / n * Math.PI * 2; nuts.setMatrixAt(i, m.makeTranslation(Math.cos(a) * r, Math.sin(a) * r, (i % 2 ? 1 : -1) * (d / 2 + 0.15))) }
    nuts.castShadow = true; this.wheel.add(nuts)
    for (const [cr, ch, cz] of [[0.24, 0.9, 0.1], [0.62, 0.1, 0.05]]) { const cap = mesh(new T.CylinderGeometry(cr, cr, ch, 32), steel, 0, 0, -d / 2 + cz); cap.rotation.x = Math.PI / 2; this.wheel.add(cap) }
    this.add(this.wheel)
    const under = contact(r * 1.5, d * 1.6); under.position.set(x, FLOOR + 0.012, 0.3); this.add(under)
    for (const s of [-1, 1]) {
      const leg = mesh(box(0.36, y + 0.5, 0.36, 0.06), oak, x + s * 1.15, y / 2, 0.3 - d / 2 - 0.5); leg.rotation.z = s * 0.3; this.add(leg)
    }
    this.buddy = new Buddy(l.portrait ? 2.5 : 3.1, 2, l.portrait ? 1.6 : 2, false)
    this.add(this.buddy)
    const s = l.portrait ? 1.7 : 3.1
    this.label = new Label('30%', s, wood(C.cream, 0.5, 0.7), 'right')
    this.label.position.set(l.W / 2 - 0.7, l.portrait ? l.H - 1.9 : l.H * 0.46, -l.D / 2 + 0.06)
    const word = new Label('CPU', s * 0.44, wood(0x5a2415, 0.6, 0.7), 'right')
    word.position.copy(this.label.position).add(new T.Vector3(-0.05, -s * 0.5, 0))
    this.glow = new T.PointLight(C.hot, 0, 14, 1.6); this.glow.position.set(x, y, 1.5)
    this.steam = new T.InstancedMesh(new T.IcosahedronGeometry(0.32, 4), new T.MeshStandardMaterial({ color: 0xf6e9e2, transparent: true, opacity: 0.5, roughness: 1, depthWrite: false }), 26)
    this.steam.frustumCulled = false
    this.lamp = this.glow
    this.add(this.label, word, this.steam)
  }

  update(c: Ctx) {
    this.boost = Math.max(0, this.boost - c.dt * 0.35)
    const goal = clamp01(0.24 + 0.05 * Math.sin(c.t * 0.7) + c.p * 0.26 + Math.abs(c.speed) * 0.5 + this.boost)
    this.load = damp(this.load, goal, goal > this.load ? 3.2 : 0.7, c.dt)
    const v = this.load, pace = mix(3, 15, v) * (c.calm ? 0.25 : 1)
    const was = Math.floor(this.phase / Math.PI)
    this.phase += pace * c.dt
    if (c.near > 0.6 && Math.floor(this.phase / Math.PI) > was) sound.play('step', 0.5, 0.12)
    this.wheel.rotation.z -= pace * 0.2 * c.dt
    const b = this.buddy, hop = Math.abs(Math.sin(this.phase)), climb = mix(0.02, 0.34, v)
    b.target = (this.l.portrait ? 0.95 : 1.15) * mix(1.75, 2.35, hop)
    b.leanTo = mix(0.15, 0.75, v)
    b.heat = damp(b.heat, clamp01((v - 0.42) * 2.1), 3, c.dt)
    b.mood = v > 0.82 ? 'squeezed' : v > 0.5 ? 'wide' : 'happy'
    b.look.set(1, 0.1)
    const base = -Math.PI / 2 + climb, rr = this.r - 0.35 - hop * mix(0.12, 0.5, v)
    b.position.set(this.wheel.position.x + Math.cos(base) * rr, this.wheel.position.y + Math.sin(base) * rr, 0.35)
    b.rotation.z = climb
    b.update(c.dt, c.t)
    this.label.set(`${Math.round(v * 100)}%`)
    this.glow.intensity = b.heat * 90
    this.due -= c.dt * (c.calm ? 0.2 : 1)
    if (v > 0.5 && this.due < 0) { this.due = mix(0.3, 0.07, v); this.puffs.push({ p: b.position.clone().add(new T.Vector3((Math.random() - 0.5) * 1.4, b.height.x, (Math.random() - 0.5) * 0.8)), life: 1, s: 0.5 + Math.random() * 0.8 }); this.puffs = this.puffs.slice(-26) }
    const m = new T.Matrix4()
    for (let i = 0; i < 26; i++) {
      const p = this.puffs[i]
      if (!p || p.life <= 0) m.makeScale(0, 0, 0)
      else { p.life -= c.dt * 0.8; p.p.y += c.dt * 2.6; p.p.x += c.dt * 0.9; const s = Math.sin(Math.max(0, p.life) * Math.PI) * p.s; m.makeScale(s, s, s).setPosition(p.p) }
      this.steam.setMatrixAt(i, m)
    }
    this.steam.instanceMatrix.needsUpdate = true
  }

  press(ray: T.Raycaster) { if (!this.hot(ray)) return false; this.boost = Math.min(0.9, this.boost + 0.5); return true }
  hot(ray: T.Raycaster) { return ray.intersectObjects([this.buddy.body, ...this.wheel.children], false).length > 0 }
}
