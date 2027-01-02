/**
 * Recorded music and recorded noises. Nothing is loaded or played until somebody turns the sound on.
 * Where every file comes from is in public/sound/CREDITS.md.
 */
/** [files that take turns, how loud, lowest and highest speed]. Big things play slower, so they sound heavier. */
const NOISES = {
  pop: [['drop'], 0.3, 0.75, 1.15], thud: [['soft1', 'soft2'], 0.55, 0.8, 1.35], key: [['place'], 0.42, 0.95, 1.05], whoosh: [['cloth'], 0.22, 0.75, 0.85],
  step: [['step_wood1', 'step_wood2'], 0.16, 0.95, 1.15], bin: [['place', 'soft2'], 0.34, 0.75, 0.95], clink: [['glass1'], 0.16, 0.9, 1], chime: [['bell'], 0.2, 1, 1],
} satisfies Record<string, [string[], number, number, number]>
export type Noise = keyof typeof NOISES

const FILES = [...new Set(Object.values(NOISES).flatMap(n => n[0]))], MUSIC = 0.5
const url = (name: string) => `${import.meta.env.BASE_URL}sound/${name}.mp3`

let live: { ctx: AudioContext; out: GainNode; tone: BiquadFilterNode; song: HTMLAudioElement } | undefined
let on = false, turn = 0
const loaded = new Map<string, AudioBuffer>(), last = new Map<string, number>()

const ready = (key: string, gap: number) => { const t = live!.ctx.currentTime; if (t - (last.get(key) ?? -999) < gap) return false; last.set(key, t); return true }

function start() {
  const ctx = new AudioContext(), gain = (v: number, to: AudioNode) => { const g = ctx.createGain(); g.gain.value = v; g.connect(to); return g }
  const limit = ctx.createDynamicsCompressor(); limit.threshold.value = -10; limit.ratio.value = 12; limit.connect(ctx.destination)
  const out = gain(0, limit), tone = ctx.createBiquadFilter(), song = new Audio(url('music'))
  tone.type = 'lowpass'; tone.frequency.value = 18000; tone.Q.value = 0.1; tone.connect(out)
  song.loop = true; song.preload = 'auto'; ctx.createMediaElementSource(song).connect(gain(MUSIC, tone))
  live = { ctx, out, tone, song }
  document.addEventListener('visibilitychange', () => { if (on) { if (document.hidden) { song.pause(); void ctx.suspend() } else { void ctx.resume(); void song.play() } } })
  return Promise.all(FILES.map(async f => { try { loaded.set(f, await ctx.decodeAudioData(await (await fetch(url(f))).arrayBuffer())) } catch { /* One missing noise is no reason to stay silent. */ } }))
}

function play(name: string, volume: number, speed: number, to: AudioNode) {
  const buffer = loaded.get(name); if (!buffer || !live) return
  const s = live.ctx.createBufferSource(), g = live.ctx.createGain(); s.buffer = buffer; s.playbackRate.value = speed; g.gain.value = volume
  s.connect(g).connect(to); s.start()
}

export const sound = {
  get on() { return on },
  /** For the tests. */
  get state() { return { audio: live?.ctx.state ?? 'none', song: live?.song.currentTime ?? 0, files: loaded.size, all: FILES.length } },
  toggle() {
    on = !on
    if (!live) void start()
    const { ctx, out, song } = live!
    out.gain.cancelScheduledValues(ctx.currentTime); out.gain.setTargetAtTime(on ? 1 : 0, ctx.currentTime, on ? 0.4 : 0.07)
    if (on) { void ctx.resume(); void song.play().catch(() => {}) } else setTimeout(() => { if (!on) { song.pause(); void ctx.suspend() } }, 450)
  },
  /** At night the music sounds as if it came from the next room. */
  night(v: number) { if (on && live && ready('night', 0.3)) live.tone.frequency.setTargetAtTime(18000 * (1500 / 18000) ** v, live.ctx.currentTime, 0.5) },
  /** `size` goes from 0 to 1. */
  play(noise: Noise, size = 0.5, gap = 0.05) {
    if (!on || !live || !ready(noise, gap)) return
    const [files, volume, slow, fast] = NOISES[noise]
    play(files[turn++ % files.length], volume * (0.55 + 0.45 * size), (fast - (fast - slow) * size) * (0.97 + Math.random() * 0.06), live.out)
  },
}
