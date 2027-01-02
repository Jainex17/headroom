// Turns Rubik ExtraBold into the JSON that three's FontLoader reads, with only the letters the scene uses.
import fs from 'node:fs'
import wawoff from 'wawoff2'
import * as ot from 'opentype.js'

const chars = ' 0123456789%.ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'
const woff2 = fs.readFileSync('node_modules/@fontsource/rubik/files/rubik-latin-800-normal.woff2')
const ttf = Buffer.from(await wawoff.decompress(woff2))
const parse = ot.parse ?? ot.default.parse
const font = parse(ttf.buffer.slice(ttf.byteOffset, ttf.byteOffset + ttf.byteLength))
const glyphs = {}
for (const c of new Set(chars)) {
  const g = font.charToGlyph(c)
  const out = []
  for (const k of g.path.commands) {
    if (k.type === 'M') out.push('m', k.x, k.y)
    if (k.type === 'L') out.push('l', k.x, k.y)
    if (k.type === 'Q') out.push('q', k.x, k.y, k.x1, k.y1)
    if (k.type === 'C') out.push('b', k.x, k.y, k.x1, k.y1, k.x2, k.y2)
  }
  glyphs[c] = { ha: g.advanceWidth, o: out.map(v => (typeof v === 'number' ? Math.round(v) : v)).join(' ') }
}
fs.writeFileSync('src/rubik.json', JSON.stringify({
  glyphs, familyName: 'Rubik', ascender: font.ascender, descender: font.descender,
  underlinePosition: 0, underlineThickness: 0, resolution: font.unitsPerEm,
  boundingBox: { xMin: 0, xMax: font.unitsPerEm, yMin: font.descender, yMax: font.ascender },
}))
