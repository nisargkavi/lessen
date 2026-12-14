import './style.css'
import { mountBubble } from './bubble.js'

const byId = (id) => document.getElementById(id)
const root = document.documentElement
const theme = document.querySelector('.theme')
const scheme = matchMedia('(prefers-color-scheme: dark)')
let themeChoice
try { themeChoice = localStorage.getItem('lessen-theme') } catch { /* optional preference */ }
function applyTheme() {
  const dark = themeChoice ? themeChoice === 'dark' : scheme.matches
  root.dataset.theme = dark ? 'dark' : 'light'
  theme.setAttribute('aria-pressed', String(dark))
  document.querySelector('meta[name="theme-color"]').content = dark ? '#18161e' : '#f5f4fa'
}
applyTheme()
scheme.addEventListener('change', applyTheme)
theme.addEventListener('click', () => {
  themeChoice = root.dataset.theme === 'dark' ? 'light' : 'dark'
  try { localStorage.setItem('lessen-theme', themeChoice) } catch { /* optional preference */ }
  applyTheme()
})

const fileInput = byId('file-input')
const card = byId('drop-zone')
const bubbleButton = document.querySelector('.bubble-control')
const film = mountBubble(byId('film'))
const preview = byId('preview-dialog')
const previewVideo = byId('preview-video')
const bandwidth = new Intl.NumberFormat(undefined, { maximumFractionDigits: 1 })
const formatSize = (bytes) => bytes >= 1_000_000
  ? `${bandwidth.format(bytes / 1_000_000)} MB`
  : `${bandwidth.format(bytes / 1000)} KB`

let worker
let resultURL
let state = 'idle'
let depth = 0

function setState(next, headline, detail, bubbleLabel) {
  state = next
  for (const section of ['idle', 'working', 'finished']) byId(section).hidden = section !== next
  byId('headline').textContent = headline
  byId('detail').textContent = detail
  bubbleButton.setAttribute('aria-label', bubbleLabel)
}

function reset({ text = '', pop = false } = {}) {
  worker?.terminate()
  worker = null
  if (preview.open) preview.close()
  previewVideo.removeAttribute('src')
  previewVideo.load()
  if (resultURL) URL.revokeObjectURL(resultURL)
  resultURL = null
  byId('error').textContent = text
  byId('error').hidden = !text
  setState('idle', 'Drop a video.', 'Get a smaller copy you can share.', 'Choose a video')
  film?.reset(pop)
}

function complete(file, buffer, extension) {
  const saved = 1 - buffer.byteLength / file.size
  const output = new Blob([buffer], { type: extension === 'mp4' ? 'video/mp4' : 'video/webm' })
  resultURL = URL.createObjectURL(output)
  const download = byId('download')
  download.href = resultURL
  download.download = `${file.name.replace(/\.[^.]+$/, '')}-optimized.${extension}`
  setState('finished', 'Video optimized.', file.name, 'Preview optimized video')
  byId('original-size').textContent = formatSize(file.size)
  byId('output-size').textContent = formatSize(output.size)
  byId('savings').textContent = saved < .01 ? '<1%' : new Intl.NumberFormat(undefined, { style: 'percent' }).format(saved)
  film?.finish(saved)
  download.focus({ preventScroll: true })
}

function start(file) {
  if (state === 'working') return
  reset()
  if (!file.size) return reset({ text: 'This file is empty. Choose a video to try again.' })
  setState('working', 'Compressing…', file.name, 'Pop the bubble to cancel')
  const progress = byId('progress')
  progress.removeAttribute('value')
  byId('status').textContent = 'Reading your video…'
  byId('cancel').focus({ preventScroll: true })
  try {
    const active = new Worker(new URL('./compress.js', import.meta.url), { type: 'module' })
    worker = active
    active.onerror = () => reset({ text: 'The video encoder couldn’t start in this browser. Try a current browser.' })
    active.onmessage = ({ data }) => {
      if (worker !== active) { data.bitmap?.close(); return }
      switch (data.type) {
        case 'status':
          byId('status').textContent = data.text
          break
        case 'poster':
          if (film) film.poster(data.bitmap)
          else data.bitmap.close()
          break
        case 'progress':
          progress.value = data.fraction
          film?.progress(data.fraction)
          break
        case 'error':
          reset({ text: data.text })
          byId('choose').focus({ preventScroll: true })
          break
        case 'done':
          active.terminate()
          worker = null
          complete(file, data.buffer, data.extension)
          break
      }
    }
    active.postMessage({ file, quality: byId('quality').value, targetMB: Number(byId('target').value) })
  } catch {
    reset({ text: 'The video encoder couldn’t start in this browser. Try a current browser.' })
  }
}

function showPreview() {
  if (!resultURL || preview.open) return
  previewVideo.src = resultURL
  preview.showModal()
}

byId('choose').addEventListener('click', () => fileInput.click())
byId('preview').addEventListener('click', showPreview)
preview.addEventListener('close', () => previewVideo.pause())
byId('reset').addEventListener('click', () => {
  reset()
  fileInput.click()
})
const cancel = () => {
  reset({ pop: true })
  byId('choose').focus({ preventScroll: true })
}
byId('cancel').addEventListener('click', cancel)
bubbleButton.addEventListener('click', () => {
  if (state === 'working') cancel()
  else if (state === 'finished') showPreview()
  else fileInput.click()
})
fileInput.addEventListener('change', () => {
  const file = fileInput.files[0]
  fileInput.value = ''
  if (file) start(file)
})
const draggingFile = (event) => event.dataTransfer.types.includes('Files')
const clearDrop = () => {
  depth = 0
  delete card.dataset.drop
  film?.target(false)
}
window.addEventListener('dragenter', (event) => {
  if (!draggingFile(event)) return
  event.preventDefault()
  if (state === 'working') return
  depth++
  card.dataset.drop = ''
  film?.target(true)
})
window.addEventListener('dragover', (event) => {
  if (!draggingFile(event)) return
  event.preventDefault()
  event.dataTransfer.dropEffect = state === 'working' ? 'none' : 'copy'
})
window.addEventListener('dragleave', (event) => {
  if (draggingFile(event) && --depth <= 0) clearDrop()
})
window.addEventListener('drop', (event) => {
  if (!draggingFile(event)) return
  event.preventDefault()
  clearDrop()
  if (event.dataTransfer.files[0]) start(event.dataTransfer.files[0])
})
