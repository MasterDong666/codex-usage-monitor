import test from 'node:test'
import assert from 'node:assert/strict'
import { readFeed } from '../src/feeds.mjs'

const date = 'Tue, 14 Nov 2023 22:13:20 GMT'
const now = Date.parse(date)
const id = '1800000000000000001'
const next = '1800000000000000002'
const link = 'https://x.com/thsottiaux/status/' + id
const item = (content, url = link) =>
  '<item><link>' + url + '</link><pubDate>' + date + '</pubDate>' + content + '</item>'
const rss = items => '<?xml version="1.0"?><rss><channel>' + items + '</channel></rss>'
const tibo = rss(item('<description>Available</description>'))
const fx = {
  id, type: 'status', text: 'Available', author: { screen_name: 'thsottiaux' },
  created_timestamp: now / 1000,
}
const json = rows => JSON.stringify({ code: 200, results: rows })

test('TiboSay strips title predictions, parent text and service footer before classification', async () => {
  const data = rss('<lastBuildDate>' + date + '</lastBuildDate>' +
    item('<title>Codex reset today</title><description><![CDATA[@user Hi & bye.\n\n💬 Replying to: Codex reset today\n📊 Live Dashboard: https://example.org]]></description>') +
    item('<description>duplicate id</description>') +
    item('<description>Fine &#x26; calm &#33; 📊 Live Dashboard: ignore</description>', link.replace(id, next)))
  const result = await readFeed({ now, fetcher: () => new Response(data) })
  assert.deepEqual(result, {
    source: 'tibo', failed: [],
    posts: [
      { id, text: '@user Hi & bye.', published: now, isReply: true },
      { id: next, text: 'Fine & calm !', published: now, isReply: false },
    ],
  })
})

test('FxEmbed takes only own top-level text, orders posts and excludes reposts and invalid IDs', async () => {
  const data = json([
    { ...fx, id: next, created_timestamp: now / 1000 - 60 },
    { ...fx, author: { screen_name: 'other' } }, { ...fx, type: 'user' },
    { ...fx, text: 'RT @other: news' }, { ...fx, reposted_by: { name: 'other' } },
    { ...fx, text: 'Hi', replying_to: {}, quote: { text: 'Codex just reset' }, raw_text: 'Codex just reset' },
    { ...fx, id: Number(id) }, { ...fx, id: '0000000000000000001' }, { ...fx, id: id + '/?link' },
    { ...fx, id: '1800000000000000003', created_timestamp: now / 1000 + 301 },
  ])
  const result = await readFeed({ now, previousSource: 'tibo', fetcher: () => new Response(data) })
  assert.deepEqual(result, {
    source: 'fx', failed: [],
    posts: [
      { id, text: 'Hi', published: now, isReply: true },
      { id: next, text: 'Available', published: now - 60_000, isReply: false },
    ],
  })
})

test('Nitter requires matching creator and link, and reads only the plain title', async () => {
  const author = '<dc:creator>@thsottiaux</dc:creator>'
  const title = '<title>R to @user: Fine &amp; calm<quote>Codex just reset</quote></title>'
  const data = rss(
    item(title) + item(title + '<author>@other</author>') +
    item(title + author, link.replace('thsottiaux', 'other')) +
    item(author + '<title>RT by @thsottiaux: Codex reset</title>') +
    item(author + title + '<description><![CDATA[<blockquote>Codex reset</blockquote>]]></description>',
      'http://nitter.mizuki.st/thsottiaux/status/' + id + '#m'))
  const result = await readFeed({ now, fetcher: url => {
    if (new URL(url).hostname !== 'ruf.st') throw new Error('Offline')
    return new Response(data)
  } })
  assert.deepEqual(result, {
    source: 'nitter', failed: ['tibo', 'fx'],
    posts: [{ id, text: 'Fine & calm', published: now, isReply: true }],
  })
})

test('fixed HTTPS hosts, no credentials, no redirects, alternate main sources and fall back', async () => {
  const requests = []
  const fetcher = (url, options) => {
    requests.push({ url, options })
    if (url.includes('api.fxtwitter.com')) return Response.redirect('https://example.org/')
    return new Response(tibo)
  }
  const result = await readFeed({ now, previousSource: 'tibo', fetcher })
  assert.deepEqual(result.failed, ['fx'])
  assert.equal(result.source, 'tibo')
  await readFeed({ now, previousSource: 'fx', fetcher })
  assert.deepEqual(requests.map(r => r.url), [
    'https://api.fxtwitter.com/2/profile/thsottiaux/statuses?with_replies=true&count=20',
    'https://tibosay.com/api/codex/rss', 'https://tibosay.com/api/codex/rss',
  ])
  for (const { options } of requests) {
    assert.equal(options.redirect, 'manual')
    assert.ok(options.signal instanceof AbortSignal)
    assert.deepEqual(Object.keys(options.headers).sort(), ['Accept', 'Cache-Control', 'User-Agent'])
  }
})

test('quiet accounts stay valid but a feed older than the saved high-water mark fails over', async () => {
  const fetcher = url => new Response(url.includes('tibosay') ? tibo : json([{ ...fx, created_timestamp: now / 1000 + 1 }]))
  const later = now + 5 * 86_400_000
  const quiet = await readFeed({ now: later, latestPublished: now, fetcher })
  assert.equal(quiet.source, 'tibo')
  const behind = await readFeed({ now: later, latestPublished: now + 1000, fetcher })
  assert.equal(behind.source, 'fx')
  assert.deepEqual(behind.failed, ['tibo'])
})

test('reject stale caches, malformed or untrusted XML, invalid encoding and oversized bodies', async () => {
  const stale = new Date(now - 3_601_000).toUTCString()
  const invalid = [
    () => new Response(tibo, { headers: { Age: '3601' } }),
    () => new Response(tibo, { headers: { Date: stale } }),
    () => new Response(tibo, { headers: { 'Content-Length': '1048577' } }),
    () => new Response(tibo + ' '.repeat(1_048_576)),
    () => new Response(new Blob([new Uint8Array([255]), tibo])),
    () => new Response('<!DOCTYPE rss [<!ENTITY a "secret">]>' + tibo),
    () => new Response(tibo.replace('<channel>', '<channel><lastBuildDate>' + stale + '</lastBuildDate>')),
    () => new Response(tibo.replace('x.com/', 'x.com@example.org/')),
    () => new Response(tibo.replace('x.com/', 'x.com.evil.example.org/')),
    () => new Response(tibo.replace('thsottiaux', 'other')),
    () => new Response(tibo.replace('Available', 'RT @other: Codex reset')),
    () => new Response(tibo.replace('Available', 'a'.repeat(32_769))),
    () => new Response(tibo.replace('</channel>', '')),
    () => new Response(tibo.replace('<item>', '<item><link>' + link + '</link>')),
    () => new Response(rss('<description><![CDATA[' + item('fake') + ']]></description>')),
    () => new Response('blocked', { status: 429 }),
    () => { throw new Error('private upstream detail') },
  ]
  for (const fetcher of invalid)
    await assert.rejects(readFeed({ now, fetcher }), { message: 'No usable public feed' })
})
