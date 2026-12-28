// Where the device is. The browser asks the user, and only tells pages that came over https or from this computer.

/// How long the browser may look, in milliseconds. The other platforms use the same time.
const PATIENCE = 30_000

/// Finds out where the device is, once. Returns the place as `vein.Place` reads it, or why there is none.
export function find(exact) {
  if (!navigator.geolocation) return Promise.resolve({ why: 'no place' })
  return new Promise(done => navigator.geolocation.getCurrentPosition(
    ({ coords }) => done({ place: JSON.stringify({ lat: coords.latitude, lon: coords.longitude, within: Math.round(coords.accuracy) }) }),
    error => {
      console.warn('OneVein: no location:', error.message)
      done({ why: error.code === error.PERMISSION_DENIED ? 'not allowed' : 'no place' })
    },
    { enableHighAccuracy: exact, timeout: PATIENCE, maximumAge: exact ? 0 : 60_000 },
  ))
}
