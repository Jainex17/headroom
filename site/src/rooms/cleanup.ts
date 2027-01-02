import * as T from 'three'
import { mergeGeometries } from 'three/examples/jsm/utils/BufferGeometryUtils.js'
import { Buddy } from '../buddy'
import { C, type Layout, clamp01, damp, ease, mix, ramp } from '../layout'
import { box, contact, mesh, metal, paint, wood } from '../shapes'
import { Label } from '../label'
import { sound } from '../sound'
import { type Ctx, FLOOR, Room } from './room'

// Example data, as in the pictures of the app. The last one is in use and stays.
const ITEMS: [name: string, gb: number, scale: number, x: number, y: number, worktree?: boolean][] = [
  ['Xcode build files', 19.4, 1.5, 0, 0], ['npm cache', 8.1, 1.2, 1.5, 0], ['fix-checkout', 1.3, 1.2, 2.84, 0, true],
  ['Homebrew cache', 2.2, 0.92, 0.1, 1.29], ['old packages', 3.6, 0.86, 1.45, 1.03], ['new-login', 0.9, 0.9, 2.8, 1.03, true],
]

/** Scrolling throws the boxes into the bin one by one, and back out again. */
export class Cleanup extends Room {
  buddy: Buddy
  private boxes: { m: T.Mesh; gb: number; s: number; from: T.Vector3; to: T.Vector3; turn: T.Euler; rest: T.Euler }[] = []
  private bin = new T.Group()
  private total: Label
  private safe: T.Group
  private nudge = 0
  private hit = 0

  constructor(l: Layout) {
    super(l, 4)
    const { W, H, D } = l, k = l.portrait ? 1.06 : 1.5
    const x0 = l.portrait ? -W / 2 + 1.25 : -W / 2 + 4.9, binX = W / 2 - (l.portrait ? 1.65 : 3.1), z = l.portrait ? 0.9 : 0.6
    const br = l.portrait ? 1.15 : 1.9, bh = l.portrait ? 2.7 : 3.7
    const glass = new T.MeshStandardMaterial({ color: 0xffffff, transparent: true, opacity: 0.16, roughness: 0.2, side: T.DoubleSide, depthWrite: false })
    const cream = metal(0xd8cfc6, 0.32)
    const wallGeo = new T.CylinderGeometry(br, br * 0.78, bh, 72, 1, true)
    const side = new T.Mesh(wallGeo, glass); side.position.y = bh / 2; side.renderOrder = 2
    const rim = mesh(new T.TorusGeometry(br, 0.13, 16, 90), cream, 0, bh, 0); rim.rotation.x = Math.PI / 2
    const foot = mesh(new T.CylinderGeometry(br * 0.8, br * 0.8, 0.18, 64), cream, 0, 0.09, 0)
    this.bin.add(side, rim, foot)
    for (let i = 0; i < 30; i++) {
      const a = i / 30 * Math.PI * 2, rod = mesh(new T.CylinderGeometry(0.035, 0.035, bh, 10), cream, Math.cos(a) * br * 0.89, bh / 2, Math.sin(a) * br * 0.89)
      rod.quaternion.setFromUnitVectors(new T.Vector3(0, 1, 0), new T.Vector3(Math.cos(a) * br * 0.22, bh, Math.sin(a) * br * 0.22).normalize())
      this.bin.add(rod)
    }
    for (const f of [0.28, 0.62]) { const hoop = mesh(new T.TorusGeometry(br * (0.78 + 0.22 * f), 0.035, 8, 72), cream, 0, bh * f, 0); hoop.rotation.x = Math.PI / 2; this.bin.add(hoop) }
    // All the wires become one piece, which is one thing to draw instead of thirty.
    const wires = this.bin.children.filter(o => o instanceof T.Mesh && o.material === cream) as T.Mesh[]
    this.bin.remove(...wires); this.bin.add(mesh(mergeGeometries(wires.map(w => { w.updateMatrix(); return w.geometry.toNonIndexed().applyMatrix4(w.matrix) }))!, cream))
    this.bin.position.set(binX, FLOOR, z - 0.2)
    const under = contact(br * 2.5, br * 2.5); under.position.y = 0.012; this.bin.add(under)
    this.add(this.bin)

    ITEMS.forEach(([name, gb, s, x, y, worktree], i) => {
      // On a phone Buddy stands in front of the last stack, so the worktrees take the middle one.
      if (l.portrait && x > 1) x = x > 2 ? x - 1.34 : x + 1.34
      const side = s * k, m = worktree ? this.crate(name, gb, side, '#8a5560', '#fff1ec', true, 'merged worktree') : this.crate(name, gb, side, '#dca679', '#3a2316', true)
      const from = new T.Vector3(x0 + x * k, FLOOR + y * k + side / 2 * 0.86, z + (y ? -0.1 : 0))
      const a = i * 2.4, to = new T.Vector3(binX + Math.cos(a) * br * 0.33, FLOOR + 0.5 + i * bh * 0.135, z - 0.2 + Math.sin(a) * br * 0.33)
      this.boxes.push({ m, gb, s: side, from, to, rest: new T.Euler(0, (i % 2 ? -1 : 1) * 0.09, 0), turn: new T.Euler(1 + i, i * 2.1, 4 + i * 0.4) })
      this.add(m)
    })

    this.safe = new T.Group()
    const ss = l.portrait ? 1.3 : 2
    this.safe.add(this.crate('Slack cache', 0.62, ss, '#3b3735', '#f4f1ee', false))
    const brass = metal(0xd99a55, 0.25)
    const lock = mesh(box(ss * 0.27, ss * 0.2, 0.2, 0.06), brass, 0, -ss * 0.28, ss / 2 + 0.1)
    const bow = mesh(new T.TorusGeometry(ss * 0.08, ss * 0.024, 12, 28, Math.PI), brass, 0, -ss * 0.18, ss / 2 + 0.1)
    this.safe.add(lock, bow)
    this.safe.position.set(l.portrait ? 0.5 : W * 0.125, FLOOR + ss * 0.43, l.portrait ? 2 : 1.9)
    this.safe.rotation.y = -0.2
    const low = contact(ss * 1.5, ss * 1.6); low.position.y = -ss * 0.43 + 0.012; this.safe.add(low)
    this.add(this.safe)

    this.buddy = new Buddy(l.portrait ? 1.55 : 3, l.portrait ? 1.2 : 2.3, l.portrait ? 1.2 : 2.2, !l.portrait)
    // On a phone it guards the locked box from above.
    if (l.portrait) this.buddy.position.set(0.5, FLOOR + ss * 0.86, 2); else this.buddy.position.set(-W / 2 + 2, FLOOR, 0.5)
    this.add(this.buddy)

    const t = l.portrait ? 1.5 : 2.3
    this.total = new Label('0 GB', t, wood(C.clay, 0.5, 0.7)); this.total.position.set(-W / 2 + 0.7, H - t * 0.72 - 0.8, -D / 2 + 0.06)
    const word = new Label('to the Trash', t * 0.36, wood(0x5b514a, 0.6, 0.7)); word.position.copy(this.total.position).add(new T.Vector3(0.05, -t * 0.42, 0))
    this.add(this.total, word)
  }

  private crate(name: string, gb: number, side: number, bg: string, ink: string, tick: boolean, note = '') {
    const board = (c: CanvasRenderingContext2D, seed: number) => {
      c.fillStyle = bg; c.fillRect(0, 0, 100, 86)
      // The fibers and the faint ridges of cardboard, and darker, rubbed edges.
      for (let k = 0; k < 520; k++) { const x = (k * 61.8 + seed * 17) % 100, y = (k * 38.2 + seed * 29) % 86; c.globalAlpha = 0.05 + (k % 5) * 0.015; c.fillStyle = k % 2 ? '#000' : '#fff'; c.fillRect(x, y, 0.5 + k % 4 * 0.5, 0.28) }
      c.fillStyle = '#000'; for (let y = 0; y < 86; y += 1.7) { c.globalAlpha = 0.028; c.fillRect(0, y, 100, 0.7) }
      const g = c.createLinearGradient(0, 0, 0, 86); g.addColorStop(0, '#fff3'); g.addColorStop(0.06, '#fff0'); g.addColorStop(0.9, '#0000'); g.addColorStop(1, '#0005'); c.globalAlpha = 1; c.fillStyle = g; c.fillRect(0, 0, 100, 86)
    }
    const tape = (c: CanvasRenderingContext2D, x: number, y: number, w: number, h: number) => { c.globalAlpha = 0.62; c.fillStyle = tick && !note ? '#c08a52' : '#c9b49a'; c.fillRect(x, y, w, h); c.globalAlpha = 0.28; c.fillStyle = '#fff'; c.fillRect(x + w * 0.16, y, w * 0.14, h); c.globalAlpha = 0.25; c.fillStyle = '#000'; c.fillRect(x, y + h - 0.5, w, 0.5); c.globalAlpha = 1 }
    const front = paint(100, 86, 5.5, c => {
      board(c, 1); tape(c, 42, 0, 16, 15)
      c.fillStyle = ink; c.textAlign = 'left'
      let px = 15; c.font = `700 ${px}px "Rubik Variable"`
      const w = c.measureText(name).width; if (w > 80) px *= 80 / w
      c.font = `700 ${px}px "Rubik Variable"`; c.globalAlpha = 0.92; c.fillText(name, 10, tick ? 37 : 30)
      c.globalAlpha = 0.75; c.font = '500 11px "Rubik Variable"'; c.fillText(gb < 1 ? `${Math.round(gb * 1000)} MB` : `${gb} GB`, 10, note ? 75 : tick ? 52 : 44); c.globalAlpha = 1
      if (note) { c.font = '600 9.6px "Rubik Variable"'; c.fillText(note, 10, 50) }
      if (tick) {
        c.fillStyle = '#b0532a'; c.beginPath(); c.roundRect(74, 62, 16, 16, 4); c.fill()
        c.strokeStyle = '#fff'; c.lineWidth = 2.4; c.lineCap = c.lineJoin = 'round'; c.beginPath(); c.moveTo(78, 70.5); c.lineTo(81, 73.5); c.lineTo(86.5, 66.5); c.stroke()
      }
    })
    const plain = paint(100, 86, 4, c => {
      board(c, 5); tape(c, 42, 0, 16, 15)
      // This side up.
      c.strokeStyle = c.fillStyle = ink; c.globalAlpha = 0.6; c.lineWidth = 2
      for (const x of [70, 82]) { c.beginPath(); c.moveTo(x, 72); c.lineTo(x, 58); c.moveTo(x - 4, 62); c.lineTo(x, 57); c.lineTo(x + 4, 62); c.stroke() }
      c.fillRect(65, 75, 22, 1.6)
    })
    const top = paint(100, 86, 4, c => { board(c, 9); c.globalAlpha = 0.5; c.fillStyle = '#000'; c.fillRect(49.6, 0, 0.8, 86); c.globalAlpha = 1; tape(c, 42, 0, 16, 86) })
    const m = (map: T.Texture) => new T.MeshStandardMaterial({ map, roughness: 0.92 }), sideways = m(plain), up = m(top)
    return mesh(box(side, side * 0.86, side, side * 0.022, 2), [sideways, sideways, up, up, m(front), sideways])
  }

  update(c: Ctx) {
    const n = this.boxes.length
    let gone = 0, flying: T.Vector3 | undefined
    const order = [5, 4, 3, 2, 1, 0]
    order.forEach((id, i) => {
      const b = this.boxes[id], p = ramp(c.p, 0.1 + i * 0.118, 0.1 + i * 0.118 + 0.2), e = ease(p)
      b.m.position.lerpVectors(b.from, b.to, e)
      b.m.position.y += Math.sin(Math.PI * e) * (this.l.H - b.from.y - b.s * 0.75 - 0.5) * 0.86
      b.m.rotation.set(mix(b.rest.x, b.turn.x, e), mix(b.rest.y, b.turn.y, e), mix(b.rest.z, b.turn.z, e))
      b.m.scale.setScalar(mix(1, (this.l.portrait ? 0.78 : 1.15) / b.s, ease(ramp(p, 0.25, 0.9))))
      gone += b.gb * ease(ramp(p, 0.75, 1))
      if (p > 0.02 && p < 0.97 && !flying) flying = b.m.position
    })
    void n
    this.total.set(`${gone < 0.05 ? 0 : gone.toFixed(1)} GB`)
    const landed = this.boxes.filter((_, i) => ramp(c.p, 0.1 + i * 0.118, 0.3 + i * 0.118) > 0.93).length
    if (landed !== this.hit) { if (landed > this.hit && c.near > 0.6) { sound.play('bin', landed / 6) } this.hit = landed; this.nudge = 1 }
    this.nudge = damp(this.nudge, 0, 5, c.dt)
    this.bin.rotation.z = Math.sin(c.t * 34) * 0.018 * this.nudge
    const shake = clamp01(Math.sin(c.t * 1.7) * 6 - 5)
    this.safe.rotation.z = c.calm ? 0 : Math.sin(c.t * 40) * 0.02 * shake
    const b = this.buddy
    b.target = this.l.portrait ? 1.2 : 2.3
    if (flying) b.look.set(clamp01((flying.x - b.position.x) / 9) * 1.5, (flying.y - 2) / 4)
    else b.look.set(c.pointer.x, c.pointer.y * 0.6)
    b.mood = flying ? 'wide' : 'happy'
    b.leanTo = flying ? 0.25 : 0
    b.update(c.dt, c.t)
  }
  press(ray: T.Raycaster) { if (!this.hot(ray)) return false; this.buddy.poke(1); sound.play('thud', 0.6); return true }
  hot(ray: T.Raycaster) { return ray.intersectObject(this.buddy.body).length > 0 }
}
