// Films the page for a post, one frame at a time, so it is smooth on any machine. Usage: node scripts/film.mjs <url> <wide|tall> <out folder> [pictures only, every n-th second]
// Writes <shape>-silent.mp4 and <shape>-noises.json. scripts/mix.py adds the sound.
import { chromium } from 'playwright-core'
import { spawn } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
const [url, shape, out, peek] = process.argv.slice(2), tall = shape === 'tall', FPS = 60
fs.mkdirSync(out, { recursive: true })
const dir = `${os.homedir()}/Library/Caches/ms-playwright/`, build = fs.readdirSync(dir).filter(d => d.startsWith('chromium_headless_shell')).at(-1)
const b = await chromium.launch({ executablePath: `${dir}${build}/chrome-headless-shell-mac-arm64/chrome-headless-shell`, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist'] })
const p = await (await b.newContext(tall ? { viewport: { width: 432, height: 768 }, deviceScaleFactor: 2.5, hasTouch: true, isMobile: true } : { viewport: { width: 1440, height: 810 }, deviceScaleFactor: 4 / 3 })).newPage()
p.on('pageerror', e => console.log('PAGE ERROR', e.message))
// The clock of the page only moves when the film asks for the next frame.
await p.addInitScript(() => {
  const real = performance.now.bind(performance), go = requestAnimationFrame.bind(window); let held = null, queue = []
  performance.now = () => held ?? real()
  window.requestAnimationFrame = f => held === null ? go(f) : queue.push(f)
  window.film = { hold() { held = real() }, next(ms) { held += ms; const q = queue; queue = []; q.forEach(f => f(held)) } }
})
await p.goto(url + '#test'); await p.waitForFunction(() => window.lab?.finale(), null, { timeout: 40000 }); await p.waitForTimeout(900)
await p.evaluate(tall => {
  const L = lab, R = L.STARTS, rest = L.REST, ease = t => { t = Math.min(1, Math.max(0, t)); return t * t * (3 - 2 * t) }, W = innerWidth, H = innerHeight
  const at = (i, f) => R[i] + rest[i] * f
  // [time, place of the page]. Between two entries the page glides.
  const ride = [[0, 0], [4.3, 0], [5.4, at(1, .25)], [8, at(1, .6)], [9.1, at(2, .25)], [11.7, at(2, .8)], [12.8, at(3, .25)], [17.2, at(3, .7)], [18.1, at(4, .06)], [21.6, at(4, .97)], [22.6, at(5, .25)], [25.4, at(5, .6)], [26.4, at(6, .04)], [30, at(6, 1)], [33, at(6, 1)]]
  // The pointer: [time, x, y] as shares of the screen.
  const path = [[0, .5, .93], [.7, .5, .93], [2.1, .56, .04], [2.9, .56, .04], [3.9, .52, .55], [5.4, .6, .7], [9, .4, .55], [13, .5, .6], [18, .7, .8], [22.6, .6, .7], [27, .8, .9], [33, .8, .9]]
  const along = (list, t) => { let k = list.findIndex(e => e[0] > t); if (k < 1) return k ? list.at(-1).slice(1) : list[0].slice(1); const a = list[k - 1], c = list[k], f = ease((t - a[0]) / (c[0] - a[0])); return a.slice(1).map((v, j) => v + (c[j + 1] - v) * f) }
  const V = L.stage.camera.position.constructor, place = o => { const v = o.getWorldPosition(new V()).project(L.stage.camera); return [(v.x + 1) / 2 * W, (1 - v.y) / 2 * H] }
  const biggest = () => { const r = L.rooms()[3]; for (const k of r.blocks.filter(k => k.body).sort((a, c) => c.gb - a.gb)) { const [x, y] = place(k.mesh); L.pointer.set(x / W * 2 - 1, 1 - y / H * 2); const ray = { }; void ray; if (document.elementFromPoint(x, y)?.closest('a,button') || y > H * .7 || y < 60) continue; return [x, y] } }
  const wheel = () => place(L.rooms()[2].buddy), cup = () => place(L.rooms()[5].cup), body = () => place(L.rooms()[0].buddy)
  const presses = [...(tall ? [[1.5, body]] : []), [10, wheel], [10.7, wheel], [15, biggest], [15.7, biggest], [16.4, biggest], [24, cup]]
  const cursor = document.createElement('div'); cursor.style.cssText = `position:fixed;left:0;top:0;z-index:9;pointer-events:none;${tall ? 'width:46px;height:46px;margin:-23px;border-radius:50%;background:#fff6;border:2px solid #fffc;opacity:0' : 'width:30px;height:30px;filter:drop-shadow(0 2px 3px #0007)'}`
  if (!tall) cursor.innerHTML = '<svg viewBox="0 0 24 24" width="30" height="30"><path d="M4 2.2v17.2l4.5-4.2 2.9 6.6 3.2-1.4-2.9-6.4h6.3z" fill="#151212" stroke="#fff" stroke-width="1.5" stroke-linejoin="round"/></svg>'
  const tag = document.createElement('div'); tag.textContent = 'headroom-mac.pages.dev'; tag.style.cssText = `position:fixed;z-index:8;left:50%;${tall ? 'top:14px' : 'bottom:26px'};transform:translateX(-50%);padding:13px 26px;border-radius:99px;background:#1f1c1bf2;color:#f3f1ef;font:700 ${tall ? 17 : 21}px "Rubik Variable";box-shadow:inset 0 1px #ffffff1f,0 8px 26px #1d0d0666;opacity:0;white-space:nowrap`
  document.body.append(cursor, tag)
  const noises = [], last = {}
  let t = 0, done = 0, aim = null, hand = [W / 2, H * .9]
  L.sound.play = (noise, size = .5, gap = .05) => { if (t - (last[noise] ?? -9) < gap) return; last[noise] = t; noises.push([+t.toFixed(4), noise, +size.toFixed(3)]) }
  const move = (x, y) => dispatchEvent(new PointerEvent('pointermove', { clientX: x, clientY: y }))
  film.hold(); film.length = 33; film.noises = noises
  film.frame = dt => {
    t += dt
    scrollTo({ top: along(ride, t)[0] * H, behavior: 'instant' })
    const next = presses[done], [px, py] = along(path, t); let goal = [px * W, py * H], press = 1
    if (next && t > next[0] - .5) { aim = next[1]() ?? aim; if (aim) goal = aim }
    else if (done && t < presses[done - 1][0] + .25 && aim) goal = aim
    const k = 1 - Math.exp(-dt * (aim && goal === aim ? 11 : 14)); hand = hand.map((v, j) => v + (goal[j] - v) * k)
    if (next && t >= next[0]) { done++; const [x, y] = tall && aim ? aim : hand; move(x, y); document.body.dispatchEvent(new MouseEvent('click', { clientX: x, clientY: y, bubbles: true })) }
    const ago = done ? t - presses[done - 1][0] : 9, soon = next ? next[0] - t : 9; if (ago < .18) press = .82 + ago
    if (!tall) move(...hand)
    cursor.style.transform = `translate(${hand[0]}px,${hand[1]}px) scale(${press})`
    cursor.style.opacity = tall ? String(Math.max(0, soon < .3 ? 1 - soon / .3 : ago < .45 ? 1 - ago / .45 : 0)) : String(1 - ease((t - 26.4) / .5))
    tag.style.opacity = ease((t - 30.3) / .5)
    // On a phone the address takes the place of the menu.
    if (tall) document.querySelector('header').style.opacity = 1 - ease((t - 30) / .4)
    film.next(dt * 1000)
  }
}, tall)
const { length } = await p.evaluate(() => ({ length: film.length })), frames = Math.round(length * FPS)
const shot = () => p.screenshot({ type: 'jpeg', quality: peek ? 70 : 95 })
if (peek) {
  for (let n = 0; n < frames; n++) { await p.evaluate(dt => film.frame(dt), 1 / FPS); if (n % Math.round(+peek * FPS) === Math.round(Math.min(.6, +peek / 2) * FPS)) fs.writeFileSync(`${out}/${shape}-${String(Math.round(n / FPS * 10)).padStart(3, '0')}.jpg`, await shot()) }
} else {
  const ff = spawn('ffmpeg', ['-v', 'error', '-y', '-f', 'image2pipe', '-framerate', String(FPS), '-c:v', 'mjpeg', '-i', '-', '-c:v', 'libx264', '-preset', 'medium', '-crf', '17', '-pix_fmt', 'yuv420p', '-vf', 'scale=in_color_matrix=bt601:out_color_matrix=bt709:in_range=full:out_range=tv,format=yuv420p', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-colorspace', 'bt709', `${out}/${shape}-silent.mp4`], { stdio: ['pipe', 'inherit', 'inherit'] }), started = Date.now()
  for (let n = 0; n < frames; n++) {
    await p.evaluate(dt => film.frame(dt), 1 / FPS)
    if (!ff.stdin.write(await shot())) await new Promise(r => ff.stdin.once('drain', r))
    if (n % 300 === 299) console.log(`${shape} ${n + 1} of ${frames}, ${Math.round((Date.now() - started) / 1000)} s`)
  }
  ff.stdin.end(); await new Promise(r => ff.on('close', r))
}
fs.writeFileSync(`${out}/${shape}-noises.json`, JSON.stringify({ length, noises: await p.evaluate(() => film.noises) })); await b.close()
