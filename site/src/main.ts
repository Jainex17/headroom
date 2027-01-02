import './style.css'
import * as T from 'three'
import { CSS3DObject } from 'three/examples/jsm/renderers/CSS3DRenderer.js'
import { type Layout, clamp01, damp, ease, measure, mix, ramp, roomY, viewY } from './layout'
import { Stage, type View } from './stage'
import type { Ctx, Room } from './rooms/room'
import { Hero } from './rooms/hero'
import { dress, scans } from './set'
import type { Memory } from './rooms/memory'
import type { Finale } from './rooms/finale'
import { sound } from './sound'

// How long the camera rests in each room and how long the way to the next one is, in screens.
const REST = [0.55, 1.1, 1.1, 1.1, 2.1, 1.2, 2.4], WAY = 1.05
const STARTS = REST.map((_, i) => REST.slice(0, i).reduce((a, b) => a + b + WAY, 0))
const LENGTH = STARTS[6] + REST[6]
const POSE: [yaw: number, pitch: number, zoom: number][] = [[0, 0.015, 1], [0.09, 0.13, 1.04], [-0.16, 0.03, 1.03], [0.13, 0.05, 1.03], [-0.1, 0.09, 1.03], [0.14, 0.03, 1.03], [0, 0, 1]]
// The sky goes from the warm end of the app's wallpaper to the dark end: [top, bottom, some of the folds, sun, fill].
const SKY = ([
  ['#f0a070', '#cf6b3b', '#f3b084', 3, 1.1], ['#e8935f', '#c0623a', '#f0a87c', 3, 1.25], ['#d0683f', '#93402a', '#dd8a5c', 2.5, 0.9], ['#b0664e', '#754240', '#c47e62', 2.9, 1.1],
  ['#94605a', '#5d4048', '#a8716a', 2.9, 1.15], ['#463a55', '#1d1d2b', '#5b4a66', 0.55, 0.5], ['#9a6250', '#4a3840', '#b07a62', 2.9, 1.1],
] as [string, string, string, number, number][]).map(([a, b, c, s, f]) => ({ a: new T.Color(a), b: new T.Color(b), c: new T.Color(c), s, f }))

const calm = matchMedia('(prefers-reduced-motion: reduce)').matches, touch = matchMedia('(hover: none)').matches
const root = document.documentElement
const sections = [...document.querySelectorAll<HTMLElement>('main > section')]
const say = document.querySelector<HTMLElement>('#say')!, logo = document.querySelector<SVGPathElement>('#logo-body')!

function start() {
  const stage = new Stage(document.querySelector('canvas')!)
  const spacer = document.createElement('div'); document.body.append(spacer)
  const prints = sections.map(s => { const o = new CSS3DObject(s); s.style.pointerEvents = 'none'; stage.cssScene.add(o); return o })
  let l: Layout, rooms: Room[] = [], finale: Finale | undefined, made = { w: 0, h: 0 }, job = 0
  // The pictures on the blocks carry text, so they need the font. The first room does not.
  const fonts = Promise.all(['500', '600', '700'].map(w => document.fonts.load(`${w} 20px "Rubik Variable"`, 'Ab'))).catch(() => {})
  const breathe = () => new Promise<void>(r => setTimeout(r, 0))

  // The last text hangs from its top edge, so its place depends on how tall it turns out.
  const settle = () => { if (!finale) return; const o = prints[6], s = finale.spot; o.position.set(s.x + s.w / 2, s.y - o.element.offsetHeight * o.scale.y / 2, s.z) }
  const drop = (o: T.Object3D) => { stage.scene.remove(o); o.traverse(c => { if (c instanceof T.Mesh && !c.geometry.userData.shared) c.geometry.dispose() }) }
  const still: Ctx = { t: 0, dt: 0.016, p: 0, near: 0, speed: 0, pointer: new T.Vector2(), ray: new T.Raycaster(), touch, calm }

  /** Builds the first room and returns. The others follow one by one while the page is already in use. */
  async function build() {
    const mine = ++job
    for (const o of [...rooms, finale]) if (o) drop(o)
    rooms = []; finale = undefined
    l = measure(innerWidth, innerHeight); made = { w: innerWidth, h: innerHeight }
    root.classList.toggle('portrait', l.portrait)
    // The text is printed on the block below each room, and the last one on the screen of the Mac.
    prints.slice(0, 6).forEach((o, i) => {
      o.element.style.width = `${(l.W - (l.portrait ? 0.3 : 0.2)) * l.ppu}px`; o.element.style.height = `${l.slab * l.ppu}px`
      o.scale.setScalar(1 / l.ppu); o.position.set(0, roomY(l, i) - l.slab / 2, l.D / 2 + 0.02)
    })
    stage.aim(view(0, 0))
    await scans('oak'); if (mine !== job) return
    const hero = new Hero(l); hero.update(still)
    await dress(hero, l, 0); if (mine !== job) return
    await Promise.all([stage.prepare(stage.scene), stage.prepare(hero)])
    if (mine !== job) return
    stage.scene.add(hero); rooms.push(hero)
    void rest(mine)
  }

  /** All rooms get their shaders at the same time, and open from top to bottom. */
  async function rest(mine: number) {
    const [{ LATER, Finale, warmDigits }] = await Promise.all([import('./rooms/later'), fonts])
    await breathe(); warmDigits()
    let chain = Promise.resolve()
    for (const make of LATER) {
      await breathe(); if (mine !== job) return
      const r = make(l); r.update(still)
      const done = dress(r, l, r.index).then(() => stage.prepare(r))
      chain = chain.then(() => done).then(() => { if (mine === job) { stage.scene.add(r); rooms.push(r) } })
    }
    await breathe(); if (mine !== job) return
    const f = new Finale(l, innerWidth / innerHeight)
    await Promise.all([stage.prepare(f), chain]); if (mine !== job) return
    const e = prints[6].element, ppu = innerHeight / f.to.h
    e.style.width = `${f.spot.w * ppu}px`; prints[6].scale.setScalar(1 / ppu)
    f.visible = false; stage.scene.add(f); finale = f; settle()
  }

  function resize() {
    spacer.style.height = `${(LENGTH + 1) * innerHeight}px`
    stage.resize()
    // Phones change the height when their toolbar hides. That needs no new tower.
    if (made.w !== innerWidth || Math.abs(made.h - innerHeight) > (touch ? 160 : 0)) return build()
  }

  const pointer = new T.Vector2(0, -0.3), ray = new T.Raycaster(), ground = new T.Vector2(0, -0.3)
  let at = scrollY / innerHeight, before = at, speed = 0, now = 0, here = 0

  /** Turns the scroll position into a room, the progress in it and the way to the next. */
  const locate = (s: number) => {
    let i = STARTS.filter(v => s >= v).length - 1; if (i < 0) i = 0
    return { i, p: clamp01((s - STARTS[i]) / REST[i]), go: i < 6 ? clamp01((s - STARTS[i] - REST[i]) / WAY) : 0 }
  }
  const pull = (p: number) => calm ? (p > 0.3 ? 1 : 0) : ease(ramp(p, 0.1, 0.84))

  function view(i: number, p: number): View {
    const [yaw, pitch, zoom] = POSE[i]
    if (i === 6) { const q = pull(p), v = finale!.view(q); return { ...v, z: l.D / 2, yaw: Math.sin(q * Math.PI) * 0.35, pitch: q * 0.06 + Math.sin(q * Math.PI) * 0.12 } }
    return { x: 0, y: viewY(l, i), z: l.D / 2, h: l.viewH * zoom, yaw: l.portrait ? yaw * 0.6 : yaw, pitch }
  }

  let active = 0, drawn = 0, looked = new T.Vector2(9, 9)
  function frame(ms: number) {
    requestAnimationFrame(frame)
    // 60 pictures a second are enough on fast screens too.
    // With nobody at the page half of that is enough, which keeps the Mac cool.
    const rest = (ms - active) / 1000
    if (ms - drawn < (rest > 4 ? 28 : 10) || !rooms.length) return
    drawn = ms
    const t = ms / 1000, dt = Math.min(0.05, Math.max(0.001, t - now)); now = t
    // The camera waits in front of rooms that are not there yet.
    const end = finale ? LENGTH : STARTS[rooms.length - 1] + REST[rooms.length - 1], goal = Math.min(end, clamp01(scrollY / innerHeight / LENGTH) * LENGTH)
    at = Math.min(at, end); at = calm || Math.abs(goal - at) < 1e-5 ? goal : damp(at, goal, 7, dt)
    if (Math.abs(goal - at) > 1e-3) active = ms
    speed = damp(speed, (at - before) / dt, 8, dt); before = at
    ground.lerp(pointer, 1 - Math.exp(-5 * dt))

    const { i, p, go } = locate(at), g = ease(go), j = Math.min(6, i + 1)
    here = go > 0.5 ? j : i
    const a = view(i, p), b = go ? view(j, 0) : a, q = i === 6 ? pull(p) : 0, sway = calm || touch ? 0 : 1 - q * 0.75
    const v: View = { x: mix(a.x, b.x, g), y: mix(a.y, b.y, g), z: a.z, h: mix(a.h, b.h, g) * (1 + Math.sin(g * Math.PI) * 0.05), yaw: mix(a.yaw, b.yaw, g) + ground.x * 0.05 * sway, pitch: mix(a.pitch, b.pitch, g) + ground.y * 0.025 * sway }
    stage.aim(v)

    const A = SKY[i], B = SKY[j], s = clamp01((g - 0.25) * 2)
    stage.sky.uniforms.a.value.lerpColors(A.a, B.a, s); stage.sky.uniforms.b.value.lerpColors(A.b, B.b, s)
    stage.sun.intensity = mix(A.s, B.s, s); stage.fill.intensity = mix(A.f, B.f, s) * 1.6;
    stage.sky.uniforms.c.value.lerpColors(A.c, B.c, s)
    // The folds stay with the tower. In the last scene the distance makes them calm.
    stage.backdrop(calm ? 0 : t, Math.max(v.y, viewY(l, 5) - l.pitch), 1 - q * 0.45)

    stage.camera.updateMatrixWorld(); ray.setFromCamera(pointer, stage.camera)
    const ctx: Ctx = { t, dt, p: 0, near: 0, speed: calm ? 0 : speed, pointer: ground, ray, touch, calm }
    let light = 0
    rooms.forEach((r, n) => {
      ctx.near = n === i ? 1 - g : n === j ? g : 0
      ctx.p = n < i ? 1 : n === i ? p : 0
      // Rooms out of sight rest, and the last scene is only the Mac.
      r.visible = Math.abs(n - here) < 2 && i < 6
      // Next door only the edge of the room is in view, never Buddy. Its fur is the most costly thing to draw.
      r.buddy.visible = ctx.near > 0
      if (ctx.near > 0 && i < 6) r.update(ctx)
      if (r.lamp && r.visible && ctx.near >= light) {
        light = ctx.near; stage.lamp.color.copy(r.lamp.color); stage.lamp.position.copy(r.lamp.position).y += r.position.y; stage.lamp.intensity = r.lamp.intensity; stage.lamp.distance = r.lamp.distance
      }
    })
    if (i === 6) stage.lamp.intensity = 0
    if (finale) {
      finale.visible = i >= 5
      ctx.near = 1; ctx.p = p
      if (finale.visible) finale.update(ctx, q)
    }
    prints[6].element.style.opacity = String(ramp(q, 0.8, 0.97)); prints[6].element.classList.toggle('on', q > 0.8)
    // Text that is nowhere near the screen would still be a huge layer for the browser.
    prints.forEach((o, n) => o.element.classList.toggle('parked', n === 6 ? q < 0.7 : Math.abs(n - here) > 1 || i === 6))

    sound.night(i === 5 ? 1 - g : j === 5 ? g : 0)

    const used = here === 0 ? (rooms[0] as Hero).used : here === 3 ? (rooms[3] as Memory).used : 0.45
    const top = 19 - 12 * clamp01(0.3 + used * 0.7), rr = Math.min(5, (19 - top) / 2)
    logo.setAttribute('d', `M5 19V${top + rr}Q5 ${top} ${5 + rr} ${top}H${19 - rr}Q19 ${top} 19 ${top + rr}V19Z`)
    if (!touch && (looked.distanceTo(pointer) > 0 || Math.abs(speed) > 0.01)) { looked.copy(pointer); document.body.style.cursor = here < 6 && rooms[here]?.hot(ray) ? 'pointer' : '' }
    stage.render(dt, rest > 0.35)
  }

  addEventListener('pointermove', e => { active = performance.now(); pointer.set(e.clientX / innerWidth * 2 - 1, 1 - e.clientY / innerHeight * 2) }, { passive: true })
  addEventListener('click', e => {
    if ((e.target as Element).closest('a, button, code')) return
    pointer.set(e.clientX / innerWidth * 2 - 1, 1 - e.clientY / innerHeight * 2); ray.setFromCamera(pointer, stage.camera)
    if (here < 6) rooms[here]?.press(ray)
  })
  let later = 0
  addEventListener('resize', () => { clearTimeout(later); stage.resize(); later = window.setTimeout(resize, 160) })

  const mute = document.querySelector<HTMLButtonElement>('#sound')!
  mute.addEventListener('click', () => { sound.toggle(); const on = sound.on; mute.setAttribute('aria-pressed', String(on)); mute.title = on ? 'Turn the sound off' : 'Turn the sound on' })

  const goTo = (i: number, smooth = true) => scrollTo({ top: (i === 6 ? LENGTH : STARTS[i] + (i ? 0.12 : 0)) * innerHeight, behavior: smooth && !calm ? 'smooth' : 'instant' })
  for (const a of document.querySelectorAll<HTMLAnchorElement>('a[href^="#"]')) a.addEventListener('click', e => { e.preventDefault(); goTo(a.hash === '#install' ? 6 : 0) })
  for (const b of document.querySelectorAll<HTMLButtonElement>('[data-do]')) b.addEventListener('click', () => { const r = rooms[+b.dataset.do!]?.action(); if (r) say.textContent = r })
  // The keyboard moves the camera too.
  sections.forEach((s, i) => s.addEventListener('focusin', e => { if (here !== i && (e.target as Element).matches(':focus-visible')) goTo(i, false) }))
  addEventListener('keydown', e => { if (e.altKey && e.code === 'Space' && here === 1) { e.preventDefault(); rooms[1]?.action() } })

  new ResizeObserver(settle).observe(sections[6])
  void Promise.resolve(resize()).then(() => { requestAnimationFrame(t => { now = t / 1000 - 0.016; frame(t); root.classList.add('ready') }) })
  if (import.meta.env.DEV || location.hash === '#test') Object.assign(window, { lab: { stage, STARTS, REST, LENGTH, sound, jump: (s: number) => { scrollTo({ top: s * innerHeight, behavior: 'instant' }); at = before = s }, rooms: () => rooms, finale: () => finale, pointer } })
}

const copy = document.querySelector<HTMLButtonElement>('#copy')!
copy.addEventListener('click', async () => {
  const text = document.querySelector('#command')!.textContent!.trim()
  try { await navigator.clipboard.writeText(text); copy.textContent = 'Copied'; say.textContent = 'The command is copied' } catch { getSelection()?.selectAllChildren(document.querySelector('#command')!); copy.textContent = 'Press ⌘C' }
  setTimeout(() => (copy.textContent = 'Copy'), 2200)
})

if (root.classList.contains('solid')) {
  try { start() } catch (e) { console.error(e); root.classList.remove('solid'); root.classList.add('ready') }
} else root.classList.add('ready')
