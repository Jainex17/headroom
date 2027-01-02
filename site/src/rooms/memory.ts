import * as T from 'three'
import * as P from 'cannon-es'
import { Buddy } from '../buddy'
import { C, type Layout, clamp01, damp, mix } from '../layout'
import { box, carved, clay, grain, paint, wood } from '../shapes'
import { scan } from '../set'
import { Label } from '../label'
import { sound } from '../sound'
import { type Ctx, FLOOR, Room } from './room'

// Example data, as in the pictures of the app.
const APPS: [name: string, gb: number][] = [
  ['Safari', 2.4], ['Xcode', 1.9], ['Docker', 1.6], ['node', 1], ['Photos', 0.98], ['Slack', 0.72], ['Mail', 0.54],
  ['Music', 0.42], ['python3', 0.385], ['Messages', 0.29], ['Notes', 0.21], ['Maps', 0.18],
]
const COLORS: [string, string][] = [['#bc5c31', '#fff6f0'], ['#3b3735', '#f4f1ee'], ['#e39a70', '#2a1c15'], ['#6b4a50', '#f9ecea'], ['#55504d', '#f4f1ee'], ['#9c4321', '#fff1ea']]
const size = (gb: number) => (gb < 1 ? `${Math.round(gb * 1000)} MB` : `${gb} GB`)

interface Block { name: string; gb: number; side: number; mesh: T.Mesh; body?: P.Body; born: number; gone: number }

/** Apps are blocks with real weight. Buddy is as tall as the memory in use. */
export class Memory extends Room {
  buddy: Buddy
  private blocks: Block[] = []
  private free: Label; private word: Label
  private shown = 30
  private world?: P.World
  private me?: P.Body
  private next = 0
  private wait = 0
  private over?: Block
  private bits: T.InstancedMesh
  private dust: { p: T.Vector3; v: T.Vector3; life: number }[] = []
  private unit: number

  constructor(l: Layout) {
    super(l, 3)
    this.unit = l.portrait ? 1.3 : 1.62
    this.buddy = new Buddy(l.portrait ? 2.9 : 4, l.H * 0.3, l.portrait ? 2.2 : 2.8)
    this.buddy.position.set(0, FLOOR, -1.3)
    const ink = wood(C.clay, 0.5, 0.7)
    const s = l.portrait ? 2 : 2.7
    this.free = new Label('30%', s, ink); this.word = new Label('free', s * 0.44, wood(0x6f655e, 0.6, 0.7))
    this.free.position.set(-l.W / 2 + 0.7, l.H - s * 0.72 - 0.9, -l.D / 2 + 0.06)
    this.word.position.copy(this.free.position).add(new T.Vector3(0.06, -s * 0.5, 0))
    this.bits = new T.InstancedMesh(box(0.16, 0.16, 0.16, 0.05, 2), clay(C.peach), 60)
    this.bits.frustumCulled = false; this.bits.castShadow = true
    this.add(this.buddy, this.free, this.word, this.bits)
    APPS.forEach(([name, gb], i) => this.blocks.push(this.make(name, gb, i)))
  }

  private make(name: string, gb: number, i: number): Block {
    const side = Math.cbrt(gb) * this.unit, [bg, ink] = COLORS[i % COLORS.length]
    const map = paint(100, 100, 5.12, c => {
      c.fillStyle = bg; c.fillRect(0, 0, 100, 100); grain(c, 100, 100, 0.55)
      // Paint that has worn off at the edges, and a thin line around the name.
      c.strokeStyle = '#d9a877'; c.lineCap = 'round'
      for (let k = 0; k < 90; k++) { const at = (k * 37.7 + i * 13) % 100, edge = k % 4, off = 1 + (k * 7 % 5) * 0.35; c.globalAlpha = 0.1 + (k * 13 % 10) / 28; c.lineWidth = 0.5 + (k % 3) * 0.5; c.beginPath(); const len = 2 + k * 5 % 9; if (edge < 2) { const y = edge ? 100 - off : off; c.moveTo(at, y); c.lineTo(at + len, y) } else { const x = edge === 2 ? off : 100 - off; c.moveTo(x, at); c.lineTo(x, at + len) } c.stroke() }
      c.globalAlpha = 0.4; c.strokeStyle = ink; c.lineWidth = 1.1; c.beginPath(); c.roundRect(9, 9, 82, 82, 8); c.stroke(); c.globalAlpha = 1
      c.textAlign = 'center'
      let px = 25; c.font = `700 ${px}px "Rubik Variable"`
      const w = c.measureText(name).width; if (w > 76) px *= 76 / w
      c.font = `700 ${px}px "Rubik Variable"`; carved(c, name, 50, 53, ink)
      c.globalAlpha = 0.72; c.font = '500 14px "Rubik Variable"'; carved(c, size(gb), 50, 73, ink, 0.4)
    })
    const m = new T.Mesh(box(side, side, side, side * 0.14, 5), new T.MeshPhysicalMaterial({ map, roughness: 0.5, clearcoat: 0.3, clearcoatRoughness: 0.45, normalMap: scan('oak-n'), normalScale: new T.Vector2(0.5, 0.5) }))
    m.castShadow = m.receiveShadow = true; m.visible = false
    this.add(m)
    const b: Block = { name, gb, side, mesh: m, born: 0, gone: 0 }
    m.userData.block = b
    return b
  }

  private load() {
    const { W, H, D } = this.l, world = this.world = new P.World({ gravity: new P.Vec3(0, -22, 0), allowSleep: true })
    world.defaultContactMaterial.friction = 0.5; world.defaultContactMaterial.restitution = 0.12
    world.defaultContactMaterial.contactEquationStiffness = 5e7; world.defaultContactMaterial.contactEquationRelaxation = 4;
    (world.solver as P.GSSolver).iterations = 14
    const wall = (x: number, y: number, z: number, hx: number, hy: number, hz: number) => world.addBody(new P.Body({ type: P.Body.STATIC, shape: new P.Box(new P.Vec3(hx, hy, hz)), position: new P.Vec3(x, y, z) }))
    wall(0, FLOOR - 1, 0, W, 1, D); wall(0, H + 1, 0, W, 1, D)
    wall(-W / 2 - 1 + 0.06, H / 2, 0, 1, H, D); wall(W / 2 + 1 - 0.06, H / 2, 0, 1, H, D)
    wall(0, H / 2, -D / 2 - 1 + 0.35, W, H, 1); wall(0, H / 2, D / 2 + 1 - 0.25, W, H, 1)
    this.me = new P.Body({ type: P.Body.KINEMATIC, shape: new P.Box(new P.Vec3(this.buddy.w / 2, 1, this.buddy.d / 2)), position: new P.Vec3(0, 1, this.buddy.position.z) })
    world.addBody(this.me)
  }

  private drop(b: Block, t: number) {
    const { W, H, D } = this.l, h = b.side / 2
    const side = this.next % 2 ? 1 : -1, x = side * (this.buddy.w * 0.3 + Math.random() * (W / 2 - this.buddy.w * 0.3 - h - 0.4))
    b.body = new P.Body({ mass: b.gb * 2 + 0.3, shape: new P.Box(new P.Vec3(h, h, h)), position: new P.Vec3(x, H - h - 0.3, mix(0.1, D / 2 - 0.6 - h, Math.random())), velocity: new P.Vec3(0, -6, 0), linearDamping: 0.05, angularDamping: 0.25, sleepSpeedLimit: 0.25, sleepTimeLimit: 0.6 })
    b.body.quaternion.setFromEuler(0, (Math.random() - 0.5) * 0.7, (Math.random() - 0.5) * 0.4)
    this.world!.addBody(b.body)
    b.body.addEventListener('collide', (e: { contact: P.ContactEquation }) => { const v = Math.abs(e.contact.getImpactVelocityAlongNormal()); if (v > 2.4) sound.play('thud', Math.min(1, v / 14) * Math.cbrt(b.gb) / 1.35, 0.07) })
    b.born = t; b.gone = 0; b.mesh.visible = true
  }

  get used() { return this.blocks.reduce((n, b) => n + (b.body ? b.gb : 0), 3.9) / 16 }

  private quit(b: Block) {
    if (!b.body) return
    const at = b.mesh.position
    sound.play('pop', Math.cbrt(b.gb) / 1.35)
    for (let i = 0; i < 14; i++) this.dust.push({ p: at.clone().add(new T.Vector3().randomDirection().multiplyScalar(b.side * 0.4)), v: new T.Vector3().randomDirection().multiplyScalar(4).add(new T.Vector3(0, 3, 1)), life: 0.7 + Math.random() * 0.4 })
    this.dust = this.dust.slice(-60)
    this.world!.removeBody(b.body); b.body = undefined; b.gone = 1e-3
    this.wait = 6
    // Everything that lies around gets a small kick, so the pile settles again.
    for (const o of this.blocks) if (o.body) { o.body.wakeUp(); o.body.velocity.y += 1.2 }
  }

  update(c: Ctx) {
    if (c.near > 0.05 && !this.world) this.load()
    if (this.world && c.near > 0.25) {
      this.wait -= c.dt
      if (this.wait <= 0) {
        const b = this.blocks.find(b => !b.body && !b.gone)
        if (b) { this.drop(b, c.t); this.next++; this.wait = this.next < APPS.length ? 0.16 : 4 }
      }
      const h = this.buddy.height.x, w = this.buddy.w
      const me = this.me!, shape = me.shapes[0] as P.Box, top = FLOOR + Math.max(0.5, h)
      if (Math.abs(shape.halfExtents.y * 2 - top) > 0.004) {
        // Buddy changed its size, so the blocks on it have to wake up and move along.
        for (const b of this.blocks) b.body?.wakeUp()
        shape.halfExtents.set(w / 2, top / 2, this.buddy.d / 2); shape.updateConvexPolyhedronRepresentation(); shape.updateBoundingSphereRadius()
        me.position.y = top / 2; me.updateBoundingRadius(); me.aabbNeedsUpdate = true
      }
      this.world.step(1 / 90, c.dt, 5)
    }
    for (const b of this.blocks) {
      if (b.body) {
        const p = b.body.position, q = b.body.quaternion, grow = clamp01((c.t - b.born) * 5)
        b.mesh.position.set(p.x, p.y, p.z); b.mesh.quaternion.set(q.x, q.y, q.z, q.w)
        b.mesh.scale.setScalar(damp(b.mesh.scale.x, grow * (b === this.over ? 1.07 : 1), 20, c.dt))
      } else if (b.gone) {
        b.gone += c.dt; b.mesh.scale.multiplyScalar(Math.exp(-22 * c.dt))
        if (b.gone > 0.3) b.mesh.visible = false
        if (b.gone > 7) b.gone = 0
      }
    }
    const used = this.used, free = Math.round((1 - used) * 100)
    this.shown = damp(this.shown, free, 7, c.dt)
    this.free.set(`${Math.round(this.shown)}%`)
    const u = clamp01((used - 0.24) / 0.68)
    this.buddy.target = mix(this.l.H * 0.24, this.l.H * 0.7, u)
    this.buddy.mood = free < 14 ? 'squeezed' : 'happy'
    this.buddy.heat = damp(this.buddy.heat, free < 14 ? 0.5 : 0, 4, c.dt)
    this.buddy.look.set(c.pointer.x, c.pointer.y - 0.2)
    this.buddy.leanTo = c.calm ? 0 : Math.sin(c.t * 1.1) * 0.06
    this.buddy.update(c.dt, c.t)
    this.over = c.touch || c.near < 0.5 ? undefined : this.pick(c.ray)
    this.dustStep(c.dt)
  }

  private dustStep(dt: number) {
    const m = new T.Matrix4(), q = new T.Quaternion(), e = new T.Euler()
    for (let i = 0; i < 60; i++) {
      const d = this.dust[i]
      if (!d || d.life <= 0) { m.makeScale(0, 0, 0) } else {
        d.life -= dt; d.v.y -= 16 * dt; d.p.addScaledVector(d.v, dt)
        if (d.p.y < FLOOR + 0.1) { d.p.y = FLOOR + 0.1; d.v.y *= -0.4 }
        const s = Math.min(1, d.life * 3.5)
        m.compose(d.p, q.setFromEuler(e.set(d.life * 9, d.life * 7, 0)), new T.Vector3(s, s, s))
      }
      this.bits.setMatrixAt(i, m)
    }
    this.bits.instanceMatrix.needsUpdate = true
  }

  private pick(ray: T.Raycaster): Block | undefined {
    const hit = ray.intersectObjects([this.buddy.body, ...this.blocks.filter(b => b.body).map(b => b.mesh)], false)[0]
    return hit?.object.userData.block
  }
  hot(ray: T.Raycaster) { return !!this.pick(ray) }
  press(ray: T.Raycaster) { const b = this.pick(ray); if (b) this.quit(b); return !!b }
  action() {
    const b = this.blocks.filter(b => b.body).sort((a, b) => b.gb - a.gb)[0]
    if (!b) return 'Nothing is left to quit'
    this.quit(b)
    return `${b.name} quit, ${size(b.gb)} free again`
  }
}
