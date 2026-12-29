// node web.mjs <folder with a finished web app> <name> [seconds]
//
// Opens the app in a new browser with an empty profile, scrolls it with real wheel events, and reads the processor
// time of every process of that browser. BROWSER is the browser's program, any one made from Chromium.
import { spawn } from "node:child_process"; import http from "node:http"; import fs from "node:fs"; import path from "node:path"; import os from "node:os"
const [dir, name, secs = "8"] = process.argv.slice(2)
const types = { ".html": "text/html", ".js": "text/javascript", ".mjs": "text/javascript", ".wasm": "application/wasm", ".json": "application/json", ".png": "image/png", ".webmanifest": "application/manifest+json" }
let bytes = 0, files = []
const server = http.createServer((q, r) => {
  let p = path.join(dir, decodeURIComponent(new URL(q.url, "http://x").pathname)); if (p.endsWith("/")) p += "index.html"
  if (!p.startsWith(path.resolve(dir)) || !fs.existsSync(p) || fs.statSync(p).isDirectory()) { r.writeHead(404); r.end(); return }
  const b = fs.readFileSync(p); bytes += b.length; files.push([path.relative(dir, p), b.length])
  r.writeHead(200, { "content-type": types[path.extname(p)] ?? "application/octet-stream", "cross-origin-opener-policy": "same-origin", "cross-origin-embedder-policy": "credentialless" }); r.end(b)
}).listen(0)
await new Promise((ok) => server.on("listening", ok))
const home = fs.mkdtempSync(path.join(os.tmpdir(), "cmp-"))
const program = process.env.BROWSER ?? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
const browser = spawn(program, ["--headless=new", `--user-data-dir=${home}`, "--remote-debugging-port=0", "--no-first-run", "--window-size=420,760", "--enable-unsafe-webgpu", "--disable-component-update", "--disable-background-networking", "--disable-extensions", "--disable-sync", "about:blank"], { stdio: ["ignore", "ignore", "pipe"] })
const url = await new Promise((ok) => { let s = ""; browser.stderr.on("data", (d) => { s += d; const m = s.match(/ws:\S+/); if (m) ok(m[0]) }) })
const ws = new WebSocket(url); await new Promise((ok) => (ws.onopen = ok))
let id = 0; const wait = new Map(), on = []
ws.onmessage = (m) => { const d = JSON.parse(m.data); if (d.id) { const w = wait.get(d.id); wait.delete(d.id); d.error ? w[1](new Error(JSON.stringify(d.error))) : w[0](d.result) } else on.forEach((f) => f(d)) }
const call = (method, params = {}, sessionId) => new Promise((ok, no) => { wait.set(++id, [ok, no]); ws.send(JSON.stringify({ id, method, params, sessionId })) })
const sleep = (ms) => new Promise((ok) => setTimeout(ok, ms))
const cpu = async () => (await call("SystemInfo.getProcessInfo")).processInfo
const sum = (a, b) => { const out = {}; for (const p of b) { const was = a.find((x) => x.id === p.id)?.cpuTime ?? 0; out[p.type] = (out[p.type] ?? 0) + p.cpuTime - was } return out }
try {
  const { targetInfos } = await call("Target.getTargets"); const page = targetInfos.find((t) => t.type === "page")
  const { sessionId: s } = await call("Target.attachToTarget", { targetId: page.targetId, flatten: true })
  on.push((d) => { if (d.method === "Runtime.consoleAPICalled" && d.params.type === "error") console.log("console:", JSON.stringify(d.params.args.map((a) => a.value ?? a.description)).slice(0, 300)); if (d.method === "Runtime.exceptionThrown") console.log("page error:", JSON.stringify(d.params.exceptionDetails.exception?.description ?? "").slice(0, 300)) })
  await call("Page.enable", {}, s); await call("Runtime.enable", {}, s); await call("Performance.enable", { timeDomain: "threadTicks" }, s)
  await call("Page.addScriptToEvaluateOnNewDocument", { source: "window.__raf = []; const go = window.requestAnimationFrame.bind(window); (function tick(t){ __raf.push(t); go(tick) })(0);" }, s)
  await call("Emulation.setDeviceMetricsOverride", { width: 420, height: 760, deviceScaleFactor: 2, mobile: false }, s)
  const start = Date.now(); await call("Page.navigate", { url: `http://localhost:${server.address().port}/` }, s)
  // The first picture of the page that is more than one plain colour.
  let shown = 0
  for (let i = 0; i < 200 && !shown; i++) { const got = await call("Page.captureScreenshot", { format: "png" }, s).catch(() => null); if (got && got.data.length > 24000) shown = Date.now() - start; else await sleep(5) }
  await sleep(1500)
  const gpu = await call("Runtime.evaluate", { expression: `(()=>{const c=document.createElement('canvas').getContext('webgl2');const e=c&&c.getExtension('WEBGL_debug_renderer_info');return (e?c.getParameter(e.UNMASKED_RENDERER_WEBGL):'none')+' webgpu '+!!navigator.gpu+' isolated '+crossOriginIsolated+' size '+innerWidth+'x'+innerHeight+' x'+devicePixelRatio})()`, returnByValue: true }, s)
  fs.writeFileSync(`${name}-start.png`, Buffer.from((await call("Page.captureScreenshot", { format: "png" }, s)).data, "base64"))
  const a = await cpu(), m0 = (await call("Performance.getMetrics", {}, s)).metrics, f0 = (await call("Runtime.evaluate", { expression: "__raf.length", returnByValue: true }, s)).result.value, t0 = Date.now()
  let sent = 0
  while (Date.now() - t0 < +secs * 1000) { call("Input.dispatchMouseEvent", { type: "mouseWheel", x: 200, y: 500, deltaX: 0, deltaY: 48 }, s).catch(() => {}); sent++; await sleep(Math.max(0, t0 + sent * 16.667 - Date.now())) }
  const b = await cpu(), m1 = (await call("Performance.getMetrics", {}, s)).metrics, secsRun = (Date.now() - t0) / 1000
  const f = (await call("Runtime.evaluate", { expression: `(()=>{const r=__raf.slice(${f0}),g=r.slice(1).map((x,i)=>x-r[i]).sort((a,b)=>a-b);return {n:r.length,mid:g[g.length>>1],p99:g[Math.floor(g.length*.99)],late:g.filter(x=>x>25).length}})()`, returnByValue: true }, s)).result.value
  fs.writeFileSync(`${name}-end.png`, Buffer.from((await call("Page.captureScreenshot", { format: "png" }, s)).data, "base64"))
  const got = (n) => m1.find((x) => x.name === n).value - m0.find((x) => x.name === n).value
  const used = sum(a, b); await sleep(800)
  const idle = await cpu(); await sleep(1000); const rest = sum(idle, await cpu())
  console.log(name, "|", gpu.result.value)
  console.log(JSON.stringify({ name, downloaded_kb: Math.round(bytes / 1024), first_picture_ms: shown, frames: f.n, fps: +(f.n / secsRun).toFixed(1), gap_p99: +f.p99.toFixed(1), late: f.late, page_main_thread_ms_per_frame: +(got("TaskDuration") * 1000 / f.n).toFixed(2), cpu_ms_per_frame: Object.fromEntries(Object.entries(used).map(([k, v]) => [k, +(v * 1000 / f.n).toFixed(2)])), idle_cpu_percent: Object.fromEntries(Object.entries(rest).map(([k, v]) => [k, +(v * 100).toFixed(1)])), js_heap_mb: +(m1.find((x) => x.name === "JSHeapUsedSize").value / 1048576).toFixed(1) }))
  console.log("files", files.map(([n, b]) => `${n}:${Math.round(b / 1024)}k`).join(" "))
} catch (e) { console.log("failed", e.message) }
browser.kill(); server.close(); setTimeout(() => { fs.rmSync(home, { recursive: true, force: true, maxRetries: 5 }); process.exit(0) }, 700)
