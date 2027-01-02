// Takes pictures of the page at scroll positions. Usage: node scripts/shoot.mjs <out> <wide|tall|both> [name=screens ...]
// The position is in screens from the top. "c1.5" means chapter 1, half way through its rest.
import { chromium } from 'playwright-core'
import fs from 'node:fs'
import os from 'node:os'
const [out, shape, ...list] = process.argv.slice(2)
fs.mkdirSync(out, { recursive: true })
const dir = `${os.homedir()}/Library/Caches/ms-playwright/`, build = fs.readdirSync(dir).filter(d => d.startsWith('chromium_headless_shell')).at(-1)
const browser = await chromium.launch({ executablePath: `${dir}${build}/chrome-headless-shell-mac-arm64/chrome-headless-shell`, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist'] })
const sizes = { laptop: { viewport: { width: 1280, height: 680 } }, tablet: { viewport: { width: 820, height: 1180 } }, big: { viewport: { width: 1920, height: 1080 } }, wide: { viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 }, tall: { viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true } }
// Two pages per size share the stops.
const half = Math.ceil(list.length / 2), parts = process.env.FPS || list.length < 2 ? [list] : [list.slice(0, half), list.slice(half)]
const jobs = (shape === 'both' ? ['wide', 'tall'] : [shape]).flatMap(k => parts.map(p => [k, p]))
await Promise.all(jobs.map(async ([k, list]) => {
  const page = await (await browser.newContext(sizes[k])).newPage()
  page.on('console', m => ['error', 'warning'].includes(m.type()) && console.log(k, m.type(), m.text().slice(0, 600)))
  page.on('pageerror', e => console.log(k, 'PAGE ERROR', e.stack?.slice(0, 600)))
  const t = Date.now()
  await page.goto(process.env.URL ?? 'http://localhost:5199/#test')
  await page.waitForSelector('html.ready', { timeout: 30000 }).catch(() => console.log('never ready'))
  await page.waitForFunction(() => window.lab?.finale(), null, { timeout: 20000 })
  console.log(k, 'ready in', Date.now() - t, 'ms')
  for (const item of list) {
    const [name, pos, wait = '700', mouse] = item.split('=')
    const s = await page.evaluate(p => { const l = window.lab, c = p.match(/^c(\d)(?:\.(\d+))?$/); const s = c ? l.STARTS[+c[1]] + l.REST[+c[1]] * +('0.' + (c[2] ?? '0')) : +p; l.jump(s); return s }, pos)
    if (mouse) { const [x, y] = mouse.split(',').map(Number); await page.mouse.move(x * sizes[k].viewport.width, y * sizes[k].viewport.height) }
    await page.waitForTimeout(+wait)
    await page.screenshot({ path: `${out}/${k}-${name}.jpg`, type: 'jpeg', quality: 80 })
    void s
  }
  // Only on its own, because two pages at once share the GPU.
  if (process.env.FPS) { const fps = await page.evaluate(() => new Promise(r => { let n = 0; const a = performance.now(); const f = () => { n++; performance.now() - a > 1000 ? r(n) : requestAnimationFrame(f) }; f() }))
  console.log(k, 'frames in a second at the last stop:', fps, 'share', await page.evaluate(() => window.lab.stage.share)) }
  await page.close()
}))
await browser.close()
