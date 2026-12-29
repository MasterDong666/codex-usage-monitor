import test from 'node:test'
import assert from 'node:assert/strict'
import { bark, beijing, message, run } from '../src/monitor.mjs'

const minute = 60000
const start = Date.UTC(2026, 0, 1, 16, 30)
const key = 'k'.repeat(28)
const forecast = 'We will reset Codex limits for Plus in 20 minutes.'
const completed = 'We have reset Codex limits for Plus.'
const post = (text, offset, id = 1) => ({ text, id: String(10n ** 18n + BigInt(id)), published: start + offset * minute })

function make() {
  let state
  const store = { get: () => structuredClone(state), put: (_, data) => { state = structuredClone(data) } }
  const sent = []
  const tick = (offset, posts, { action = 'cron', ok = true, source = 'tibo', secret = key } = {}) =>
    run(store, secret, action, {
      now: () => start + offset * minute,
      read: async () => { if (!posts) throw Error('offline'); return { source, posts } },
      push: async (_key, msg) => { sent.push(msg); return ok }
    })
  return { tick, sent, state: () => state }
}

test('Beijing date rollover, no raw text, fixed original URL, no private fields', async () => {
  const { tick, sent, state } = make()
  const item = post(forecast + ' See https://example.com/private', 0)
  const { data } = await tick(0, [item])
  assert.equal(beijing(start), '01-02 00:30')
  assert.equal(sent[0].url, 'https://x.com/thsottiaux/status/' + item.id)
  assert.match(sent[0].body, /01-02 00:50.*01-02 00:30.*北京时间/)
  assert.match(sent[0].body, /Plus/)
  assert.equal(sent[0].level, 'timeSensitive')
  assert.equal(data.lastPush, start)
  assert.equal(data.lastTest, null)
  assert.doesNotMatch(JSON.stringify([sent, state(), data]), /example\.com|We will|kkkkkk/)
  assert.doesNotMatch(JSON.stringify(data), /seen|queue|published|plans/)
  assert.match(message({kind:'upcoming', published:start}).body, /时间未知/)
})

test('baseline, failover, replay, refresh and out-of-order completion', async () => {
  const { tick, sent } = make()
  await tick(0, [post(completed, 0), post(forecast, -20, 2)])
  await tick(5, [post(completed, 0), post(forecast, -3, 3), post(completed, -10, 4)], { source:'fx' })
  assert.equal(sent.length, 1)
  assert.match(sent[0].title, /完成/)
  await tick(10, [post(forecast, 8, 5)])
  await tick(15, [post(forecast, 8, 5)])
  assert.equal(sent.length, 2)
})

test('outbox survives exceptions in feed and does not replay accepted notices', async () => {
  const { tick, sent } = make()
  const initial = await tick(0, [post(forecast,0)], { ok:false })
  assert.equal(initial.data.error, 'push')
  assert.equal(initial.data.pending, 1)
  assert.equal(initial.data.lastPush, null)
  const retry = await tick(5)
  assert.equal(retry.data.error, 'feed')
  assert.equal(retry.data.lastSuccess, start)
  assert.equal(retry.data.failures, 2)
  assert.equal(retry.data.pending, 0)
  const recovered = await tick(10, [post(forecast,0)])
  assert.equal(recovered.data.failures, 0)
  assert.equal(recovered.data.lastPush, start + 5 * minute)
  assert.equal(sent.length, 2)
})

test('do not push expired forecasts, do not conflate multiple events from one post', async () => {
  const { tick, sent } = make()
  await tick(0, [post(forecast,0)], { ok:false })
  await tick(20, [post(forecast,0)])
  assert.equal(sent.length, 1)
  await tick(25, [post(completed + ' ' + forecast, 25, 3)])
  assert.equal(sent.length, 3)
  assert.match(sent[1].title, /即将/)
  assert.match(sent[2].title, /完成/)
})

test('status is read-only, test is gated, throttled and not an announcement', async () => {
  const { tick, sent, state } = make()
  assert.equal((await tick(0, [], { action:'status', secret:'' })).data.configured, false)
  assert.equal(state(), undefined)
  assert.equal((await tick(0, [], { action:'test', secret:'' })).code, 503)
  assert.equal((await tick(0, [], { action:'test', ok:false })).code, 502)
  assert.equal((await tick(0, [], { action:'test' })).code, 429)
  const { data } = await tick(1, [], { action:'test' })
  assert.equal(data.lastTest, start + minute)
  assert.equal(data.lastPush, null)
  assert.equal(data.lastSuccess, null)
  assert.equal(sent.length, 2)
  assert.match(sent[1].title, /测试/)
  await tick(2,[post('hello', 0)],{action:'check'})
  assert.equal((await tick(2,[post('hello',0)],{action:'check'})).code,429)
})

test('Bark accepts only a small successful JSON acknowledgement, redirects cannot carry the key', async () => {
  for (const [code, body, accepted] of [
    [200, '{"code":200}',true], [200, '{"code":400}',false], [500, '{"code":200}',false],
    [302, '{"code":200}',false], [200,'malformed',false], [200, ' '.repeat(8200)+'{"code":200}',false]
  ]) {
    let opts, target
    const ok = await bark(key,{title:'test'}, async (url, options) => {
      opts = options
      target = url
      return new Response(body, { status:code })
    })
    assert.equal(target, 'https://api.day.app/push')
    assert.equal(opts.method, 'POST')
    assert.equal(opts.redirect, 'manual')
    assert.equal(JSON.parse(opts.body).device_key, key)
    assert.equal(ok, accepted)
  }
  assert.equal(await bark(key,{}, async () => {throw Error('offline')}),false)
})
