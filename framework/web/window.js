// Sits between Blood's page code and the app. It adds what a phone's browser knows and Blood's page
// code does not pass on: whether the pointer is a finger, and when it moved. `vein.Touch` turns that
// into scrolling.
import { openWindow as open } from './blood_window.js'
export * from './blood_window.js'

const DOWN_MOVE_UP = [4, 3, 5]
const FINGER = 0x40000000 // vein.FINGER

let finger = false
let when = 0
for (const type of ['pointerdown', 'pointermove', 'pointerup', 'pointercancel']) {
  addEventListener(type, e => { finger = e.pointerType !== 'mouse'; when = e.timeStamp }, { capture: true, passive: true })
}

export async function openWindow(...args) {
  const ui = await open(...args)
  const step = ui.step
  ui.step = (now, kind = 0, mods = 0, a = 0, b = 0) =>
    finger && DOWN_MOVE_UP.includes(kind)
      ? step.call(ui, when || now, kind, mods | FINGER, a, b)
      : step.call(ui, now, kind, mods, a, b)
  return ui
}
