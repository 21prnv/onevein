// Photos the user takes or picks. The page keeps each one as an upright JPEG in the browser's database. Coding
// it again also drops where it was taken, which people do not expect to send along.

import { APP } from './app.js'

/// The longest side a photo keeps, in pixels. The other platforms use the same.
const LARGEST = 4096

/// What the names of photos start with, as in framework/vein/photo.blood.
const PHOTO = 'photo:'
export const isPhoto = name => name.startsWith(PHOTO)

/// The photos of this visit. A browser can refuse to keep anything, and then these are all there is.
const near = new Map()

let shelf = null
const database = () => shelf ??= new Promise((done, fail) => {
  const open = indexedDB.open(`onevein:${APP}`, 1)
  open.onupgradeneeded = () => open.result.createObjectStore('photos')
  open.onsuccess = () => done(open.result)
  open.onerror = () => fail(open.error)
})

/// Runs one step on the database, and returns what came out.
async function step(mode, use) {
  const photos = (await database()).transaction('photos', mode).objectStore('photos')
  return new Promise((done, fail) => {
    const work = use(photos)
    work.onsuccess = () => done(work.result)
    work.onerror = () => fail(work.error)
  })
}

/// The photo with this name, or undefined if it is not there any more.
export async function find(name) {
  return near.get(name) ?? await step('readonly', photos => photos.get(name)).catch(() => undefined)
}

export function discard(name) {
  near.delete(name)
  step('readwrite', photos => photos.delete(name)).catch(() => {})
}

async function keep(file) {
  const photo = await createImageBitmap(file, { imageOrientation: 'from-image' })
  const k = Math.min(1, LARGEST / Math.max(photo.width, photo.height))
  const page = document.createElement('canvas')
  page.width = Math.max(1, Math.round(photo.width * k))
  page.height = Math.max(1, Math.round(photo.height * k))
  const pen = page.getContext('2d')
  // A JPEG can not be see-through.
  pen.fillStyle = '#fff'
  pen.fillRect(0, 0, page.width, page.height)
  pen.drawImage(photo, 0, 0, page.width, page.height)
  photo.close()
  const small = await new Promise(done => page.toBlob(done, 'image/jpeg', 0.9))
  if (!small) throw new Error('The browser could not make a JPEG')
  const name = `${PHOTO}${Array.from(crypto.getRandomValues(new Uint8Array(16)), b => b.toString(16).padStart(2, '0')).join('')}.jpg`
  near.set(name, small)
  await step('readwrite', photos => photos.put(small, name)).catch(e => console.warn('OneVein: this photo is gone when the page closes', e))
  return name
}

/// Lets the user take a photo with the camera, or pick one. Only a phone's browser opens the camera itself.
/// Returns the name of the photo, or why there is none.
export function ask(camera) {
  const input = document.createElement('input')
  input.type = 'file'
  input.accept = 'image/*'
  if (camera) input.setAttribute('capture', 'environment')
  return new Promise(done => {
    input.oncancel = () => done({ why: 'cancelled' })
    input.onchange = async () => {
      if (!input.files.length) return done({ why: 'cancelled' })
      try { done({ name: await keep(input.files[0]) }) } catch (e) {
        console.warn('OneVein: that photo could not be read', e)
        done({ why: 'no photo' })
      }
    }
    input.click()
  })
}
