// Notifications that the app plans itself. A browser can only show them while the page is open, because
// planning one for later would take a server.

/// The timers of the reminders that did not show yet, by their key.
const planned = new Map()

/// The longest a timer can wait, in milliseconds.
const LONGEST = 2 ** 31 - 1

/// Milliseconds until it is `minute` of the day again.
function until(minute) {
  const now = new Date()
  const next = new Date(now)
  next.setHours(Math.floor(minute / 60), minute % 60, 0, 0)
  if (next <= now) next.setDate(next.getDate() + 1)
  return next - now
}

/// Plans a notification. `daily` says that `when` is a minute of every day, and else it is in milliseconds from
/// now. `open` gets the page when the user clicks it. Returns whether the user allows it.
export async function remind({ key, title, text, page, daily, when }, open) {
  if (!globalThis.Notification || await Notification.requestPermission() !== 'granted') return false
  const show = () => {
    try {
      const note = new Notification(title, { body: text, tag: key, icon: 'icon-192.png' })
      note.onclick = () => { focus(); note.close(); if (page) open(page) }
    } catch (e) { console.warn('OneVein: this browser can not show', key, e) }
    if (daily) plan(until(when))
    else planned.delete(key)
  }
  const plan = wait => {
    clearTimeout(planned.get(key))
    planned.set(key, setTimeout(() => (wait > LONGEST ? plan(wait - LONGEST) : show()), Math.min(wait, LONGEST)))
  }
  plan(daily ? until(when) : when)
  return true
}

export function unremind(key) {
  clearTimeout(planned.get(key))
  planned.delete(key)
}
