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
  const resolution = gl.getUniformLocation(program, 'resolution')
  const time = gl.getUniformLocation(program, 'time')
  const hover = gl.getUniformLocation(program, 'hover')
  const start = performance.now()
  let frame = 0
  let visible = true
  let last = start
  let x = 0, y = 0, targetX = 0, targetY = 0
  let amount = 0, speed = 0, over = false

  function leave() {
    over = false
    targetX = targetY = 0
  }

  function track(event) {
    if (reduce.matches || event.pointerType === 'touch') return
    const box = canvas.getBoundingClientRect()
    // Use the resting circle for hit testing, with some slack on exit.
    const radius = box.width * 0.402
    const dx = (event.clientX - box.left - box.width / 2) / radius
    const dy = (event.clientY - box.top - box.height * 0.445) / radius
    if (Math.hypot(dx, dy) > (over ? 1.13 : 1.02)) return leave()
    over = true
    targetX = dx
    targetY = dy
  }

  canvas.addEventListener('pointermove', track)
  canvas.addEventListener('pointerleave', leave)
  canvas.addEventListener('pointercancel', leave)

  function queue() {
    if (!frame && visible && !document.hidden) frame = requestAnimationFrame(render)
  }

  function render(now) {
    frame = 0
    const ratio = Math.min(devicePixelRatio || 1, 2)
    const width = Math.round(canvas.clientWidth * ratio)
    const height = Math.round(canvas.clientHeight * ratio)
    if (!width || !height) return
    if (canvas.width !== width || canvas.height !== height) {
      canvas.width = width
      canvas.height = height
    }
    gl.viewport(0, 0, width, height)
    gl.uniform2f(resolution, width, height)
    gl.uniform1f(time, reduce.matches ? 0 : (now - start) / 1300)
    const dt = Math.min(0.033, (now - last) / 1000)
    last = now
    if (reduce.matches) {
      leave()
      x = y = amount = speed = 0
    } else {
      const follow = 1 - Math.exp(-12 * dt)
      x += (targetX - x) * follow
      y += (targetY - y) * follow
      // An underdamped spring gives the film a small rebound on entry and exit.
      speed += (240 * (Number(over) - amount) - 16 * speed) * dt
      amount += speed * dt
    }
    gl.uniform3f(hover, x, y, amount)
    gl.drawArrays(gl.TRIANGLES, 0, 3)
    if (!stage.hasAttribute('data-live')) stage.dataset.live = ''
    if (!reduce.matches) queue()
  }

  const viewport = new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting
    queue()
  })
  const resize = new ResizeObserver(queue)
  viewport.observe(canvas)
  resize.observe(canvas)
  reduce.addEventListener('change', queue)
  document.addEventListener('visibilitychange', queue)
  canvas.addEventListener('webglcontextlost', () => {
    if (frame) cancelAnimationFrame(frame)
    viewport.disconnect()
    resize.disconnect()
    canvas.removeEventListener('pointermove', track)
    canvas.removeEventListener('pointerleave', leave)
    canvas.removeEventListener('pointercancel', leave)
    reduce.removeEventListener('change', queue)
    document.removeEventListener('visibilitychange', queue)
    delete stage.dataset.live
  }, { once: true })
  queue()
}
