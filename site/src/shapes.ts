import * as T from 'three'
import { scan } from './set'
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js'

export function clay(color: number, roughness = 0.62, extra: T.MeshStandardMaterialParameters = {}) {
  return new T.MeshStandardMaterial({ color, roughness, ...extra })
}

/** A soft dark spot where something touches the floor. It stands in for costly shading on the whole screen. */
let spot: T.Texture | undefined
export function contact(w: number, d: number, strength = 0.55) {
  spot ??= paint(64, 64, 1, c => { const g = c.createRadialGradient(32, 32, 6, 32, 32, 32); g.addColorStop(0, '#000'); g.addColorStop(0.45, '#0009'); g.addColorStop(1, '#0000'); c.fillStyle = g; c.fillRect(0, 0, 64, 64) })
  const m = new T.Mesh(new T.PlaneGeometry(w, d), new T.MeshBasicMaterial({ map: spot, color: 0x1a0c06, transparent: true, opacity: strength, depthWrite: false, polygonOffset: true, polygonOffsetFactor: -2 }))
  m.rotation.x = -Math.PI / 2; m.renderOrder = 1
  return m
}

/** Painted vinyl with a clear coat, for Buddy, the letters and a few things worth a close look. */
export const gloss = (color: number, roughness = 0.45, extra: T.MeshPhysicalMaterialParameters = {}) => new T.MeshPhysicalMaterial({ color, roughness, clearcoat: 0.55, clearcoatRoughness: 0.28, ...extra })

export function roundRect(w: number, h: number, r: number, x = -w / 2, y = -h / 2, path: T.Path = new T.Shape()) {
  r = Math.min(r, w / 2, h / 2)
  path.moveTo(x + r, y)
  path.lineTo(x + w - r, y); path.absarc(x + w - r, y + r, r, -Math.PI / 2, 0, false)
  path.lineTo(x + w, y + h - r); path.absarc(x + w - r, y + h - r, r, 0, Math.PI / 2, false)
  path.lineTo(x + r, y + h); path.absarc(x + r, y + h - r, r, Math.PI / 2, Math.PI, false)
  path.lineTo(x, y + r); path.absarc(x + r, y + r, r, Math.PI, Math.PI * 1.5, false)
  return path
}

export function mesh(geo: T.BufferGeometry, mat: T.Material | T.Material[], x = 0, y = 0, z = 0) {
  const m = new T.Mesh(geo, mat)
  m.position.set(x, y, z); m.castShadow = m.receiveShadow = true
  return m
}

export const box = (w: number, h: number, d: number, r = 0.15, seg = 4) => new RoundedBoxGeometry(w, h, d, seg, Math.min(r, w / 2, h / 2, d / 2))

/** A flat plate with round corners. `crop` is the part of the picture that shows, in pixels. */
export function plate(w: number, h: number, r: number, size?: [number, number], crop?: [number, number, number, number]) {
  const g = new T.ShapeGeometry(roundRect(w, h, r) as T.Shape, 10)
  const p = g.attributes.position, uv = g.attributes.uv
  for (let i = 0; i < p.count; i++) {
    let u = p.getX(i) / w + 0.5, v = p.getY(i) / h + 0.5
    if (size && crop) { u = (crop[0] + u * crop[2]) / size[0]; v = 1 - (crop[1] + (1 - v) * crop[3]) / size[1] }
    uv.setXY(i, u, v)
  }
  return g
}

/** Draws on a canvas and returns it as a texture. Sizes are in the units of the drawing. */
export function paint(w: number, h: number, scale: number, draw: (c: CanvasRenderingContext2D) => void) {
  const canvas = document.createElement('canvas')
  canvas.width = Math.round(w * scale); canvas.height = Math.round(h * scale)
  const c = canvas.getContext('2d')!
  c.scale(scale, scale); draw(c)
  const t = new T.CanvasTexture(canvas)
  t.colorSpace = T.SRGBColorSpace; t.anisotropy = 16
  return t
}

/** Painted wood: the color of the paint with the grain of the oak under it. */
export const wood = (color: number, roughness = 0.5, size = 1, bare = false) => new T.MeshPhysicalMaterial({ color, roughness, clearcoat: bare ? 0 : 0.35, clearcoatRoughness: 0.4, map: bare ? scan('oak', size) : null, normalMap: scan('oak-n', size), normalScale: new T.Vector2(0.55, 0.55) })
export const metal = (color: number, roughness = 0.35) => new T.MeshStandardMaterial({ color, roughness, metalness: 0.9 })

/** Lays the grain of the oak over a drawing. */
export function grain(c: CanvasRenderingContext2D, w: number, h: number, strength: number) {
  const t = scan('oak'); if (!t) return
  c.save(); c.globalCompositeOperation = 'overlay'; c.globalAlpha = strength; c.drawImage(t.image as CanvasImageSource, 0, 0, w, h); c.restore()
}
/** Text that looks cut into the surface. */
export function carved(c: CanvasRenderingContext2D, text: string, x: number, y: number, ink: string, depth = 0.7) {
  const a = c.globalAlpha; c.globalAlpha = a * 0.35; c.fillStyle = '#fff'; c.fillText(text, x, y + depth); c.globalAlpha = a * 0.4; c.fillStyle = '#000'; c.fillText(text, x, y - depth); c.globalAlpha = a; c.fillStyle = ink; c.fillText(text, x, y)
}
