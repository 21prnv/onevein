// Sits between Blood's page code and the app. It adds what Blood's page code has no place for: how fingers
// move, which `vein.Touch` turns into scrolling, the address bar and back button, which follow the pages of
// `vein.pages`, pictures, and the messages between the app and the browser.
import { QUAD_OVERLAY } from './abi.js'
import { APP } from './app.js'
import { decodeHalf } from './render.js'
import { openWindow as open } from './blood_window.js'
import * as photos from './photo.js'
import * as places from './place.js'
import * as reminders from './remind.js'
export * from './blood_window.js'

const DOWN_MOVE_UP = [4, 3, 5]
const FINGER = 0x40000000 // vein.FINGER
const PULL = 0x20000000 // vein.PULL

let finger = false
let when = 0
for (const type of ['pointerdown', 'pointermove', 'pointerup', 'pointercancel']) {
  addEventListener(type, e => { finger = e.pointerType !== 'mouse'; when = e.timeStamp }, { capture: true, passive: true })
}

/// Starts Blood's window, and keeps hold of the app's own functions and its handle.
async function openApp(args) {
  const app = {}
  const instantiate = WebAssembly.instantiate
  WebAssembly.instantiate = async bytes => {
    const code = await WebAssembly.compile(bytes)
    // The code also names functions of Blood's windows on other platforms. It never gets to them here.
    const env = Object.fromEntries(WebAssembly.Module.imports(code).map(({ name }) => [name, () => { throw Error(`There is no ${name} in a browser`) }]))
    env.onevein_width = (...text) => width(app, ...text)
    const instance = await instantiate(code, { env })
    app.call = instance.exports
    const open_surface = (...size) => {
      lend(app, first(), (at, length) => { app.handle = instance.exports.open_surface(...size, at, length) })
      return app.handle
    }
    // Blood's page refuses an app that asks the browser for anything, so it gets to see an empty one.
    const module = new WebAssembly.Module(new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0]))
    return { module, instance: { exports: { ...instance.exports, open_surface } } }
  }
  try { app.ui = await open(...args) } finally { WebAssembly.instantiate = instantiate }
  return app
}

/// The fonts of `ui.FACE_*`, as in `FACES` of Blood's `render.js`.
const FACES = ['400 {}px system-ui,sans-serif', '500 {}px system-ui,sans-serif', '600 {}px system-ui,sans-serif', '700 {}px system-ui,sans-serif', '400 {}px ui-monospace,SFMono-Regular,Menlo,monospace', '300 {}px system-ui,sans-serif', '400 {}px ui-monospace,SFMono-Regular,Menlo,monospace']
const ruler = document.createElement('canvas').getContext('2d')
const letters = new TextDecoder()
/// How wide the text at `at` in the app's memory is on one line.
function width(app, at, length, size, face) {
  ruler.font = (FACES[face] ?? FACES[0]).replace('{}', size)
  return ruler.measureText(letters.decode(new Uint8Array(app.call.memory.buffer, at, length))).width
}

const ROOM = 4096

/// Runs `use` with `bytes` bytes of the app's memory.
function borrow(app, bytes, use) {
  // A frame that waits to be painted lies in this memory too, and moves if the memory has to grow. So small
  // things, which are all that come up during a frame, always use the same place.
  if (bytes <= ROOM) return use(app.room ??= app.call.blood_alloc(ROOM, 16) >>> 0)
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

/// What the next step is about, if not what Blood's page says.
let instead = null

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

// What `Env.save` keeps. A browser can refuse to keep anything, and then the app works without it. All apps at
// one address share its storage, such as those in the folders of one website, so the ID of the app is in the name.
const KEPT = `onevein:${APP}:`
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

// Where the state of the app waits while the page loads a new version of it.
const BEFORE = `onevein.before:${APP}`

/// Asks `onevein run` twice a second whether there is a new version. Only its own pages call this.
export async function live() {
  const version = async () => (await fetch('live', { cache: 'no-store' })).text()
  const mine = await version()
  const ask = async () => {
    let wait = 500
    try {
      if (await version() !== mine) {
        if (running) tell(running, pack('leave'))
        else location.reload()
        return
      }
    } catch { wait = 3000 }
    setTimeout(ask, wait)
  }
  setTimeout(ask, 500)
}
let running = null

/// What the app should know before it draws.
function first() {
  const all = [look(), ...kept()]
  const before = sessionStorage.getItem(BEFORE)
  sessionStorage.removeItem(BEFORE)
  if (before) all.push(pack('state', before))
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

/// Sends a request, with a photo in place of `body` if there is the name of one. The browser only lets a page
/// read answers of servers that allow it (CORS).
async function ask(app, n, method, url, body, photo, headers) {
  const stop = new AbortController()
  asked.set(n, stop)
  let slow = false
  const clock = setTimeout(() => { slow = true; stop.abort() }, PATIENCE)
  let answer
  try {
    if (photo) body = await photos.find(photo)
    if (!body) {
      clearTimeout(clock)
      return tell(app, pack('answer', n, '0', 'no photo', ''))
    }
    const got = await fetch(url, {
      method, headers, body: method === 'GET' || !(body.length || body.size) ? undefined : body,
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

/// The pictures the app wants, by their number. A picture that still loads is `null`.
const pictures = new Map()

/// Loads a picture and fits it in `w` x `h` points, or cuts it to them. The page paints it itself, so the app
/// only hears that it is there.
async function picture(app, n, from, w, h, inside) {
  const image = new Image()
  pictures.set(n, null)
  let got = null
  try {
    const own = photos.isPhoto(from) ? URL.createObjectURL(await photos.find(from) ?? new Blob()) : ''
    image.src = own || (/^https?:/.test(from) ? from : new URL('assets/' + from, import.meta.url).href)
    try { await image.decode() } finally { URL.revokeObjectURL(own) }
    const { naturalWidth: wide, naturalHeight: high } = image
    const scale = Math.min(devicePixelRatio, 3)
    const k = (inside ? Math.min : Math.max)(w / wide, h / high)
    // How much of the picture shows, and how much of the box it takes.
    const [cutW, cutH] = [Math.min(wide, w / k), Math.min(high, h / k)]
    const small = Math.min(1, k * scale)
    const bitmap = await createImageBitmap(image, Math.round((wide - cutW) / 2), Math.round((high - cutH) / 2), Math.round(cutW), Math.round(cutH), {
      resizeWidth: Math.max(1, Math.round(cutW * small)), resizeHeight: Math.max(1, Math.round(cutH * small)), resizeQuality: 'high',
    })
    got = { bitmap, w: cutW * k / w, h: cutH * k / h }
  } catch (e) { console.warn('OneVein: no picture from', from, e) }
  if (!pictures.has(n)) { got?.bitmap.close(); return }
  if (got) pictures.set(n, got)
  else pictures.delete(n)
  tell(app, pack('picture', String(n), String(got?.bitmap.width ?? 0), String(got?.bitmap.height ?? 0), ''))
}

function drop(n) {
  pictures.get(n)?.bitmap.close()
  pictures.delete(n)
}

// Blood's page does not paint pictures yet. It does paint text in the right order between the shapes, and cut
// to the right shape, so a picture goes along as a line of text with this letter in front, which stands for
// no writing in any language. `fillText` then paints the picture instead.
const MARK = '\ue000'
const paints = []
const fillText = CanvasRenderingContext2D.prototype.fillText
CanvasRenderingContext2D.prototype.fillText = function (text, ...at) {
  const p = typeof text === 'string' && text.startsWith(MARK) ? paints[text.slice(1)] : null
  if (!p) return fillText.call(this, text, ...at)
  this.globalAlpha = p.alpha
  this.drawImage(p.bitmap, p.x, p.y, p.w, p.h)
}

/// Puts the pictures of a frame in front of its text. An image takes 64 bytes: its place, its clip and its
/// uv, each four floats, its alpha as four halves, and then its number and its flags. A clip takes 32: its
/// place and its corners.
function addPictures(frame) {
  paints.length = 0
  if (!frame.imageCount) return
  const all = new DataView(frame.images.buffer, frame.images.byteOffset, frame.imageCount * 64)
  const clips = new DataView(frame.clips.buffer, frame.clips.byteOffset, frame.clipCount * 32)
  const four = (from, at) => [0, 4, 8, 12].map(i => from.getFloat32(at + i, true))
  const runs = []
  for (let at = 0; at < all.byteLength; at += 64) {
    const got = pictures.get(all.getUint32(at + 56, true))
    if (!got) continue
    const flags = all.getUint32(at + 60, true)
    const [x, y, w, h] = four(all, at)
    const slot = flags & 32 ? (flags >>> 16) * 32 : -1
    if (slot >= 0 && slot + 32 > clips.byteLength) continue
    paints.push({
      bitmap: got.bitmap, alpha: decodeHalf(all.getUint16(at + 48, true)),
      x: x + w * (1 - got.w) / 2, y: y + h * (1 - got.h) / 2, w: w * got.w, h: h * got.h,
    })
    runs.push({
      x, y, w, h, bounds: slot < 0 ? four(all, at + 16) : four(clips, slot), radii: slot < 0 ? null : four(clips, slot + 16),
      band: flags >> 8 & 255, overlay: (flags & QUAD_OVERLAY) !== 0,
      size: 1, scaleY: 1, face: 0, weight: 400, align: 0, ink: '#000', text: MARK + (paints.length - 1),
    })
  }
  frame.runs.unshift(...runs)
}

/// Opens a link outside of the app. The mail and phone apps open without a new tab.
function launch(link) {
  if (/^https?:/i.test(link)) window.open(link, '_blank', 'noopener')
  else location.href = link
}

/// Offers the browser's ways to send text or a link. Without any, it is copied, and the user reads that.
async function share(what) {
  const all = /^https?:/i.test(what) ? { url: what } : { text: what }
  if (navigator.canShare?.(all)) return navigator.share(all).catch(() => {})
  if (await copy(what)) say('Copied')
}

async function copy(what) {
  try {
    await navigator.clipboard.writeText(what)
    return true
  } catch (error) {
    console.warn('OneVein could not copy:', error)
    return false
  }
}

/// Shows a few words at the bottom of the page for two seconds.
function say(words) {
  const box = document.createElement('div')
  box.role = 'status'
  box.textContent = words
  box.style.cssText = 'position:fixed;left:50%;bottom:32px;transform:translateX(-50%);padding:10px 18px;border-radius:99px;background:var(--ink);color:var(--paper);font:14px system-ui,sans-serif'
  document.body.append(box)
  setTimeout(() => box.remove(), 2000)
}

/// Milliseconds on, off and on. Only some phones do this.
const FEELS = { Tap: [10], Done: [15, 60, 15], Wrong: [40, 60, 40] }

/// Does what the app asked for.
function handle(app, parts) {
  const text = i => new TextDecoder().decode(parts[i])
  if (text(0) === 'ask') {
    const headers = []
    for (let i = 6; i + 1 < parts.length; i += 2) headers.push([text(i), text(i + 1)])
    ask(app, text(1), text(2), text(3), parts[4], text(5), headers)
  }
  if (text(0) === 'picture') picture(app, Number(text(1)), text(2), Number(text(3)), Number(text(4)), text(5) === 'inside')
  if (text(0) === 'unwanted') drop(Number(text(1)))
  if (text(0) === 'launch') launch(text(1))
  if (text(0) === 'share') share(text(1))
  if (text(0) === 'copy') copy(text(1))
  if (text(0) === 'buzz') navigator.vibrate?.(FEELS[text(1)])
  if (text(0) === 'photo') {
    photos.ask(text(2) === 'camera').then(({ name, why }) => tell(app, pack('picked', text(1), name ? '200' : '0', why ?? '', name ?? '')))
  }
  if (text(0) === 'remind') {
    const what = { key: text(2), title: text(3), text: text(4), page: text(5), daily: text(6) === 'daily', when: Number(text(7)) }
    reminders.remind(what, page => tell(app, pack('visit', page))).then(yes => tell(app, pack('answer', text(1), yes ? '200' : '0', yes ? '' : 'no notes', '')))
  }
  if (text(0) === 'unremind') reminders.unremind(text(1))
  if (text(0) === 'locate') {
    places.find(text(2) === 'spot').then(({ place, why }) => tell(app, pack('answer', text(1), place ? '200' : '0', why ?? '', place ?? '')))
  }
  if (text(0) === 'discard') photos.discard(text(1))
  if (text(0) === 'note') console.info('OneVein:', text(1))
  if (text(0) === 'state') {
    sessionStorage.setItem(BEFORE, text(1))
    location.reload()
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
  let got = null
  for (let at = 0, all = 1; at < all; at += ROOM) {
    borrow(app, ROOM, to => {
      all = app.call.app_calls(app.handle, at, to, ROOM)
      if (all === 0) return
      got ??= new Uint8Array(all)
      got.set(new Uint8Array(app.call.memory.buffer, to, Math.min(ROOM, all - at)), at)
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

// Blood lays an input over every field, and the browser draws its text. It has to look like `vein.field` and
// `vein.area`.
const style = document.createElement('style')
style.textContent = `
  #access input { font: 16px system-ui, sans-serif; padding: 0 14px; color: var(--ink, #18181b); caret-color: var(--accent, currentColor) }
  #access textarea { font: 16px/20px system-ui, sans-serif; padding: 10px 14px; margin: 0; border: 0; background: none; color: var(--ink, #18181b); caret-color: var(--accent, currentColor); position: absolute; pointer-events: auto; resize: none; overscroll-behavior: contain; user-select: text }
  #access input { touch-action: pan-x }
  #access input::placeholder, #access textarea::placeholder { color: var(--muted, #71717a); opacity: 1 }
  #access textarea:focus-visible, #access input:focus-visible { outline: 2px solid var(--accent, currentColor); outline-offset: 0; border-radius: 12px }
`
document.head.append(style)

// In the order of vein.Purpose and vein.Enter.
const PURPOSES = [
  { autocapitalize: 'sentences' }, { inputmode: 'email', autocapitalize: 'none' }, { inputmode: 'decimal' },
  { inputmode: 'url', autocapitalize: 'none' }, { type: 'password' },
]
const ENTERS = ['done', 'next', 'search', 'send', 'go']

/// Blood's page asks this which element a new field needs. See `build_web` in cli/build.blood.
globalThis.oneveinField = id => (running?.call.field_code(running.handle, id) === 0 ? 'textarea' : 'input')

/// Whether the text of a field scrolls inside of it, because the field may not grow any more.
const rolls = field => field.tagName === 'TEXTAREA' && field.scrollHeight > field.clientHeight + 1

/// Cuts a field with several lines where its page is cut. Its ring shows around the sides that are not.
function cutField(app, field, id) {
  const roll = rolls(field)
  field.style.overflowY = roll ? 'auto' : 'hidden'
  field.style.touchAction = roll ? 'pan-y' : 'none'
  borrow(app, 16, at => {
    if (!app.call.field_cut(app.handle, id, at, 4)) return
    const cut = [...new Float32Array(app.call.memory.buffer, at, 4)]
    field.style.clipPath = `inset(${cut.map(n => (n > 0.5 ? n : -4) + 'px').join(' ')})`
  })
}

/// Gives new inputs their hint and the right keyboard for a phone.
function prepareFields(app) {
  for (const input of document.querySelectorAll('#access input, #access textarea')) {
    const id = BigInt('0x' + input.dataset.id)
    if (!input.value && !input.placeholder) {
      input.placeholder = borrow(app, 512, at => {
        const length = app.call.field_hint(app.handle, id, at, 512)
        return new TextDecoder().decode(new Uint8Array(app.call.memory.buffer, at, length))
      })
    }
    if (input.tagName === 'TEXTAREA') cutField(app, input, id)
    if (input.enterKeyHint) continue
    if (input.tagName === 'TEXTAREA') {
      input.setAttribute('enterkeyhint', 'enter')
      // The browser edits and undoes the text itself, and Blood's page picks up what changed.
      input.onbeforeinput = input.onpaste = input.onkeydown = null
      continue
    }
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
    if (e.key !== 'Enter' || e.isComposing || e.repeat) return
    if (input.tagName === 'TEXTAREA') {
      if (finger || e.shiftKey || !app.call.enter_sends(app.handle)) return
      e.preventDefault()
      app.ui.step(performance.now(), KEY, 0, ENTER)
      draw()
      return
    }
    if (input.tagName !== 'INPUT') return
    e.preventDefault()
    app.ui.step(performance.now(), KEY, 0, ENTER)
    draw()
    if (!finger || document.activeElement !== input || input.enterKeyHint === 'send') return
    if (input.enterKeyHint === 'next' && goAway(app, false)) return
    const all = [...document.querySelectorAll('#access input, #access textarea')]
    const next = input.enterKeyHint === 'next' ? all[all.indexOf(input) + 1] : null
    if (next) next.focus()
    else input.blur()
  })
}

/// A finger that starts on a field moves the page, as it does anywhere else. A tap opens the keyboard, and the
/// browser does that.
function dragFields(app) {
  const access = document.querySelector('#access')
  const surface = document.querySelector('#surface')
  let start = null
  const point = e => {
    const box = surface.getBoundingClientRect()
    return [e.clientX - box.left, e.clientY - box.top]
  }
  const step = (kind, [x, y]) => {
    instead = [kind, PULL, Math.round(x * 16), Math.round(y * 16)]
    draw()
  }
  const [DOWN, MOVE, UP] = DOWN_MOVE_UP
  access.addEventListener('pointerdown', e => {
    if (e.pointerType === 'mouse' || !e.isPrimary || !/^(INPUT|TEXTAREA)$/.test(e.target.tagName)) return
    e.stopPropagation()
    start = { at: point(e), moves: false }
  }, true)
  access.addEventListener('pointermove', e => {
    if (!start || !e.isPrimary) return
    e.stopPropagation()
    const now = point(e)
    const [across, down] = [Math.abs(now[0] - start.at[0]), Math.abs(now[1] - start.at[1])]
    if (!start.moves) {
      if (down < 10 || across > down || rolls(e.target)) return
      start.moves = true
      step(DOWN, start.at)
    }
    step(MOVE, now)
  }, true)
  for (const type of ['pointerup', 'pointercancel']) {
    access.addEventListener(type, e => {
      if (!start || !e.isPrimary) return
      e.stopPropagation()
      if (start.moves) step(UP, point(e))
      start = null
    }, true)
  }
  // The wheel moves the page too, unless the text itself has to scroll.
  access.addEventListener('wheel', e => { if (rolls(e.target)) e.stopPropagation() }, { passive: true })
  // The browser would move the page to show the caret. The app does that itself.
  document.addEventListener('scroll', e => {
    const box = e.target === document ? document.scrollingElement : e.target
    if (!/^(INPUT|TEXTAREA)$/.test(box.tagName)) box.scrollTop = box.scrollLeft = 0
  }, true)
}

/// Scrolls the next control into sight and gives it the focus. Returns whether it was out of sight. The browser
/// does not know of it then.
function goAway(app, backwards) {
  const before = document.activeElement
  if (!app.call.tab_away(app.handle, backwards)) return false
  // It takes some frames. They are drawn at once, so that the next letter goes to the new field.
  for (let i = 0; i < 8 && document.activeElement === before; i++) {
    app.ui.step(performance.now())
    draw()
  }
  return true
}

function followTab(app) {
  document.addEventListener('keydown', e => {
    if (e.key !== 'Tab' || e.isComposing || e.ctrlKey || e.altKey || e.metaKey || !goAway(app, e.shiftKey)) return
    e.preventDefault()
    e.stopImmediatePropagation()
  }, true)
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
  running = app
  night.addEventListener('change', () => tell(app, look()))
  ui.step = (now, kind = 0, mods = 0, a = 0, b = 0) => {
    if (instead) [kind, mods, a, b] = instead
    instead = null
    const out = finger && DOWN_MOVE_UP.includes(kind)
      ? step.call(ui, when || now, kind, mods | FINGER, a, b)
      : step.call(ui, now, kind, mods, a, b)
    addPictures(out)
    follow()
    calls(app)
    // Blood's page lays the fields out after this step.
    queueMicrotask(() => prepareFields(app))
    return out
  }
  followEnter(app)
  followTab(app)
  dragFields(app)
  return ui
}
