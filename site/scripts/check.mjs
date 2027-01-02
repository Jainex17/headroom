// Drives the page like a visitor and checks what happens. Usage: node scripts/check.mjs <url>
import { chromium } from 'playwright-core'
import fs from 'node:fs'
import os from 'node:os'
const url = process.argv[2], dir = `${os.homedir()}/Library/Caches/ms-playwright/`, build = fs.readdirSync(dir).filter(d => d.startsWith('chromium_headless_shell')).at(-1)
const open = (...args) => chromium.launch({ executablePath: `${dir}${build}/chrome-headless-shell-mac-arm64/chrome-headless-shell`, args })
const gpu = await open('--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist')
let bad = 0
const ok = (name, pass, more = '') => { if (!pass) bad++; console.log(pass ? 'ok  ' : 'FAIL', name, more) }
const page = async (browser, o = {}) => {
  const p = await (await browser.newContext({ viewport: { width: 1440, height: 900 }, ...o })).newPage()
  p.on('pageerror', e => ok('no page error', false, e.message)); p.on('console', m => m.type() === 'error' && ok('no console error', false, m.text().slice(0, 300)))
  await p.goto(url + '#test'); await p.waitForSelector('html.ready', { timeout: 20000 }); await p.waitForFunction(() => !window.lab || lab.finale(), null, { timeout: 20000 })
  return p
}
const jump = (p, i, f = 0.5) => p.evaluate(([i, f]) => lab.jump(lab.STARTS[i] + lab.REST[i] * f), [i, f])

// Smoothness first and alone, because other pages would share the GPU.
{
  const p = await page(gpu, { deviceScaleFactor: 2 })
  await p.waitForTimeout(600)
  const r = await p.evaluate(async () => {
    const gaps = [], from = performance.now(), T = 12000; let last = from, where = []
    await new Promise(done => { const f = t => { const d = t - last; gaps.push(d); if (d > 50) where.push(`${Math.round(d)}ms at ${(scrollY / innerHeight).toFixed(1)}`); last = t; const k = (t - from) / T; scrollTo(0, k * lab.LENGTH * innerHeight); k < 1 ? requestAnimationFrame(f) : done() }; requestAnimationFrame(f) })
    gaps.sort((a, b) => a - b)
    return { median: gaps[gaps.length >> 1], p95: gaps[Math.floor(gaps.length * 0.95)], worst: gaps.at(-1), where, share: lab.stage.share }
  })
  ok('smooth scroll through the page', r.median < 20 && r.p95 < 36 && r.worst < 120, JSON.stringify(r)); await p.close()
}
await Promise.all([
  (async () => {
    const p = await page(gpu)
    const hero = () => p.evaluate(() => lab.rooms()[0].buddy.height.x)
    await p.mouse.move(700, 880); await p.waitForTimeout(900); const low = await hero()
    await p.mouse.move(700, 8); await p.waitForTimeout(900); const high = await hero()
    ok('the pointer makes Buddy grow', high > low * 2, `${low.toFixed(1)} to ${high.toFixed(1)}`)
    ok('a squeezed Buddy shuts its eyes', await p.evaluate(() => lab.rooms()[0].buddy.mood) === 'squeezed')
    await jump(p, 3); await p.waitForTimeout(3600)
    const used = () => p.evaluate(() => lab.rooms()[3].used)
    const a = await used(); await p.click('[data-do="3"]'); await p.waitForTimeout(300); const b = await used()
    ok('the button quits the biggest app', a - b > 0.14, `${a.toFixed(2)} to ${b.toFixed(2)}, says "${await p.textContent('#say')}"`)
    // Blocks jump when one goes, so give them time to settle before each click.
    let hits = 0, hand = 0
    for (let k = 0; k < 3; k++) {
      await p.waitForTimeout(1100)
      const spot = await p.evaluate(() => { const r = lab.rooms()[3], m = r.blocks.filter(b => b.body).sort((x, y) => y.mesh.position.z - x.mesh.position.z)[0].mesh, v = m.getWorldPosition(m.position.clone()).project(lab.stage.camera); return [(v.x + 1) / 2 * innerWidth, (1 - v.y) / 2 * innerHeight] })
      const was = await p.evaluate(() => lab.rooms()[3].blocks.filter(b => b.body).length)
      await p.mouse.move(...spot); await p.waitForTimeout(120); if (await p.evaluate(() => document.body.style.cursor) === 'pointer') hand++
      await p.mouse.click(...spot); await p.waitForTimeout(60); if (await p.evaluate(() => lab.rooms()[3].blocks.filter(b => b.body).length) < was) hits++
    }
    ok('the pointer shows a block can be clicked', hand === 3, `${hand} of 3`); ok('a click quits a block', hits === 3, `${hits} of 3`)
    await p.close()
  })(),
  (async () => {
    const p = await page(gpu, { permissions: ['clipboard-read', 'clipboard-write'] })
    await jump(p, 1); await p.waitForTimeout(1800)
    const open = () => p.evaluate(() => lab.rooms()[1].panels.every(x => x.a.x < 0.1))
    ok('the windows swing up', await open()); await p.click('[data-do="1"]'); await p.waitForTimeout(1800); ok('the button folds them away', !(await open()))
    await p.keyboard.press('Alt+Space'); await p.waitForTimeout(1800); ok('the real shortcut opens them', await open())
    await jump(p, 5); await p.waitForTimeout(600); await p.click('[data-do="5"]'); await p.waitForTimeout(500); ok('the cup lets Buddy sleep', await p.evaluate(() => lab.rooms()[5].buddy.mood) === 'asleep')
    await p.click('header .go'); await p.waitForFunction(() => document.querySelector('#install').classList.contains('on'), null, { timeout: 9000 }); await p.waitForTimeout(1200)
    ok('the last scene shows only the Mac', await p.evaluate(() => lab.rooms().length === 6 && lab.rooms().every(r => !r.visible)))
    ok('a page at rest is as sharp as the screen', await p.evaluate(() => lab.stage.renderer.getPixelRatio() === Math.min(2, devicePixelRatio)))
    await p.click('#copy'); ok('copy gives the command', (await p.evaluate(() => navigator.clipboard.readText())) === 'git clone https://github.com/Jainex17/headroom.git && cd headroom && ./scripts/install.sh')
    const heard = () => p.evaluate(() => lab.sound.state)
    ok('the page is silent and loads no sound at first', (await heard()).audio === 'none' && await p.evaluate(() => !performance.getEntriesByType('resource').some(r => r.name.includes('/sound/'))))
    await p.click('#sound'); await p.waitForFunction(() => lab.sound.state.files === lab.sound.state.all && lab.sound.state.song > 0, null, { timeout: 8000 }).catch(() => {}); const one = await heard()
    ok('every sound file loads', one.files === one.all, `${one.files} of ${one.all}`)
    for (const [i, f] of [[0, 0], [1, 0.5], [2, 0.5], [3, 0.5], [4, 0.9], [5, 0.5], [6, 1]]) { await jump(p, i, f); await p.waitForTimeout(450) }
    const two = await heard(); ok('the music plays', two.audio === 'running' && two.song > one.song + 1, `${one.song.toFixed(1)} to ${two.song.toFixed(1)} s`)
    await p.click('#sound'); await p.waitForTimeout(800); ok('the button stops it again', (await heard()).audio === 'suspended')
    await p.click('.brand'); await p.waitForFunction(() => scrollY < 5, null, { timeout: 9000 }); ok('the logo goes back up', true)
    for (let i = 0; i < 6; i++) await p.keyboard.press('Tab')
    await p.waitForTimeout(300); const f = await p.evaluate(() => [document.activeElement.textContent, scrollY / innerHeight]); ok('the keyboard moves the camera', f[1] > 1, f.join(', '))
    await p.close()
  })(),
  (async () => {
    const p = await page(gpu, { reducedMotion: 'reduce' })
    await p.click('header .go'); await p.waitForTimeout(600); ok('reduced motion jumps to the end', await p.evaluate(() => document.querySelector('#install').classList.contains('on')))
    await p.setViewportSize({ width: 820, height: 1180 }); await p.waitForTimeout(900); ok('a new size builds a new tower', await p.evaluate(() => document.documentElement.classList.contains('portrait')))
    await p.close()
  })(),
  (async () => {
    const flat = await open('--disable-gpu', '--disable-3d-apis'), p = await page(flat)
    ok('without WebGL there is a normal page', await p.evaluate(() => !document.documentElement.classList.contains('solid') && getComputedStyle(document.querySelector('.plain')).display !== 'none' && document.querySelector('h1').getBoundingClientRect().height > 20))
    await p.screenshot({ path: process.argv[3] ?? '/tmp/headroom-flat.jpg', type: 'jpeg', quality: 70 }); await flat.close()
  })(),
])
await gpu.close()
console.log(bad ? `${bad} failed` : 'all passed'); process.exit(bad ? 1 : 0)
