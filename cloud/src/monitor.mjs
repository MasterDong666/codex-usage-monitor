import { classify } from './rules.mjs'
import { readFeed } from './feeds.mjs'

const minute = 60000
const priority = { upcoming: 0, completed: 1, adjustment: 2 }
const byPriority = (a, b) => priority[a.kind] - priority[b.kind] || b.published - a.published
const live = (item, now) => item.expected ? item.expected > now : now - item.published < 120 * minute

export function beijing(ms) {
  return new Date(ms + 8 * 3600000).toISOString().slice(5, 16).replace('T', ' ')
}

export function message(item) {
  const time = item.expected ? item.timing + ' ' + beijing(item.expected) : '预计时间未知'
  const info = item.kind === 'upcoming' ? time + ' · ' : ''
  const body = info + '发布 ' + beijing(item.published) + '（北京时间）\n' +
    '套餐 ' + (item.plans || '未知') + ' · 范围 ' + (item.scope || '未知') +
    (item.kind === 'completed' ? '\n个人额度请在 Mac 上核实' : '')
  return {
    title: 'Codex Radar · ' + item.summary, body,
    level: item.kind === 'upcoming' ? 'timeSensitive' : 'active',
    url: 'https://x.com/thsottiaux/status/' + item.id
  }
}

export function validKey(key) {
  return typeof key === 'string' && /^[A-Za-z0-9_-]{8,128}$/.test(key)
}

export async function bark(key, payload, fetcher = fetch) {
  if (!validKey(key)) return false
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), 7000)
  try {
    const response = await fetcher('https://api.day.app/push', {
      method: 'POST', redirect: 'manual', signal: controller.signal,
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ ...payload, device_key: key, group: 'Codex Radar' })
    })
    if (response.status !== 200 || response.redirected || !response.body ||
        Number(response.headers.get('content-length')) > 8192) return false
    const reader = response.body.getReader()
    let text = '', size = 0
    const decoder = new TextDecoder()
    for (;;) {
      const { done, value } = await reader.read()
      if (done) return JSON.parse(text + decoder.decode())?.code === 200
      size += value.byteLength
      if (size > 8192) { controller.abort(); return false }
      text += decoder.decode(value, { stream: true })
    }
  } catch {
    return false
  } finally {
    clearTimeout(timer)
  }
}

export function status(s, key) {
  const { lastAttempt = null, lastSuccess = null, lastPush = null, lastTest = null,
    source = null, failures = 0, error = null } = s
  return { ok: true, configured: validKey(key), lastAttempt, lastSuccess, lastPush, lastTest,
    source, failures, pending: s.queue?.length ?? 0, error, intervalMinutes: 5 }
}

// Ignore backlog on first use. Remember IDs even when a post has no signal.
// A different provider can introduce older, previously unseen replies.
function ingest(s, feed, now) {
  const seen = new Set(s.seen)
  const cutoff = Math.max(s.started - 5 * minute, now - 120 * minute)
  s.completions = (s.completions || []).filter(c => c.published >= cutoff)
  const superseded = old => old.kind === 'upcoming' && s.completions.some(c =>
    old.published < c.published && old.plans === c.plans && old.scope === c.scope)
  for (const post of [...feed.posts].reverse()) {
    if (seen.has(post.id)) continue
    seen.add(post.id)
    if (post.published < cutoff) continue
    const signals = classify(post.text, post.published)
    for (const signal of signals) {
      const item = { ...signal, id: post.id, published: post.published }
      if (item.kind === 'completed') {
        const { published, plans, scope } = item
        s.completions.push({ published, plans, scope })
        s.completions = s.completions.slice(-24)
      }
      if (live(item, now)) s.queue.push(item)
    }
  }
  s.queue = s.queue.filter(item => !superseded(item)).sort(byPriority).slice(0, 24)
  s.seen = [...seen].slice(-1500)
  s.latestPublished = feed.posts[0].published
  s.source = feed.source
  s.lastSuccess = now
}

// One serialized writer. Checkpoint the outbox before network I/O, then each
// acceptance separately. A lost Bark acknowledgement can still cause a retry.
export async function run(storage, key, action, { now = Date.now, read = readFeed, push = bark } = {}) {
  const s = (await storage.get('radar')) ?? { queue: [] }
  const save = () => storage.put('radar', s)
  const result = (code = 200) => ({ code, data: code === 200 ? status(s, key) : { ok: false } })
  const start = now()
  if (action === 'status') return result()
  if (action === 'test') {
    if (!validKey(key)) return result(503)
    if (s.testAttempt && start - s.testAttempt < 30000) return result(429)
    s.testAttempt = start
    await save()
    const sent = await push(key, {
      title: 'Codex Radar · 测试通知', level: 'active',
      body: '云端推送测试 · 北京时间 ' + beijing(start) + '\n这是一条测试消息，不代表额度重置。'
    })
    if (!sent) return result(502)
    s.lastTest = now()
    await save()
    return result()
  }
  if (action === 'check') {
    if (s.manual && start - s.manual < minute) return result(429)
    s.manual = start
  }
  s.started ??= start
  s.lastAttempt = start
  s.error = null
  s.queue = s.queue.filter(item => live(item, start))
  await save()
  try {
    const feed = await read({ previousSource: s.source, latestPublished: s.latestPublished, now: start })
    ingest(s, feed, start)
  } catch {
    s.error = 'feed'
  }
  await save()
  // Previous delivery failures are retried even if today's feed is offline.
  for (const item of s.queue.slice(0, 3)) {
    if (live(item, now())) {
      if (!await push(key, message(item))) {
        s.error = 'push'
        continue
      }
      s.lastPush = now()
    }
    s.queue.splice(s.queue.indexOf(item), 1)
    await save()
  }
  s.failures = s.error ? (s.failures || 0) + 1 : 0
  await save()
  return result()
}
