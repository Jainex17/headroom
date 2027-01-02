// Shows which functions take the time while the page opens. Usage: node scripts/profile.mjs <url>
import { chromium } from 'playwright-core'
import fs from 'node:fs'
import os from 'node:os'
const dir = `${os.homedir()}/Library/Caches/ms-playwright/`, build = fs.readdirSync(dir).filter(d => d.startsWith('chromium_headless_shell')).at(-1)
const b = await chromium.launch({ executablePath: `${dir}${build}/chrome-headless-shell-mac-arm64/chrome-headless-shell`, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist'] })
const p = await (await b.newContext({ viewport: { width: 1512, height: 860 }, deviceScaleFactor: 2 })).newPage(), cdp = await p.context().newCDPSession(p)
await cdp.send('Profiler.enable'); await cdp.send('Profiler.setSamplingInterval', { interval: 250 }); await cdp.send('Profiler.start')
await p.goto(process.argv[2] + '#test'); await p.waitForSelector('html.ready')
const { profile } = await cdp.send('Profiler.stop'), by = new Map(profile.nodes.map(n => [n.id, n])), self = new Map(), total = new Map(), up = new Map()
for (const n of profile.nodes) for (const c of n.children ?? []) up.set(c, n.id)
profile.samples.forEach((id, i) => {
  const ms = profile.timeDeltas[i] / 1000, seen = new Set(), name = n => `${n.callFrame.functionName || '?'} ${n.callFrame.url.split('/').pop()}:${n.callFrame.lineNumber + 1}:${n.callFrame.columnNumber}`
  self.set(name(by.get(id)), (self.get(name(by.get(id))) ?? 0) + ms)
  for (let k = id; k; k = up.get(k)) { const f = name(by.get(k)); if (!seen.has(f)) { seen.add(f); total.set(f, (total.get(f) ?? 0) + ms) } }
})
const top = (m, n) => [...m].sort((a, b) => b[1] - a[1]).slice(0, n).map(([k, v]) => `${v.toFixed(0).padStart(5)} ms  ${k}`).join('\n')
console.log('SELF\n' + top(self, 14) + '\nTOTAL\n' + top(total, 34)); await b.close()
