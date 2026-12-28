// Sits between Blood's page code and the app. It adds two things that Blood's page code has no place for:
// how fingers move, which `vein.Touch` turns into scrolling, and the address bar and back button, which
// follow the pages of `vein.pages`.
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
    const open_surface = (...size) => (app.handle = instance.exports.open_surface(...size))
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

function path(app) {
  const room = 2048
  return borrow(app, room, at => {
    const length = app.call.page_path(app.handle, at, room)
    return length > room ? '' : new TextDecoder().decode(new Uint8Array(app.call.memory.buffer, at, length))
  })
}

function visit(app, back, path) {
  const text = new TextEncoder().encode(path)
  borrow(app, text.length, at => {
    new Uint8Array(app.call.memory.buffer, at, text.length).set(text)
    app.call.page_visit(app.handle, back, at, text.length)
  })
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
    // Any event makes the page draw, and this one does nothing else.
    document.querySelector('#surface').dispatchEvent(new PointerEvent('pointerleave'))
  })
  return () => { if (app.call.page_turns(app.handle) !== turns) follow() }
}

export async function openWindow(...args) {
  const app = await openApp(args)
  const { ui } = app
  const step = ui.step
  const follow = followPages(app)
  ui.step = (now, kind = 0, mods = 0, a = 0, b = 0) => {
    const out = finger && DOWN_MOVE_UP.includes(kind)
      ? step.call(ui, when || now, kind, mods | FINGER, a, b)
      : step.call(ui, now, kind, mods, a, b)
    follow()
    return out
  }
  return ui
}
