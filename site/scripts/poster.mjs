// Takes the picture that shows until the scene is ready. Run it again after a change to the first room. Usage: node scripts/poster.mjs <url>
import { chromium } from 'playwright-core'
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
const dir = `${os.homedir()}/Library/Caches/ms-playwright/`, build = fs.readdirSync(dir).filter(d => d.startsWith('chromium_headless_shell')).at(-1)
const b = await chromium.launch({ executablePath: `${dir}${build}/chrome-headless-shell-mac-arm64/chrome-headless-shell`, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist'] })
await Promise.all(Object.entries({ wide: [2160, 900, 1, false], square: [1180, 1290, 1, false], tall: [700, 790, 2, true] }).map(async ([name, [width, height, deviceScaleFactor, touch]]) => {
  const p = await (await b.newContext({ viewport: { width, height }, deviceScaleFactor, hasTouch: touch, isMobile: touch })).newPage()
  // The page stops after its first pictures, so the poster is the moment at which the scene takes over.
  await p.addInitScript(() => { const go = requestAnimationFrame.bind(window); let n = 0; window.requestAnimationFrame = f => go(t => { if (!window.lab?.rooms().length || n++ < 3) f(t) }) })
  await p.goto(process.argv[2] + '#test'); await p.waitForSelector('html.ready'); await p.addStyleTag({ content: 'header, .print, .poster { display: none !important } canvas { transition: none !important }' }); await p.waitForTimeout(500)
  const png = `${os.tmpdir()}/poster-${name}.png`; await p.screenshot({ path: png })
  execFileSync('ffmpeg', ['-v', 'error', '-y', '-i', png, '-c:v', 'libwebp', '-quality', '80', `public/poster/${name}.webp`]); fs.unlinkSync(png)
}))
await b.close()
