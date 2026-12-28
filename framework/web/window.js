// Sits between Blood's page code and the app. It adds what Blood's page code has no place for: how fingers
// move, which `vein.Touch` turns into scrolling, the address bar and back button, which follow the pages of
// `vein.pages`, and the messages between the app and the browser.
import { openWindow as open } from './blood_window.js'
export * from './blood_window.js'

const DOWN_MOVE_UP = [4, 3, 5]
const FINGER = 0x40000000 // vein.FINGER

let finger = false
let when = 0
for (const type of ['pointerdown', 'pointermove', 'pointerup', 'pointercancel']) {
  addEventListener(type, e => { finger = e.pointerType !== 'mouse'; when = e.timeStamp }, { capture: true, passive: true })
}

/// Starts Blood's window, and keeps hold of the app's own functions and its handle.
async function openApp(args) {
  const app = {}
  const instantiate = WebAssembly.instantiate
  WebAssembly.instantiate = async (...given) => {
    const { module, instance } = await instantiate.apply(WebAssembly, given)
    app.call = instance.exports
    const open_surface = (...size) => {
      lend(app, first(), (at, length) => { app.handle = instance.exports.open_surface(...size, at, length) })
      return app.handle
    }
    return { module, instance: { exports: { ...instance.exports, open_surface } } }
  }
  try { app.ui = await open(...args) } finally { WebAssembly.instantiate = instantiate }
  return app
}

/// Runs `use` with `bytes` bytes of the app's memory.
function borrow(app, bytes, use) {
  const at = app.call.blood_alloc(Math.max(bytes, 1), 16) >>> 0
  try { return use(at) } finally { app.call.blood_free(at, Math.max(bytes, 1)) }
}

/// Runs `use` with `bytes` copied into the app's memory.
function lend(app, bytes, use) {
  borrow(app, bytes.length, at => {
    new Uint8Array(app.call.memory.buffer, at, bytes.length).set(bytes)
    use(at, bytes.length)
  })
}

/// Makes the page draw. This event does nothing else.
const draw = () => document.querySelector('#surface').dispatchEvent(new PointerEvent('pointerleave'))

// A message is a name with some parts: how many parts, then the length and the bytes of each, as in
// framework/vein/wire.blood.
function pack(...parts) {
  const all = parts.map(p => (typeof p === 'string' ? new TextEncoder().encode(p) : p))
  const out = new Uint8Array(4 + all.reduce((n, p) => n + 4 + p.length, 0))
  const view = new DataView(out.buffer)
  view.setUint32(0, all.length, true)
  let at = 4
  for (const p of all) { view.setUint32(at, p.length, true); out.set(p, at + 4); at += 4 + p.length }
  return out
}

function unpack(bytes) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.length)
  const out = []
  let at = 0
  while (at < bytes.length) {
    const parts = []
    let left = view.getUint32(at, true)
    for (at += 4; left > 0; left--) {
      const length = view.getUint32(at, true)
      parts.push(bytes.slice(at + 4, at + 4 + length))
      at += 4 + length
    }
    out.push(parts)
  }
  return out
}

const night = matchMedia('(prefers-color-scheme: dark)')
const look = () => pack('look', night.matches ? 'dark' : 'light')

// What `Env.save` keeps. A browser can refuse to keep anything, and then the app works without it.
const KEPT = 'onevein:'
function kept() {
  try {
    return Object.keys(localStorage).filter(k => k.startsWith(KEPT))
      .map(k => pack('kept', k.slice(KEPT.length), localStorage.getItem(k)))
  } catch { return [] }
}
function keep(key, value) {
  try {
    if (value === null) localStorage.removeItem(KEPT + key)
    else localStorage.setItem(KEPT + key, value)
  } catch (e) { console.warn('OneVein could not save', key, e) }
}

/// What the app should know before it draws.
function first() {
  const all = [look(), ...kept()]
  const out = new Uint8Array(all.reduce((n, m) => n + m.length, 0))
  let at = 0
  for (const m of all) { out.set(m, at); at += m.length }
  return out
}

/// Sends a message to the app.
function tell(app, message) {
  lend(app, message, (at, length) => app.call.tell_app(app.handle, at, length))
  draw()
}

/// How long a server may stay silent, in milliseconds. The other platforms use the same time.
const PATIENCE = 30_000

/// What stops the requests that still run, by their number.
const asked = new Map()

/// Sends a request. The browser only lets a page read answers of servers that allow it (CORS).
async function ask(app, n, method, url, body, headers) {
  const stop = new AbortController()
  asked.set(n, stop)
  let slow = false
  const clock = setTimeout(() => { slow = true; stop.abort() }, PATIENCE)
  let answer
  try {
    const got = await fetch(url, {
      method, headers, body: method === 'GET' || !body.length ? undefined : body,
      signal: stop.signal, credentials: 'omit', cache: 'no-store',
    })
    clearTimeout(clock)
    answer = pack('answer', n, String(got.status), '', new Uint8Array(await got.arrayBuffer()))
  } catch (e) {
    clearTimeout(clock)
    if (stop.signal.aborted && !slow) return
    console.warn('OneVein: no answer from', url, e)
    answer = pack('answer', n, '0', slow ? 'slow' : navigator.onLine ? '' : 'offline', '')
  } finally { asked.delete(n) }
  tell(app, answer)
}

/// Does what the app asked for.
function handle(app, parts) {
  const text = i => new TextDecoder().decode(parts[i])
  if (text(0) === 'ask') {
    const headers = []
    for (let i = 5; i + 1 < parts.length; i += 2) headers.push([text(i), text(i + 1)])
    ask(app, text(1), text(2), text(3), parts[4], headers)
  }
  if (text(0) === 'stop') asked.get(text(1))?.abort()
  if (text(0) === 'keep') keep(text(1), text(2))
  if (text(0) === 'forget') keep(text(1), null)
  if (text(0) === 'look') {
    document.documentElement.style.colorScheme = text(1)
    document.documentElement.dataset.look = text(1)
    const colour = i => '#' + Number(text(i)).toString(16).padStart(6, '0')
    document.documentElement.style.setProperty('--ink', colour(2))
    document.documentElement.style.setProperty('--accent', colour(3))
    document.documentElement.style.setProperty('--muted', colour(4))
  }
}

/// Picks up what the app asked for since the last step.
function calls(app) {
  const room = 4096
  let got = null
  for (let at = 0, all = 1; at < all; at += room) {
    borrow(app, room, to => {
      all = app.call.app_calls(app.handle, at, to, room)
      if (all === 0) return
      got ??= new Uint8Array(all)
      got.set(new Uint8Array(app.call.memory.buffer, to, Math.min(room, all - at)), at)
    })
  }
  if (got) for (const parts of unpack(got)) handle(app, parts)
}

function path(app) {
  const room = 2048
  return borrow(app, room, at => {
    const length = app.call.page_path(app.handle, at, room)
    return length > room ? '' : new TextDecoder().decode(new Uint8Array(app.call.memory.buffer, at, length))
  })
}

function visit(app, back, path) {
  lend(app, new TextEncoder().encode(path), (at, length) => app.call.page_visit(app.handle, back, at, length))
}

const address = path => '#/' + encodeURI(path)
function linked() {
  try { return location.hash.startsWith('#/') ? decodeURI(location.hash.slice(2)) : '' } catch { return '' }
}

// Blood lays an input over every field, and the browser draws its text. It has to look like `vein.field`.
const style = document.createElement('style')
style.textContent = `
  #access input { font: 16px system-ui, sans-serif; padding: 0 14px; color: var(--ink, #18181b); caret-color: var(--accent, currentColor) }
  #access input::placeholder { color: var(--muted, #71717a); opacity: 1 }
  #access input:focus-visible { outline: 2px solid var(--accent, currentColor); outline-offset: 0; border-radius: 12px }
`
document.head.append(style)

// In the order of vein.Purpose and vein.Enter.
const PURPOSES = [
  { autocapitalize: 'sentences' }, { inputmode: 'email', autocapitalize: 'none' }, { inputmode: 'decimal' },
  { inputmode: 'url', autocapitalize: 'none' }, { type: 'password' },
]
const ENTERS = ['done', 'next', 'search', 'send', 'go']

/// Gives new inputs their hint and the right keyboard for a phone.
function prepareFields(app) {
  for (const input of document.querySelectorAll('#access input')) {
    const id = BigInt('0x' + input.dataset.id)
    if (!input.value && !input.placeholder) {
      input.placeholder = borrow(app, 512, at => {
        const length = app.call.field_hint(app.handle, id, at, 512)
        return new TextDecoder().decode(new Uint8Array(app.call.memory.buffer, at, length))
      })
    }
    if (input.enterKeyHint) continue
    const code = app.call.field_code(app.handle, id)
    for (const [name, value] of Object.entries(PURPOSES[code & 7] ?? {})) input.setAttribute(name, value)
    input.setAttribute('enterkeyhint', ENTERS[code >> 4] ?? 'done')
  }
}

/// Blood's page keeps the keys of an input to itself, so this tells the app about Enter. On a phone, Enter
/// also goes to the next field or closes the keyboard, as in `Host.entered`.
function followEnter(app) {
  const KEY = 7
  const ENTER = 13
  document.querySelector('#access').addEventListener('keydown', e => {
    const input = e.target
    if (e.key !== 'Enter' || e.isComposing || e.repeat || input.tagName !== 'INPUT') return
    e.preventDefault()
    app.ui.step(performance.now(), KEY, 0, ENTER)
    draw()
    if (!finger || document.activeElement !== input || input.enterKeyHint === 'send') return
    const all = [...document.querySelectorAll('#access input')]
    const next = input.enterKeyHint === 'next' ? all[all.indexOf(input) + 1] : null
    if (next) next.focus()
    else input.blur()
  })
}

/// Keeps the browser's history in step with the app's pages. Returns what to call after every step.
function followPages(app) {
  let depth = 0
  let turns = -1
  // How many times the browser will report a move this code made itself.
  let own = 0
  history.replaceState({ depth }, '')
  if (linked()) visit(app, 0, linked())

  function follow() {
    if (own) return
    turns = app.call.page_turns(app.handle)
    const now = app.call.page_depth(app.handle)
    if (now < depth) {
      own++
      history.go(now - depth)
      depth = now
      return
    }
    while (depth < now) history.pushState({ depth: ++depth }, '')
    history.replaceState({ depth }, '', address(path(app)))
  }

  addEventListener('popstate', e => {
    if (own) { own--; follow(); return }
    const to = e.state?.depth ?? 0
    const now = app.call.page_depth(app.handle)
    visit(app, to < now ? now - to : 0, linked())
    depth = to
    turns = app.call.page_turns(app.handle)
    draw()
  })
  return () => { if (app.call.page_turns(app.handle) !== turns) follow() }
}

export async function openWindow(...args) {
  const app = await openApp(args)
  const { ui } = app
  const step = ui.step
  const follow = followPages(app)
  night.addEventListener('change', () => tell(app, look()))
  ui.step = (now, kind = 0, mods = 0, a = 0, b = 0) => {
    const out = finger && DOWN_MOVE_UP.includes(kind)
      ? step.call(ui, when || now, kind, mods | FINGER, a, b)
      : step.call(ui, now, kind, mods, a, b)
    follow()
    calls(app)
    prepareFields(app)
    return out
  }
  followEnter(app)
  return ui
}
