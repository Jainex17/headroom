import * as T from 'three'
import { FontLoader } from 'three/examples/jsm/loaders/FontLoader.js'
import { TextGeometry } from 'three/examples/jsm/geometries/TextGeometry.js'
import rubik from './rubik.json'
import { mesh } from './shapes'

const font = new FontLoader().parse(rubik as never)
const cache = new Map<string, T.BufferGeometry>()
function glyph(c: string) {
  let g = cache.get(c)
  if (!g) {
    g = new TextGeometry(c, { font, size: 1, depth: 0.22, curveSegments: 9, bevelEnabled: true, bevelSize: 0.022, bevelThickness: 0.03, bevelSegments: 3 })
    g.userData.shared = true; cache.set(c, g)
  }
  return g
}
/** Makes the numbers before they are needed, because each new letter takes a moment. */
export const warmDigits = () => { for (const c of '0123456789%.') glyph(c) }
const advance = (c: string) => ((rubik.glyphs as Record<string, { ha: number }>)[c]?.ha ?? 500) / rubik.resolution * 1.02

/** Solid letters. Changing the text only swaps the glyphs. */
export class Label extends T.Group {
  private now = ''
  private row = new T.Group()
  width = 0
  constructor(text: string, public size: number, public mat: T.Material, public align: 'left' | 'center' | 'right' = 'left') { super(); this.add(this.row); this.set(text) }
  set(text: string) {
    if (text === this.now) return
    this.now = text; this.row.clear()
    let x = 0
    for (const c of text) {
      if (c !== ' ') this.row.add(mesh(glyph(c), this.mat, x))
      x += advance(c)
    }
    this.width = x * this.size
    this.row.scale.setScalar(this.size)
    this.row.position.x = this.align === 'left' ? 0 : this.align === 'center' ? -this.width / 2 : -this.width
  }
}
