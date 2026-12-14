import './style.css'
import { mountBubble } from './bubble.js'

const root = document.documentElement
const theme = document.getElementById('theme')
const themeColor = document.querySelector('meta[name="theme-color"]')

function applyTheme(dark) {
  root.dataset.theme = dark ? 'dark' : 'light'
  theme.setAttribute('aria-pressed', String(dark))
  themeColor.content = dark ? '#161616' : '#ffffff'
}

try {
  applyTheme(localStorage.getItem('lessen-theme') === 'dark')
} catch {
  applyTheme(false)
}
theme.hidden = false
theme.addEventListener('click', () => {
  applyTheme(root.dataset.theme !== 'dark')
  try { localStorage.setItem('lessen-theme', root.dataset.theme) } catch { /* Preferences are optional. */ }
})

mountBubble(document.getElementById('film'))
