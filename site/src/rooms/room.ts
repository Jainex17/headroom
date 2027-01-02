import * as T from 'three'
import type { Buddy } from '../buddy'
import { type Layout, roomY } from '../layout'

export interface Ctx {
  /** Seconds since the start and since the last frame. */
  t: number; dt: number
  /** 0 to 1 while the camera rests in this room. */
  p: number
  /** 1 when the camera is at this room, 0 when it is a room away. */
  near: number
  /** How fast the page scrolls, in screens per second. */
  speed: number
  /** Where the pointer is, from -1 to 1. */
  pointer: T.Vector2
  ray: T.Raycaster
  touch: boolean
  calm: boolean
}

/** One floor of the tower: everything in it that moves. The walls and the furniture come from src/set.ts. */
export abstract class Room extends T.Group {
  abstract buddy: Buddy
  /** What the lamp of the page should do here. It is not part of the room itself. */
  lamp?: T.PointLight

  constructor(public l: Layout, public index: number) { super(); this.position.y = roomY(l, index) }

  abstract update(c: Ctx): void
  /** Returns true when the click did something. */
  press(_ray: T.Raycaster): boolean { return false }
  /** True when the thing under the pointer can be clicked. */
  hot(_ray: T.Raycaster): boolean { return false }
  /** What the button in the text of this room does. */
  action(): string | void {}
}
/** The floor is the top of the lining. */
export const FLOOR = 0.06
