import fragment from './film.frag?raw'

const vertex = `#version 300 es
void main() {
  vec2 corner = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));
  gl_Position = vec4(corner * 2.0 - 1.0, 0.0, 1.0);
}
`

function shader(gl, type, source) {
  const result = gl.createShader(type)
  gl.shaderSource(result, source)
  gl.compileShader(result)
  if (!gl.getShaderParameter(result, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(result))
  return result
}

export function mountBubble(canvas) {
  const gl = canvas.getContext('webgl2', { alpha: true, premultipliedAlpha: true, depth: false, antialias: false })
  if (!gl) return null
  const program = gl.createProgram()
  try {
    for (const [kind, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
      const part = shader(gl, kind, source)
      gl.attachShader(program, part)
      gl.deleteShader(part)
    }
    gl.linkProgram(program)
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(program))
  } catch (error) {
    console.warn('Using the still bubble.', error.message)
    gl.deleteProgram(program)
    return null
  }

  const stage = canvas.parentElement
  const reduce = matchMedia('(prefers-reduced-motion: reduce)')
  gl.useProgram(program)
  gl.bindVertexArray(gl.createVertexArray())
  const canvasInfo = gl.getUniformLocation(program, 'canvasInfo')
  const motionInfo = gl.getUniformLocation(program, 'motionInfo')
  const effect = gl.getUniformLocation(program, 'effect')
  const texture = gl.createTexture()
  gl.bindTexture(gl.TEXTURE_2D, texture)
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([255, 255, 255, 255]))
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)

  const start = performance.now()
  let previous = start
  let burstStart = -Infinity
  let frame = 0
  let aspect = 1
  let lost = false
  const values = [1.02, 0, 0, 0]
  const targets = [...values]
  stage.dataset.live = ''

  function queue() {
    if (!frame && !lost && !document.hidden) frame = requestAnimationFrame(render)
  }

  function render(now) {
    frame = 0
    const ratio = Math.min(devicePixelRatio || 1, 2)
    const width = Math.max(1, Math.round(canvas.clientWidth * ratio))
    const height = Math.max(1, Math.round(canvas.clientHeight * ratio))
    if (canvas.width !== width || canvas.height !== height) {
      canvas.width = width
      canvas.height = height
    }
    gl.viewport(0, 0, width, height)
    const dt = Math.min((now - previous) / 1000, 0.1)
    previous = now
    const weight = reduce.matches ? 1 : 1 - Math.exp(-9 * dt)
    for (let i = 0; i < values.length; i++) values[i] += (targets[i] - values[i]) * weight
    const elapsed = (now - burstStart) / 240
    const burst = !reduce.matches && elapsed >= 0 && elapsed < 1 ? elapsed : 0
    gl.uniform4f(canvasInfo, width, height, reduce.matches ? 0 : (now - start) / 1000, aspect)
    gl.uniform4f(motionInfo, ...values)
    gl.uniform2f(effect, burst, reduce.matches ? 0 : 1)
    gl.drawArrays(gl.TRIANGLES, 0, 3)
    if (!reduce.matches) queue()
  }

  new ResizeObserver(queue).observe(canvas)
  reduce.addEventListener('change', queue)
  document.addEventListener('visibilitychange', queue)
  canvas.addEventListener('webglcontextlost', () => {
    lost = true
    if (frame) cancelAnimationFrame(frame)
    delete stage.dataset.live
  })
  queue()

  return {
    target(over) { targets[1] = over ? 1 : 0; queue() },
    progress(fraction) {
      targets[0] = 1.02 - 0.24 * fraction
      targets[2] = 0.71 - 0.46 * fraction
      queue()
    },
    poster(bitmap) {
      if (!lost) {
        aspect = bitmap.width / bitmap.height
        gl.bindTexture(gl.TEXTURE_2D, texture)
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, bitmap)
        targets[3] = 1
        queue()
      }
      bitmap.close()
    },
    finish(fractionSaved) {
      targets[0] = 1.02 - 0.33 * Math.sqrt(fractionSaved)
      targets[2] = 0
      queue()
    },
    reset(pop = false) {
      targets.splice(0, 4, 1.02, 0, 0, 0)
      if (pop) burstStart = performance.now()
      queue()
    },
  }
}
