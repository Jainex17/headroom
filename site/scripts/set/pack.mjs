// Packs the rooms for the web and copies the scans they use. Usage: node scripts/set/pack.mjs <folder with glb> <folder with pictures>
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
const [glb, tex] = process.argv.slice(2), to = 'public/set', used = new Set(['oak'])
fs.mkdirSync(to, { recursive: true })
for (const f of fs.readdirSync(glb).filter(f => f.endsWith('.glb'))) {
  const b = fs.readFileSync(`${glb}/${f}`), json = JSON.parse(b.subarray(20, 20 + b.readUInt32LE(12)))
  for (const m of json.materials) { const [kind, , file] = m.name.replace(/\.\d+$/, '').split(':'); used.add(kind === 'prop' ? file : kind) }
  execFileSync('node_modules/.bin/gltfpack', ['-i', `${glb}/${f}`, '-o', `${to}/${f}`, '-cc', '-km', '-kv', '-vtf', '-vp', '14', '-vn', '8', '-vt', '12', '-vc', '12'], { stdio: ['ignore', 'ignore', 'inherit'] })
}
for (const n of used) for (const k of ['', '-n', '-r']) if (fs.existsSync(`${tex}/${n}${k}.webp`)) fs.copyFileSync(`${tex}/${n}${k}.webp`, `${to}/${n}${k}.webp`)
let sum = 0; for (const f of fs.readdirSync(to)) { const s = fs.statSync(`${to}/${f}`).size; sum += s; if (f.endsWith('.glb')) console.log(f, Math.round(s / 1024), 'KB') }
console.log('all', Math.round(sum / 1024), 'KB')
