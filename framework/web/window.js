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

/// What the app should know before it draws.
const first = () => look()

/// Sends a message to the app.
function tell(app, message) {
  lend(app, message, (at, length) => app.call.tell_app(app.handle, at, length))
  draw()
}

/// Does what the app asked for.
function handle(app, parts) {
  const text = i => new TextDecoder().decode(parts[i])
  if (text(0) === 'look') {
    document.documentElement.style.colorScheme = text(1)
    document.documentElement.dataset.look = text(1)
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
    return out
  }
  return ui
}
