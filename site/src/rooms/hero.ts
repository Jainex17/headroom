import * as T from 'three'
import { Buddy } from '../buddy'
import { Headroom } from '../letters'
import { type Layout, clamp01, damp, mix } from '../layout'
import { sound } from '../sound'
import { type Ctx, FLOOR, Room } from './room'

/** Buddy under the word. Its size follows the pointer, and the word takes what is left. */
export class Hero extends Room {
  buddy: Buddy
  used = 0.42
  private words: Headroom[]
  private idle = 0
  private last = new T.Vector2(9, 9)
  private held = 0

  constructor(l: Layout) {
    super(l, 0)
    const inset = l.portrait ? 0.24 : 0.4, width = l.W - inset * 2, half = l.W / 2 - inset + 0.02, r = l.radius - inset * 0.5
    // A phone gets two rows of four letters, and a Buddy as wide as the room.
    this.words = l.portrait ? [new Headroom('HEAD', width, 1.2), new Headroom('ROOM', width, 1.2)] : [new Headroom('HEADROOM', width, 1.5)]
    // On a wide screen Buddy is as wide as ADRO, so those four sit on its head and the others reach the floor.
    this.buddy = new Buddy(l.portrait ? width - 0.1 : this.words[0].cell * 4 - 0.42, 0.5, l.portrait ? 3 : 3.4)
    this.buddy.position.set(0, FLOOR, 0.6)
    // Start in a good pose, the same one as in the poster.
    this.buddy.height.x = mix(l.H * 0.24, l.H - FLOOR - (l.portrait ? 1.6 : 1), this.used)
    this.words.forEach((w, i) => {
      w.position.z = 0.5
      w.u.uFloor.value = FLOOR + 0.12
      w.u.uRoom.value.set(half, i ? 0 : r, l.portrait ? 0 : r)
    })
    this.add(this.buddy, ...this.words)
  }

  update(c: Ctx) {
    const { l, buddy } = this
    if (this.last.distanceTo(c.pointer) > 0.004) { this.idle = 0; this.last.copy(c.pointer) } else this.idle += c.dt
    // With nobody at the pointer, Buddy breathes by itself.
    const alone = c.touch || this.idle > 3.5
    const wave = c.calm ? 0.3 : 0.34 + 0.24 * Math.sin(c.t * 0.9)
    this.held = Math.max(0, this.held - c.dt)
    let goal = alone ? wave : clamp01(0.1 + (c.pointer.y * 0.5 + 0.5) * 0.98)
    if (this.held) goal = 1
    this.used = damp(this.used, Math.max(goal, c.p * 0.9), alone ? 2.2 : 6, c.dt)
    const top = l.H - FLOOR - 0.1
    buddy.target = mix(l.H * 0.24, top - (l.portrait ? 1.5 : 0.9), this.used)
    buddy.mood = this.used > 0.86 ? 'squeezed' : 'happy'
    buddy.heat = damp(buddy.heat, clamp01((this.used - 0.84) * 6), 7, c.dt)
    buddy.look.set(c.touch ? Math.sin(c.t * 0.5) * 0.6 : c.pointer.x * 1.4, c.touch ? 0.2 : c.pointer.y)
    buddy.leanTo = c.calm ? 0 : Math.sin(c.t * 1.3) * 0.03 + c.pointer.x * 0.06
    buddy.update(c.dt, c.t)
    const h = Math.min(buddy.height.x, top - 0.35 * this.words.length), head = { h: FLOOR + h + 0.14, w: l.portrait ? l.W : this.words[0].cell * 2, r: Math.min(buddy.w * 0.27, h * 0.48) + 0.1 }
    if (l.portrait) {
      const middle = (top + head.h) / 2
      this.words[0].u.uFloor.value = middle + 0.07; this.words[0].fit(top, { ...head, w: 0 })
      // The lower row follows the round shoulders.
      this.words[1].fit(middle - 0.07, { ...head, w: buddy.w / 2 + 0.06 })
    } else this.words[0].fit(top, head)
  }

  press(ray: T.Raycaster) {
    if (!ray.intersectObject(this.buddy.body).length) return false
    this.held = this.held ? 0 : 1.1; this.buddy.poke(1.2); sound.play('thud', 0.8)
    return true
  }
  hot(ray: T.Raycaster) { return ray.intersectObject(this.buddy.body).length > 0 }
}
