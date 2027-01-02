// Measures a cold start and the cost of a frame in each room. Usage: node scripts/perf.mjs <url> [width height scale]
import { chromium } from 'playwright-core'
import fs from 'node:fs'
import os from 'node:os'
const [url, w = 1512, h = 860, scale = 2] = process.argv.slice(2), dir = `${os.homedir()}/Library/Caches/ms-playwright/`, build = fs.readdirSync(dir).filter(d => d.startsWith('chromium_headless_shell')).at(-1)
const b = await chromium.launch({ executablePath: `${dir}${build}/chrome-headless-shell-mac-arm64/chrome-headless-shell`, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist'] })
const p = await (await b.newContext({ viewport: { width: +w, height: +h }, deviceScaleFactor: +scale })).newPage()
// macOS keeps compiled shaders. A tiny random number in each one makes them all new, as for a first visitor.
await p.addInitScript(() => {
  const r = Math.random(), P = WebGL2RenderingContext.prototype, src = P.shaderSource
  window.programs = 0; window.long = []
  new PerformanceObserver(l => l.getEntries().forEach(e => long.push([Math.round(e.startTime), Math.round(e.duration)]))).observe({ type: 'longtask', buffered: true })
  const link = P.linkProgram; P.linkProgram = function (x) { window.programs++; return link.call(this, x) }
  P.shaderSource = function (s, t) { const i = t.lastIndexOf('}'), frag = /pc_fragColor/.test(t); return src.call(this, s, t.slice(0, i) + (frag ? `pc_fragColor.r += ${(r * 1e-6).toFixed(12)};` : /gl_Position/.test(t) ? `gl_Position.x += ${(r * 1e-6).toFixed(12)};` : '') + '}') }
})
await p.goto(url + '#test'); await p.waitForSelector('html.ready', { timeout: 60000 })
console.log('cold start', await p.evaluate(() => JSON.stringify({ paint: Math.round(performance.getEntriesByName('first-contentful-paint')[0]?.startTime), ready: Math.round(performance.now()), programs, long })))
await p.waitForFunction(() => lab.finale(), null, { timeout: 60000 }); console.log('all rooms after', await p.evaluate(() => Math.round(performance.now())), 'ms'); await p.waitForTimeout(600)
console.log('later', await p.evaluate(() => JSON.stringify({ programs, long: long.slice(-8) })))
for (let i = 0; i < 7; i++) console.log('room', i, await p.evaluate(async i => {
  const s = lab.stage; lab.jump(lab.STARTS[i] + lab.REST[i] * (i === 6 ? 1 : 0.5)); await new Promise(r => setTimeout(r, i ? 900 : 100))
  const gl = s.renderer.getContext(), px = new Uint8Array(4), done = () => gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px), run = (n, f) => { done(); const a = performance.now(); for (let k = 0; k < n; k++) { f(); done() } return +((performance.now() - a) / n).toFixed(1) }
  s.renderer.info.autoReset = false; s.renderer.info.reset(); const draw = s.draw ? () => s.draw(0.016) : () => s.composer.render(0.016); draw(); const { calls, triangles } = s.renderer.info.render; s.renderer.info.autoReset = true
  const size = s.renderer.getDrawingBufferSize(new (s.camera.position.constructor)()).toArray().slice(0, 2).join('x')
  return JSON.stringify({ frame: run(25, draw), calls, triangles, size, share: s.share })
}, i).catch(e => e.message.slice(0, 200)))
await b.close()
