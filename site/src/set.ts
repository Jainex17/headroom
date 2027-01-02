import * as T from 'three'
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js'
import { MeshoptDecoder } from 'three/examples/jsm/libs/meshopt_decoder.module.js'
import type { Layout } from './layout'

/** The scanned materials (Poly Haven, CC0). scripts/set makes the files. */
const base = `${import.meta.env.BASE_URL}set/`, loader = new T.TextureLoader(), files = new Map<string, Promise<T.Texture | undefined>>(), here = new Map<string, T.Texture>()
function load(file: string, color: boolean) {
  let p = files.get(file)
  if (!p) {
    p = loader.loadAsync(`${base}${file}.webp`).then(t => { t.wrapS = t.wrapT = T.RepeatWrapping; t.anisotropy = 12; if (color) t.colorSpace = T.SRGBColorSpace; here.set(file, t); return t }, () => undefined)
    files.set(file, p)
  }
  return p
}
/** Loads scans, so that `scan` can hand them out at once afterwards. */
export const scans = (...names: string[]) => Promise.all(names.flatMap(n => [load(n, true), load(`${n}-n`, false)]))
export const scan = (name: string, size = 1) => { const t = here.get(name); if (!t || size === 1) return t ?? null; const c = t.clone(); c.repeat.setScalar(size); c.needsUpdate = true; return c }

const gltf = new GLTFLoader().setMeshoptDecoder(MeshoptDecoder)
const SHINE: Record<string, [rough: number, normal: number]> = { walnut: [0.42, 0.7], parquet: [0.38, 0.8], laminate: [0.6, 0.5], concrete: [0.85, 0.5], plaster: [0.95, 0.9], brick: [0.85, 1.3], planks: [0.55, 1], oak: [0.5, 0.5], wool: [1, 1.5] }
/** How bright the lamp of the night room is. Its light is saved on its own, so that it can go out. */
export const lampLight = { value: 1 }

/** A material whose soft light was worked out in Blender. The sun and its shadows still come from the page. */
function lit(m: T.MeshStandardMaterial, lamp: boolean, points: boolean) {
  m.onBeforeCompile = s => {
    s.uniforms.uLamp = lampLight
    s.vertexShader = `attribute vec3 baked; ${lamp ? 'attribute vec3 bakedLamp;' : ''} varying vec3 vBaked; uniform float uLamp;\n` + s.vertexShader.replace('#include <begin_vertex>', `#include <begin_vertex>\n vBaked = (baked ${lamp ? '+ bakedLamp * uLamp' : ''}) * 6.2832;`)
    const begin = points ? '#include <lights_fragment_begin>' : T.ShaderChunk.lights_fragment_begin.replace('#if ( NUM_POINT_LIGHTS > 0 ) && defined( RE_Direct )', '#if 0')
    s.fragmentShader = 'varying vec3 vBaked;\n' + s.fragmentShader.replace('#include <lights_fragment_begin>', begin)
      .replace('#include <lights_fragment_maps>', 'irradiance = vBaked;\n#include <lights_fragment_maps>\nradiance *= mix(0.4, 1.0, min(1.0, dot(vBaked, vec3(0.12))));')
  }
  m.customProgramCacheKey = () => `lit${lamp}${points}`
  return m
}

/** Loads the set of a room and puts it into the group. */
export async function dress(room: T.Object3D, l: Layout, index: number) {
  const { scene } = await gltf.loadAsync(`${base}${l.portrait ? 'tall' : 'wide'}-${index}.glb`), jobs: Promise<unknown>[] = [], parts: T.Mesh[] = []
  scene.updateMatrixWorld(true)
  scene.traverse(o => { if (o instanceof T.Mesh) parts.push(o) })
  for (const o of parts) {
    const from = o.material as T.MeshStandardMaterial, g = o.geometry as T.BufferGeometry, name = from.name.replace(/\.\d+$/, ''), [kind, extra, file] = name.split(':')
    g.setAttribute('baked', g.attributes.color); g.deleteAttribute('color')
    const lamp = !!g.attributes.color_1; if (lamp) { g.setAttribute('bakedLamp', g.attributes.color_1); g.deleteAttribute('color_1') }
    const m = lit(new T.MeshStandardMaterial({ color: from.color.clone().multiplyScalar(kind === 'prop' ? 2.5 / 0.45 : 2.5), roughness: from.roughness, metalness: from.metalness }), lamp, index === 2)
    const art = kind === 'prop' ? file : SHINE[kind] && extra !== 'paint' ? kind : ''
    if (art) jobs.push(Promise.all([load(art, true), load(`${art}-n`, false), kind === 'prop' ? load(`${art}-r`, false) : undefined]).then(([map, normal, rough]) => {
      m.map = map ?? null; m.normalMap = normal ?? null
      if (rough) { m.roughnessMap = m.metalnessMap = rough; m.roughness = m.metalness = 1 }
      if (SHINE[kind]) { m.roughness = SHINE[kind][0]; m.normalScale.setScalar(SHINE[kind][1]) }
      m.needsUpdate = true
    }))
    const mesh = new T.Mesh(g, m); mesh.applyMatrix4(o.matrixWorld)
    // The cabinet throws no shadow into its own rooms. It would draw a hard line across every wall.
    mesh.receiveShadow = true; mesh.castShadow = kind === 'prop'
    room.add(mesh)
  }
  await Promise.all(jobs)
}
