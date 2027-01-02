// Times a first visit: nothing cached, every shader new. Usage: node scripts/load.mjs <url> [folder for pictures]
import { chromium } from 'playwright-core'
import fs from 'node:fs'
import os from 'node:os'
const [url, out] = process.argv.slice(2), dir = `${os.homedir()}/Library/Caches/ms-playwright/`, build = fs.readdirSync(dir).filter(d => d.startsWith('chromium_headless_shell')).at(-1)
const nets = { 'full speed': null, '4G phone': { latency: 90, down: 9e6, cpu: 4 } }
for (const [name, net] of Object.entries(nets)) {
  const b = await chromium.launch({ executablePath: `${dir}${build}/chrome-headless-shell-mac-arm64/chrome-headless-shell`, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist'] })
  const p = await (await b.newContext(net ? { viewport: { width: 390, height: 844 }, deviceScaleFactor: 3, hasTouch: true, isMobile: true } : { viewport: { width: 1512, height: 860 }, deviceScaleFactor: 2 })).newPage(), cdp = await p.context().newCDPSession(p)
  await cdp.send('Network.enable')
  if (net) { await cdp.send('Network.emulateNetworkConditions', { offline: false, latency: net.latency, downloadThroughput: net.down / 8, uploadThroughput: 2e5 }); await cdp.send('Emulation.setCPUThrottlingRate', { rate: net.cpu }) }
  await p.addInitScript(() => {
    const r = Math.random(), P = WebGL2RenderingContext.prototype, src = P.shaderSource
    window.long = []; new PerformanceObserver(l => l.getEntries().forEach(e => long.push(`${Math.round(e.startTime)}+${Math.round(e.duration)}`))).observe({ type: 'longtask', buffered: true })
    P.shaderSource = function (s, t) { const i = t.lastIndexOf('}'), frag = /pc_fragColor/.test(t); return src.call(this, s, t.slice(0, i) + (frag ? `pc_fragColor.r += ${(r * 1e-6).toFixed(12)};` : /gl_Position/.test(t) ? `gl_Position.x += ${(r * 1e-6).toFixed(12)};` : '') + '}') }
    new MutationObserver((_, o) => { const c = document.documentElement?.classList; if (c?.contains('ready')) { window.readyAt = performance.now(); o.disconnect() } }).observe(document, { attributes: true, subtree: true, attributeFilter: ['class'] })
  })
  const shots = []
  await p.goto(url + '#test', { waitUntil: 'commit' })
  if (out) for (const ms of [250, 600]) { await p.waitForTimeout(ms); shots.push(ms) ; await p.screenshot({ path: `${out}/${name.replace(' ', '-')}-${ms}.jpg`, type: 'jpeg', quality: 60 }).catch(() => {}) }
  await p.waitForFunction(() => window.readyAt, null, { timeout: 60000 }); await p.waitForFunction(() => window.lab?.finale(), null, { timeout: 60000 })
  console.log(name, await p.evaluate(() => JSON.stringify({
    html: Math.round(performance.getEntriesByType('navigation')[0].responseEnd), firstPaint: Math.round(performance.getEntriesByName('first-contentful-paint')[0]?.startTime ?? -1), scene: Math.round(readyAt), everything: Math.round(performance.now()), long: long.join(' '),
    files: performance.getEntriesByType('resource').map(r => `${r.name.split('/').pop().slice(0, 22)} ${Math.round(r.startTime)}-${Math.round(r.responseEnd)} ${Math.round(r.encodedBodySize / 1024)}K`) }, null, 1)))
  await b.close()
}
