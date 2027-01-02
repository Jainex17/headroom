/** Sizes of the tower in world units. Everything else derives from these. */
export interface Layout {
  portrait: boolean
  /** Inside of a room. */
  W: number; H: number; D: number
  wall: number; radius: number
  /** Height of the block below a room. Its front carries the text. */
  slab: number
  pitch: number
  /** How many units the camera sees from top to bottom. */
  viewH: number
  /** Screen pixels per unit at the front of the tower. */
  ppu: number
  rooms: number
}

/** The rooms have one size for wide screens and one for tall ones, because their light is worked out ahead of time. */
export function measure(width: number, height: number): Layout {
  const aspect = width / height, portrait = aspect < 0.9
  const W = portrait ? 7.5 : 18, H = portrait ? 11 : 8.6, wall = portrait ? 0.45 : 0.7, slab = portrait ? 6.5 : 3.8
  const viewH = Math.max(portrait ? 19.5 : 13.6, (portrait ? 8.7 : 21.6) / aspect)
  return { portrait, W, H, D: portrait ? 6 : 7, wall, radius: portrait ? 1.1 : 1.5, slab, pitch: H + slab, viewH, ppu: height / viewH, rooms: 6 }
}

export const roomY = (l: Layout, i: number) => -i * l.pitch
/** What the camera looks at while it rests in room i. */
export const viewY = (l: Layout, i: number) => roomY(l, i) + (l.H - l.slab) / 2 + (l.portrait ? 0.75 : 0.45)

export const C = {
  ink: 0x2a1c15, charcoal: 0x3b3735, shell: 0x211c1a, cream: 0xf3f1ef, clay: 0xbc5c31, peach: 0xe39a70,
  top: 0xf7a06b, bottom: 0xc9552a, plum: 0x6b4a50, navy: 0x25242f, hot: 0xff4335,
}

export const clamp01 = (v: number) => Math.min(1, Math.max(0, v))
export const mix = (a: number, b: number, t: number) => a + (b - a) * t
export const ease = (t: number) => { t = clamp01(t); return t * t * t * (t * (t * 6 - 15) + 10) }
export const ramp = (v: number, a: number, b: number) => clamp01((v - a) / (b - a))
export const damp = (a: number, b: number, k: number, dt: number) => mix(a, b, 1 - Math.exp(-k * dt))

/** A value that follows its target like jelly. */
export class Spring {
  v = 0
  constructor(public x: number, public k = 170, public c = 13) {}
  step(target: number, dt: number) {
    const n = Math.max(1, Math.ceil(dt / 0.008)), h = dt / n
    for (let i = 0; i < n; i++) { this.v += (this.k * (target - this.x) - this.c * this.v) * h; this.x += this.v * h }
    return this.x
  }
}
