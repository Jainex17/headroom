import * as T from 'three'
import { Buddy } from '../buddy'
import { C, type Layout, Spring, ease, mix, ramp, roomY } from '../layout'
import { box, clay, gloss, metal, mesh, paint, plate, roundRect } from '../shapes'
import { scan } from '../set'
import { sound } from '../sound'
import type { Ctx } from './room'

const SCREEN = { w: 1470, h: 956, right: 250, bar: 34, bezel: 14 }

/**
 * The last room is the icon in the menu bar. The camera pulls back out of it until the whole
 * MacBook is in view, with the tower still standing on its lid. Sizes are in points of its screen.
 */
export class Finale extends T.Group {
  buddy: Buddy
  /** World units per point. */
  pt: number
  from: { x: number; y: number; h: number }
  to: { x: number; y: number; h: number }
  /** Where the text goes: its left edge, top and width, in world units. */
  spot: { x: number; y: number; w: number; z: number }
  private panel = new T.Group()
  private open = false
  private pop = new Spring(0, 130, 14)

  constructor(public l: Layout, aspect: number) {
    super()
    const inner = l.portrait ? 6.9 : l.H, rim = inner * 0.105, outer = inner + rim * 2, pt = this.pt = outer / 20, D = l.D, z = D / 2
    const top = roomY(l, l.rooms - 1) - l.slab, cy = top - (SCREEN.bezel + SCREEN.bar / 2) * pt
    const left = -(SCREEN.w - SCREEN.right) * pt, right = SCREEN.right * pt, sTop = top - SCREEN.bezel * pt, sBottom = sTop - SCREEN.h * pt
    const mid = (left + right) / 2, sMid = (sTop + sBottom) / 2, W = SCREEN.w * pt, H = SCREEN.h * pt, bz = SCREEN.bezel * pt

    const hole = (s: number, r: number) => roundRect(s, s, r, -s / 2, cy - s / 2, new T.Path()) as T.Path
    const or = outer * 0.3, ir = inner * 0.25
    // Lid, with an opening for the screen.
    const lid = new T.Shape()
    roundRect(W + bz * 2, H + bz * 2.4, bz * 1.5, left - bz, sBottom - bz * 1.4, lid)
    lid.holes.push(roundRect(W, H, bz * 0.7, left, sBottom, new T.Path()) as T.Path)
    const lidGeo = new T.ExtrudeGeometry(lid, { depth: D - 0.4, curveSegments: 20, bevelSize: 0.2, bevelThickness: 0.2, bevelSegments: 3 })
    this.add(mesh(lidGeo, clay(0x0c0b0b, 0.5), 0, 0, -D / 2 + 0.2))
    const rear = mesh(new T.PlaneGeometry(W + bz, H + bz), clay(0x151313, 0.5), mid, sMid, -D / 2 - 0.05); rear.castShadow = false; this.add(rear)

    // Wallpaper and menu bar, both with a hole where the icon is.
    const surface = (w: number, h: number, x: number, y: number, r: number, map: T.Texture | null, color = 0xffffff, opacity = 1) => {
      const s = roundRect(w, h, r, x, y) as T.Shape; s.holes.push(hole(outer * 0.98, or))
      const g = new T.ShapeGeometry(s, 20), p = g.attributes.position, uv = g.attributes.uv
      for (let i = 0; i < p.count; i++) uv.setXY(i, (p.getX(i) - x) / w, (p.getY(i) - y) / h)
      const m = new T.Mesh(g, new T.MeshBasicMaterial({ map, color, transparent: opacity < 1, opacity, depthWrite: opacity === 1 }))
      this.add(m); return m
    }
    const paper = paint(1470, 956, 1, c => {
      const g = c.createLinearGradient(0, 0, 1250, 956); g.addColorStop(0, '#d08a5f'); g.addColorStop(0.45, '#7d4f4c'); g.addColorStop(1, '#25242f'); c.fillStyle = g; c.fillRect(0, 0, 1470, 956)
    })
    surface(W, H, left, sBottom, bz * 0.7, paper).position.z = z - 0.7
    surface(W, SCREEN.bar * pt, left, sTop - SCREEN.bar * pt, 0.01, null, 0x1d1817, 0.62).position.z = z - 0.6
    const text = (w: number, x: number, scale: number, draw: (c: CanvasRenderingContext2D) => void) => {
      const m = new T.Mesh(new T.PlaneGeometry(w * pt, SCREEN.bar * pt), new T.MeshBasicMaterial({ map: paint(w, SCREEN.bar, scale, draw), transparent: true, depthWrite: false }))
      m.position.set(x, cy, z - 0.5); this.add(m)
    }
    const ink = '#e9e6e3', face = '-apple-system, "SF Pro Text", system-ui, sans-serif'
    text(500, left + 262 * pt, 6, c => { c.fillStyle = ink; c.textBaseline = 'middle'; c.font = `700 13.5px ${face}`; c.fillText('Finder', 6, 17.5); c.font = `500 13.5px ${face}`; ['File', 'Edit', 'View', 'Go', 'Window', 'Help'].reduce((x, s) => { c.fillText(s, x, 17.5); return x + c.measureText(s).width + 20 }, 70) })
    text(230, right - 115 * pt, 8, c => {
      c.fillStyle = c.strokeStyle = ink; c.textBaseline = 'middle'; c.lineCap = 'round'
      c.lineWidth = 2; for (const r of [4.6, 8.6, 12.6]) { c.beginPath(); c.arc(30, 23.5, r, -Math.PI * 0.75, -Math.PI * 0.25); c.stroke() }
      c.beginPath(); c.arc(30, 23, 1.6, 0, 7); c.fill()
      c.lineWidth = 1.2; c.globalAlpha = 0.6; c.beginPath(); c.roundRect(58, 11.5, 24, 12, 3.6); c.stroke(); c.globalAlpha = 1
      c.beginPath(); c.roundRect(60, 13.5, 15, 8, 2); c.fill(); c.beginPath(); c.roundRect(83.4, 15.5, 1.6, 4, 0.8); c.fill()
      c.font = `500 13.5px ${face}`; c.fillText('Fri 1 Jan  9:41', 100, 17.5)
    })

    // The icon: a frame with a real room behind it.
    const ring = roundRect(outer, outer, or, -outer / 2, cy - outer / 2) as T.Shape; ring.holes.push(hole(inner, ir))
    this.add(mesh(new T.ExtrudeGeometry(ring, { depth: 0.6, curveSegments: 20, bevelSize: 0.1, bevelOffset: -0.1, bevelThickness: 0.1, bevelSegments: 4 }), gloss(0xefedea, 0.5), 0, 0, z - 0.7))
    const walls = roundRect(inner + 0.3, inner + 0.3, ir + 0.15, -inner / 2 - 0.15, cy - inner / 2 - 0.15) as T.Shape; walls.holes.push(hole(inner, ir))
    this.add(mesh(new T.ExtrudeGeometry(walls, { depth: D - 1.1, curveSegments: 20, bevelEnabled: false }), clay(0x433e3b, 0.8), 0, 0, -D / 2 + 0.3))
    const back = mesh(new T.PlaneGeometry(inner, inner), clay(0x3b3735, 0.85), 0, cy, -D / 2 + 0.35); back.castShadow = false; this.add(back)
    this.buddy = new Buddy(inner * 0.8, inner * 0.46, D * 0.5); this.buddy.position.set(0, cy - inner / 2 + 0.25, 0.3); this.add(this.buddy)

    // The window of the app, open below the icon.
    // Short phones get a smaller window, so that all of the text below it fits.
    const k = l.portrait ? (aspect > 0.5 ? 0.54 : 0.66) : 1, pw = 360 * pt * k, ph = pw * 1078 / 718, r = pw * 42 / 718
    const map = new T.TextureLoader().load(`${import.meta.env.BASE_URL}shots/memory.webp`); map.colorSpace = T.SRGBColorSpace; map.anisotropy = 16
    const shot = new T.Mesh(plate(pw, ph, r, [800, 1160], [41, 41, 718, 1078]), new T.MeshBasicMaterial({ map })); shot.position.set(0, -ph / 2, 7 * pt + 1.6)
    const slab = mesh(new T.ExtrudeGeometry(roundRect(pw + pt, ph + pt, r) as T.Shape, { depth: 7 * pt, curveSegments: 14, bevelSize: 0.3, bevelThickness: 0.3, bevelSegments: 3 }), clay(C.charcoal, 0.4), 0, -ph / 2, 0.3)
    this.panel.add(slab, shot); this.panel.position.set(0, cy - (SCREEN.bar / 2 + 7) * pt, z); this.add(this.panel)

    // Keyboard half and desk.
    const alu = metal(0xa59f9a, 0.34), depth = 1010 * pt, deckTop = sBottom - bz * 1.6, thick = 16 * pt, near = D / 2 - 4
    const deck = mesh(box(W + bz * 2, thick, depth, thick * 0.4, 5), alu, mid, deckTop - thick / 2, near + depth / 2); this.add(deck)
    const hinge = mesh(new T.CylinderGeometry(7 * pt, 7 * pt, W * 0.8, 24), metal(0x3a3735, 0.4), mid, deckTop + 1 * pt, near + 10 * pt); hinge.rotation.z = Math.PI / 2; this.add(hinge)
    // The rim of the lid is aluminium too.
    const edge = roundRect(W + bz * 2.5, H + bz * 2.9, bz * 1.7, left - bz * 1.25, sBottom - bz * 1.65) as T.Shape
    edge.holes.push(roundRect(W + bz * 1.94, H + bz * 2.34, bz * 1.46, left - bz * 0.97, sBottom - bz * 1.37, new T.Path()) as T.Path)
    this.add(mesh(new T.ExtrudeGeometry(edge, { depth: D - 0.5, curveSegments: 20, bevelSize: 0.15, bevelThickness: 0.15, bevelSegments: 2 }), alu, 0, 0, -D / 2 + 0.2))
    // A well for the keys, the keys with their real widths, and their letters.
    const unit = 83 * pt, gap = 10 * pt, kx = mid - 7.25 * unit, kz = near + 95 * pt, rows = ['esc 1.5|F1|F2|F3|F4|F5|F6|F7|F8|F9|F10|F11|F12|⏻', '`|1|2|3|4|5|6|7|8|9|0|-|=|delete 1.5', 'tab 1.5|Q|W|E|R|T|Y|U|I|O|P|[|]|\\', 'caps 1.75|A|S|D|F|G|H|J|K|L|;|\'|return 1.75', 'shift 2.25|Z|X|C|V|B|N|M|,|.|/|shift 2.25', 'fn|control|option|command 1.25|space 5|command 1.25|option|◀|▼|▶']
    const well = mesh(box(14.5 * unit + gap * 2, 3 * pt, 5.55 * unit + gap * 2, 1.4 * pt, 2), clay(0x24211f, 0.7), mid, deckTop - 0.6 * pt, kz + 2.77 * unit); this.add(well)
    const keys: [string, number, number, number, number][] = []; let down = 0
    rows.forEach((row, i) => { const high = i ? 1 : 0.55; let x = 0; for (const k of row.split('|')) { const [name, w] = k.split(' '), wide = +(w ?? 1); keys.push([name, x, down, wide, high]); x += wide } down += high })
    const cap = box(1, 1, 1, 0.09, 3), caps = new T.InstancedMesh(cap, new T.MeshPhysicalMaterial({ color: 0x1b1918, roughness: 0.55, clearcoat: 0.15 }), keys.length), m4 = new T.Matrix4()
    keys.forEach(([, x, z, w, h], i) => caps.setMatrixAt(i, m4.makeScale(w * unit - gap, 5 * pt, h * unit - gap).setPosition(kx + (x + w / 2) * unit, deckTop + 2.2 * pt, kz + (z + h / 2) * unit)))
    caps.castShadow = caps.receiveShadow = true; this.add(caps)
    const print = paint(14.5 * 40, down * 40, 2.4, c => { c.fillStyle = '#e8e3de'; c.textAlign = 'center'; c.textBaseline = 'middle'; for (const [name, x, z, w, h] of keys) { if (name === 'space') continue; c.font = `500 ${name.length > 1 ? 7.6 : 14}px ${face}`; c.fillText(name, (x + w / 2) * 40, (z + h / 2) * 40) } })
    const letters = new T.Mesh(new T.PlaneGeometry(14.5 * unit, down * unit), new T.MeshBasicMaterial({ map: print, transparent: true, depthWrite: false })); letters.rotation.x = -Math.PI / 2; letters.position.set(mid, deckTop + 4.9 * pt, kz + down * unit / 2); this.add(letters)
    const pad = mesh(box(560 * pt, 2 * pt, 340 * pt, 0.9 * pt, 2), metal(0x9a948f, 0.28), mid, deckTop - 0.2 * pt, kz + down * unit + 215 * pt); this.add(pad)
    const desk = mesh(new T.PlaneGeometry(30000, 30000), new T.MeshStandardMaterial({ color: 0x8a5a44, roughness: 0.55, map: scan('oak', 46), normalMap: scan('oak-n', 46) }), mid, deckTop - thick - 0.5, 0); desk.rotation.x = -Math.PI / 2; desk.castShadow = false; this.add(desk)

    this.from = { x: 0, y: cy, h: l.portrait ? l.viewH * 1.02 : l.viewH * 0.98 }
    if (l.portrait) {
      const h = Math.max(420 / aspect, 930) * pt
      // The right edge of the view stays at the edge of the Mac, and the text takes the width that is left.
      const wide = h * aspect, x = Math.min(18 * pt, 258 * pt - wide / 2)
      this.to = { x, y: sTop - h / 2 + 105 * pt, h }
      this.spot = { x: x - wide / 2 + 20 * pt, y: this.panel.position.y - ph - 20 * pt, w: Math.min(wide - 50 * pt, 600 * pt), z: z + 1 }
    } else {
      const h = Math.max(SCREEN.h * 1.3, SCREEN.w * 1.08 / aspect) * pt
      this.to = { x: mid, y: sMid + 46 * pt, h }
      this.spot = { x: left + 100 * pt, y: sTop - 200 * pt, w: 850 * pt, z: z + 1 }
    }
  }

  /** What the camera sees after a part q of the way back. It always keeps the icon in view. */
  view(q: number) {
    const { from, to } = this, h = from.h * Math.pow(to.h / from.h, q), k = (h - from.h) / (to.h - from.h)
    return { x: mix(from.x, to.x, k), y: mix(from.y, to.y, k), h }
  }

  update(c: Ctx, q: number) {
    const b = this.buddy, h = (this.l.portrait ? 6.9 : this.l.H)
    b.target = h * (0.46 + (c.calm ? 0 : 0.03 * Math.sin(c.t * 1.6)))
    b.look.set(c.pointer.x * 1.3 * (1 - q), c.pointer.y * (1 - q))
    b.pale = ease(ramp(q, 0.18, 0.5))
    b.update(c.dt, c.t)
    const open = q > 0.55; if (open && !this.open) { sound.play('chime') }
    this.open = open
    const s = this.pop.step(open ? 1 : 0, c.dt)
    this.panel.visible = s > 0.02; this.panel.scale.setScalar(Math.max(0.01, s))
  }
}
