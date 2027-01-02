import * as T from 'three'

/**
 * Short soft fur: the body is drawn a few more times, each time a little larger, and only the tips of the hairs
 * stay. `rest` is the place of each point while Buddy stands still, so the hairs stay where they grow when it
 * stretches.
 */
export function fur(body: T.BufferGeometry, rest: Float32Array, length: number, layers: number, density: number) {
  const g = new T.InstancedBufferGeometry()
  g.index = body.index
  for (const k of ['position', 'normal', 'color'] as const) g.setAttribute(k, body.attributes[k])
  g.setAttribute('rest', new T.BufferAttribute(rest, 3))
  g.instanceCount = layers
  const m = new T.MeshStandardMaterial({ vertexColors: true, roughness: 1, alphaToCoverage: true,
    // The thinness of a hair only picks the samples it covers. The picture itself has to stay solid.
    blending: T.CustomBlending, blendSrc: T.OneFactor, blendDst: T.ZeroFactor, blendSrcAlpha: T.ZeroFactor, blendDstAlpha: T.OneFactor })
  m.onBeforeCompile = s => {
    Object.assign(s.uniforms, { uLength: { value: length }, uLayers: { value: layers }, uDensity: { value: density } })
    s.vertexShader = 'attribute vec3 rest; varying vec3 vRest; varying float vK; uniform float uLength, uLayers;\n' + s.vertexShader.replace('#include <begin_vertex>', `
      vK = (float(gl_InstanceID) + 1.0) / uLayers; vRest = rest;
      // Hairs lean a little, in patches, and hang down at the tips.
      vec3 lean = vec3(sin(rest.y * 2.3 + rest.z * 1.7), -0.55, cos(rest.x * 1.9 + rest.y * 1.3)) * 0.5;
      vec3 transformed = position + normal * uLength * vK + lean * uLength * vK * vK;`)
    s.fragmentShader = `varying vec3 vRest; varying float vK; uniform float uDensity;
      vec4 hash4(vec3 p) { vec4 q = vec4(dot(p, vec3(127.1, 311.7, 74.7)), dot(p, vec3(269.5, 183.3, 246.1)), dot(p, vec3(113.5, 271.9, 124.6)), dot(p, vec3(71.3, 157.1, 311.9))); return fract(sin(q) * 43758.5453); }
    ` + s.fragmentShader.replace('#include <color_fragment>', `#include <color_fragment>
      // Turned, so that no flat side of Buddy cuts the hairs in straight rows.
      vec3 p = mat3(0.36, 0.48, -0.8, -0.8, 0.6, 0.0, 0.48, 0.64, 0.6) * vRest * uDensity; p += 0.22 * sin(p.yzx * 1.3); vec3 cell = floor(p); vec4 h = hash4(cell);
      float tall = 0.45 + 0.55 * h.w, thick = 0.8 * (1.0 - vK / tall);
      float d = length(fract(p) - 0.5 - (h.xyz - 0.5) * 0.5);
      diffuseColor.a = smoothstep(thick + 0.06, thick - 0.2, d);
      if (diffuseColor.a < 0.06) discard;
      // Dark between the hairs, bright at the tips, and no two hairs the same.
      diffuseColor.rgb *= mix(0.66, 1.12, pow(vK, 0.9)) * (0.9 + 0.2 * h.x);`)
      // Light shines through the tips at the edge.
      .replace('#include <opaque_fragment>', `float edge = pow(1.0 - abs(dot(normalize(vNormal), normalize(vViewPosition))), 2.6);
      outgoingLight += diffuseColor.rgb * edge * vK * 0.75;
      #include <opaque_fragment>`)
  }
  m.customProgramCacheKey = () => 'fur'
  const mesh = new T.Mesh(g, m); mesh.frustumCulled = false; mesh.receiveShadow = true
  return mesh
}
