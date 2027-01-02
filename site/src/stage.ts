import * as T from 'three'
import { CSS3DRenderer } from 'three/examples/jsm/renderers/CSS3DRenderer.js'

const FOV = 26
// Keeps every color as it is and only rolls off what is too bright.
T.ShaderChunk.tonemapping_pars_fragment = T.ShaderChunk.tonemapping_pars_fragment.replace('vec3 CustomToneMapping( vec3 color ) { return color; }', `vec3 CustomToneMapping( vec3 color ) {
  color *= toneMappingExposure;
  float peak = max(color.r, max(color.g, color.b)); const float from = 0.74, d = 1.0 - from;
  if (peak < from) return color;
  float top = 1.0 - d * d / (peak + d - from);
  return mix(color * top / peak, vec3(top), 1.0 - 1.0 / (0.12 * (peak - top) + 1.0));
}`)
// three turns its shadow samples by random noise, which shows up as grain. This takes more samples on a fixed grid.
{
  const c = T.ShaderChunk.shadowmap_pars_fragment, a = c.indexOf('float phi = interleavedGradientNoise( gl_FragCoord.xy ) * PI2;'), end = c.indexOf(') * 0.2;', a)
  if (a > 0 && end > 0) T.ShaderChunk.shadowmap_pars_fragment = c.slice(0, a) + `
    shadow = 0.0;
    for (int i = 0; i < 3; i++) for (int j = 0; j < 3; j++) {
      vec2 o = (vec2(float(i), float(j)) - 1.0) * 1.15; vec2 w = 1.0 - abs(o) * 0.4;
      shadow += w.x * w.y * texture(shadowMap, vec3(shadowCoord.xy + o * radius, shadowCoord.z));
    }
    shadow /= 4.3264;` + c.slice(end + ') * 0.2;'.length)
}
// What glossy things reflect: a dim warm room with three soft lights. An environment picture would do the same, but it takes
// half a second to prepare on the first visit. The lights are plain rectangles, so the shader can find their reflection directly.
T.ShaderChunk.lights_pars_begin = `
float softbox(vec3 r, vec3 to, vec2 size, float soft) {
  vec3 u = normalize(cross(vec3(0.0, 1.0, 0.01), to)), v = cross(to, u); float t = dot(r, to);
  if (t < 0.05) return 0.0;
  vec2 p = abs(vec2(dot(r, u), dot(r, v)) / t), e = smoothstep(size + soft, size - soft, p);
  return e.x * e.y * (size.x * size.y) / ((size.x + soft * 0.5) * (size.y + soft * 0.5));
}
vec3 studio(vec3 r, float rough) {
  float soft = 0.03 + rough * rough * 1.1;
  vec3 c = mix(vec3(0.075, 0.05, 0.04), vec3(0.2, 0.16, 0.14), smoothstep(-0.6, 0.9, r.y));
  c += vec3(6.6, 6.0, 5.3) * softbox(r, normalize(vec3(-5.0, 6.0, 6.0)), vec2(0.36, 0.21), soft);
  c += vec3(2.4, 1.75, 1.25) * softbox(r, normalize(vec3(8.0, 1.0, 4.0)), vec2(0.14, 0.45), soft);
  return c + vec3(2.6) * softbox(r, normalize(vec3(0.0, 8.0, -2.0)), vec2(0.55, 0.08), soft);
}
` + T.ShaderChunk.lights_pars_begin
T.ShaderChunk.lights_fragment_maps += `
#if defined( RE_IndirectSpecular ) && NUM_DIR_LIGHTS > 0
  // It gets dark with the sun.
  vec3 glow = directionalLights[0].color * 0.2 + 0.05;
  radiance += glow * studio(normalize((vec4(reflect(-geometryViewDir, geometryNormal), 0.0) * viewMatrix).xyz), material.roughness);
  #ifdef USE_CLEARCOAT
    clearcoatRadiance += glow * studio(normalize((vec4(reflect(-geometryViewDir, geometryClearcoatNormal), 0.0) * viewMatrix).xyz), material.clearcoatRoughness);
  #endif
#endif
`
export interface View { x: number; y: number; z: number; h: number; yaw: number; pitch: number }

/** Renderer, light, backdrop and the camera. */
export class Stage {
  renderer: T.WebGLRenderer
  scene = new T.Scene()
  camera = new T.PerspectiveCamera(FOV, 1, 1, 200)
  css = new CSS3DRenderer()
  cssScene = new T.Scene()
  sun = new T.DirectionalLight(0xfff0e2, 3)
  fill = new T.HemisphereLight(0xfff3ea, 0x8a6250, 1.1)
  /** The one lamp of the page. It moves to the room that needs it, because every extra light costs in every pixel. */
  lamp = new T.PointLight(0xffffff, 0, 16, 1.5)
  sky: T.ShaderMaterial
  /** Share of the full sharpness while the page moves. A page at rest is always as sharp as the screen. */
  private share = 1
  private now = 0
  private slow = 0
  private good = 0
  private patience = 150

  constructor(canvas: HTMLCanvasElement) {
    const r = this.renderer = new T.WebGLRenderer({ canvas, antialias: true, powerPreference: 'high-performance' })
    // Reading the error log of each shader stops the page for 0.3 s in total. It only helps while working on them.
    r.debug.checkShaderErrors = import.meta.env.DEV
    r.shadowMap.enabled = true; r.shadowMap.type = T.PCFShadowMap
    r.toneMapping = T.CustomToneMapping; r.toneMappingExposure = 0.94
    this.sun.castShadow = true; this.sun.shadow.mapSize.set(1024, 1024); this.sun.shadow.radius = 1.9
    this.scene.add(this.sun, this.sun.target, this.fill, this.lamp)

    // Folds of silk, in the colors of the wallpaper. Drawn last, so only the pixels beside the tower cost anything.
    this.sky = new T.ShaderMaterial({
      depthWrite: false, toneMapped: false,
      uniforms: { a: { value: new T.Color() }, b: { value: new T.Color() }, c: { value: new T.Color() }, time: { value: 0 }, y: { value: 0 }, wide: { value: 1 }, depth: { value: 1 } },
      vertexShader: 'varying vec2 v; void main(){ v = position.xy * .5 + .5; gl_Position = vec4(position.xy, 1., 1.); }',
      fragmentShader: `varying vec2 v; uniform vec3 a, b, c; uniform float time, y, wide, depth;
        vec3 fold(vec3 base, float q, float id) {
          float tint = fract(sin(id * 12.9898) * 43758.5453);
          return mix(base, c, tint * 0.4 * depth) * (1.0 + depth * (-0.25 + 0.4 * q * q + 0.1 * pow(q, 14.0)));
        }
        void main() {
          vec2 p = vec2((v.x - 0.5) * wide, v.y - 0.5);
          vec3 base = mix(b, a, smoothstep(0., 1., v.y * .8 + (1. - v.x) * .2));
          float f = p.y * 2.3 + p.x * 0.85 + y * 0.075 + 0.46 * sin(p.x * 1.9 + y * 0.05 + time * 0.09) + 0.2 * sin(p.x * 3.3 - p.y * 1.7 - time * 0.06 + 1.7);
          float id = floor(f), q = f - id, soft = fwidth(f) * 1.4;
          vec3 col = mix(fold(base, 1.0, id - 1.0), fold(base, q, id), smoothstep(0.0, soft, q));
          float n = fract(sin(dot(gl_FragCoord.xy, vec2(12.9898, 78.233))) * 43758.5453);
          gl_FragColor = vec4(col + (n - .5) / 200., 1.);
          #include <colorspace_fragment>
        }`,
    })
    const quad = new T.Mesh(new T.PlaneGeometry(2, 2), this.sky); quad.frustumCulled = false; quad.renderOrder = 50
    this.scene.add(quad)

    const el = this.css.domElement; el.className = 'print'; document.body.append(el)
  }

  resize() {
    this.now = 0; this.sharpness(1)
    this.css.setSize(innerWidth, innerHeight)
    this.camera.aspect = innerWidth / innerHeight; this.camera.updateProjectionMatrix()
  }
  private sharpness(share: number) {
    if (share === this.now) return
    this.now = share
    this.renderer.setPixelRatio(Math.max(1, Math.min(devicePixelRatio, 2) * share)); this.renderer.setSize(innerWidth, innerHeight, false)
  }

  aim(v: View) {
    const d = v.h / 2 / Math.tan(T.MathUtils.degToRad(FOV / 2)), cam = this.camera
    cam.position.set(v.x + d * Math.sin(v.yaw) * Math.cos(v.pitch), v.y + d * Math.sin(v.pitch), v.z + d * Math.cos(v.yaw) * Math.cos(v.pitch))
    cam.lookAt(v.x, v.y, v.z)
    cam.near = d * 0.35; cam.far = d * 6 + 60; cam.updateProjectionMatrix()
    const s = v.h * Math.max(1, cam.aspect) * 0.56, sh = this.sun.shadow, k = v.h / 13.6
    this.sun.target.position.set(v.x, v.y, v.z - 3); this.sun.position.set(v.x - 17 * k, v.y + 10 * k, v.z + 34 * k)
    Object.assign(sh.camera, { left: -s, right: s, top: s, bottom: -s, near: 1, far: 90 * k }); sh.camera.updateProjectionMatrix()
    sh.normalBias = 0.03 * k; sh.bias = -0.0004
  }

  /** Moves the folds: slowly by themselves, and slower than the tower when the page scrolls. */
  backdrop(t: number, y: number, depth: number) {
    const u = this.sky.uniforms
    u.time.value = t; u.y.value = y; u.depth.value = depth; u.wide.value = this.camera.aspect
  }

  /** `rest` is true while nobody scrolls or moves the pointer. */
  render(dt: number, rest: boolean) {
    this.sharpness(rest ? 1 : this.share)
    this.draw()
    this.css.render(this.cssScene, this.camera)
    if (rest || !document.hasFocus()) return
    // A device that cannot keep up gets a less sharp picture while it moves, and gets it back when there is time again.
    if (dt > 1 / 40) { this.slow++; this.good = 0 } else { this.slow = Math.max(0, this.slow - 0.5); this.good++ }
    if (this.slow > 24 && this.share > 0.6) { this.share -= 0.2; this.slow = 0; this.patience *= 2 }
    if (this.good > this.patience && this.share < 1) { this.share = Math.min(1, this.share + 0.2); this.good = 0 }
  }
  draw() { this.renderer.render(this.scene, this.camera) }

  /** Gets a new part ready without blocking the page: its shaders in the background, then its pictures. */
  async prepare(part: T.Object3D) {
    await this.renderer.compileAsync(part, this.camera, this.scene)
    part.traverse(o => { const m = (o as T.Mesh).material as T.MeshStandardMaterial | undefined; if (m?.map?.image) this.renderer.initTexture(m.map) })
  }
}
