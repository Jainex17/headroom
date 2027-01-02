// Everything below the first room. It loads after the page is already in use.
import type { Layout } from '../layout'
import { Shortcut } from './shortcut'
import { Cpu } from './cpu'
import { Memory } from './memory'
import { Cleanup } from './cleanup'
import { Awake } from './awake'
export { Finale } from './finale'
export { warmDigits } from '../label'

export const LATER = [(l: Layout) => new Shortcut(l), (l: Layout) => new Cpu(l), (l: Layout) => new Memory(l), (l: Layout) => new Cleanup(l), (l: Layout) => new Awake(l)]
