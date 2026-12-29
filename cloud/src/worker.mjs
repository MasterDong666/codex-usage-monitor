import { DurableObject } from 'cloudflare:workers'
import { run } from './monitor.mjs'

export class RadarMonitor extends DurableObject {
  // Awaiting fetch() yields a Durable Object. Serialize writes across cron,
  // manual checks and tests without blocking the DO input gate for long I/O.
  tail = Promise.resolve()
  perform(action) {
    if (action === 'status') return run(this.ctx.storage, this.env.BARK_KEY, action)
    const task = this.tail.then(() => run(this.ctx.storage, this.env.BARK_KEY, action))
    this.tail = task.then(() => {}, () => {})
    return task
  }
}

function monitor(env) {
  return env.MONITOR.getByName('thsottiaux')
}

const reply = (code, data = { ok: false }) => Response.json(data, {
  status: code, headers: { 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' }
})

export default {
  async scheduled(_event, env) {
    const result = await monitor(env).perform('cron')
    if (result.code !== 200 || result.data.error) throw new Error('Monitor unavailable')
  },
  async fetch(request, env) {
    const addr = new URL(request.url)
    const action = new Map([
      ['GET /v1/status', 'status'], ['POST /v1/test', 'test'], ['POST /v1/check', 'check']
    ]).get(request.method + ' ' + addr.pathname)
    const hasBody = request.body !== null && (request.headers.get('content-length') !== '0' ||
      request.headers.has('transfer-encoding'))
    if (!action || addr.search || hasBody) return reply(404)
    if (!/^[0-9a-f]{64}$/.test(env.RADAR_TOKEN ?? '')) return reply(503)
    const auth = request.headers.get('authorization') || ''
    const encoder = new TextEncoder()
    if (!/^Bearer [0-9a-f]{64}$/.test(auth) ||
        !crypto.subtle.timingSafeEqual(encoder.encode(auth.slice(7)), encoder.encode(env.RADAR_TOKEN))) {
      return reply(401)
    }
    try {
      const { code, data } = await monitor(env).perform(action)
      return reply(code, data)
    } catch {
      return reply(503)
    }
  }
}
