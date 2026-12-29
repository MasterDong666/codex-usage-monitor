// Public endpoints only. Never fetch a URL supplied by a post, feed or caller.
const endpoints = {
  tibo: 'https://tibosay.com/api/codex/rss',
  fx: 'https://api.fxtwitter.com/2/profile/thsottiaux/statuses?with_replies=true&count=20',
  nitter: 'https://ruf.st/thsottiaux/with_replies/rss',
}
const maxBytes = 1_048_576
const futureSkew = 300_000
const postID = /^[1-9][0-9]{14,19}$/

function checkFresh(date, now) {
  const timestamp = Date.parse(date)
  if (!Number.isFinite(timestamp) || timestamp < now - 3_600_000 || timestamp > now + futureSkew)
    throw new Error('Stale feed')
}

async function download(source, now, fetcher) {
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), 10_000)
  try {
    const response = await fetcher(endpoints[source], {
      signal: controller.signal,
      redirect: 'manual', // Workers also on older compatibility dates. Reject non-200 below.
      headers: {
        'User-Agent': 'CodexRadar/1.1 (personal RSS reader)',
        Accept: source === 'fx' ? 'application/json' : 'application/rss+xml, application/xml, text/xml',
        'Cache-Control': 'no-cache',
      },
    })
    const h = response.headers
    if (response.status !== 200 || response.redirected || !response.body ||
        Number(h.get('content-length')) > maxBytes || Number(h.get('age')) > 3600)
      throw new Error('Invalid response')
    if (h.has('date')) checkFresh(h.get('date'), now)

    // Count decompressed bytes even when Content-Length is absent or misleading.
    const reader = response.body.getReader()
    const decoder = new TextDecoder('utf-8', { fatal: true })
    let size = 0, data = ''
    while (true) {
      const { value, done } = await reader.read()
      if (done) return data + decoder.decode()
      size += value.byteLength
      if (size > maxBytes) throw new Error('Feed too large')
      data += decoder.decode(value, { stream: true })
    }
  } catch (error) {
    controller.abort()
    throw error
  } finally {
    clearTimeout(timer)
  }
}

function fxPosts(data) {
  const { code, results } = JSON.parse(data)
  if (code !== 200 || !Array.isArray(results)) return []
  // Parent posts can appear as separate timeline entries. Never read quote/raw_text.
  return results.filter(r => r?.type === 'status' && typeof r.author?.screen_name === 'string' &&
    r.author.screen_name.toLowerCase() === 'thsottiaux' &&
    r.reposted_by == null && typeof r.text === 'string' && Number.isSafeInteger(r.created_timestamp))
    .map(r => ({
      id: r.id, text: r.text.trim(), published: r.created_timestamp * 1000,
      isReply: !!r.replying_to && typeof r.replying_to === 'object',
    }))
}

function rssPost(fields, source) {
  // Nitter uses legacy HTTP permalinks. Only extract the numeric ID, never follow them.
  const link = source === 'tibo'
    ? /^https:\/\/x\.com\/thsottiaux\/status\/(\d+)$/i
    : /^https?:\/\/(?:x\.com|nitter\.mizuki\.st|ruf\.st)\/thsottiaux\/status\/(\d+)(?:#m)?$/i
  const id = fields.link?.match(link)?.[1]
  const title = fields.title ?? ''
  const authors = [fields['dc:creator'], fields.author].filter(a => a !== undefined)
  if (!id || /^RT\s/i.test(title) || authors.some(a => a.toLowerCase() !== '@thsottiaux')) return
  if (!/(?:GMT|UTC|[+-]\d{4})$/.test(fields.pubDate)) return
  const published = Date.parse(fields.pubDate)
  if (source === 'nitter') {
    // Nitter's HTML description may contain entire quoted posts.
    if (!authors.length) return
    const prefix = /^R to @[a-zA-Z0-9_]+:\s*/
    return { id, published, text: title.replace(prefix, ''), isReply: prefix.test(title) }
  }
  // TiboSay titles include predictions. Exclude them, parent replies and the footer.
  const body = fields.description ?? ''
  const text = body.split(/💬 Replying to:|📊 Live Dashboard:/, 1)[0].trim()
  return { id, published, text, isReply: body.includes('💬 Replying to:') || body.startsWith('@') }
}

const entities = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'" }
const itemFields = new Set(['title', 'description', 'author', 'dc:creator', 'link', 'pubDate'])
function unescapeXML(text) {
  return text.replace(/&(amp|lt|gt|quot|apos|#\d+|#x[\da-fA-F]+);/g, (_, key) =>
    entities[key] ?? String.fromCodePoint(key.startsWith('#x') ? parseInt(key.slice(2), 16) : Number(key.slice(1))))
}

// Workers have no DOMParser. Accept only this RSS subset, skipping nested markup
// and treating CDATA as literal text. No DTDs, external entities or HTML parsing.
function rssPosts(xml, source, now) {
  const token = /([^<]+)|<!\[CDATA\[([\s\S]*?)\]\]>|<!--[\s\S]*?-->|<\?xml\s[^<>]*\?>|<(\/?)([\w:.-]+)(?:\s[^<>]*?)?(\/?)>/gy
  const stack = [], posts = []
  let fields, content = '', seenRoot = false
  if (xml.includes('\0')) throw new Error('Invalid XML')
  while (token.lastIndex < xml.length) {
    const match = token.exec(xml)
    if (!match) throw new Error('Invalid XML')
    const [, plain, cdata, closing, name, empty] = match
    if (!name) {
      if (!stack.length && (cdata != null || plain?.trim())) throw new Error('Invalid RSS')
      if ((stack.length === 4 && fields && itemFields.has(stack[3])) ||
          (stack.length === 3 && stack[2] === 'lastBuildDate'))
        content += cdata ?? unescapeXML(plain ?? '')
      continue
    }
    if (!closing) {
      if (!stack.length) {
        if (seenRoot || name !== 'rss') throw new Error('Invalid RSS root')
        seenRoot = true
      }
      if (stack.length >= 32) throw new Error('Invalid XML depth')
      stack.push(name)
      if (stack.length === 3 && stack[1] === 'channel' && name === 'item') fields = Object.create(null)
      if (stack.length <= 4) content = ''
      if (!empty) continue
    }
    if (stack.pop() !== name) throw new Error('Invalid XML structure')
    if (stack.length === 3 && fields && itemFields.has(name)) {
      if (name in fields) throw new Error('Duplicate RSS field')
      fields[name] = content.trim()
    } else if (stack.length === 2 && stack[1] === 'channel') {
      if (name === 'lastBuildDate') checkFresh(content.trim(), now)
      if (name === 'item') {
        const post = rssPost(fields, source)
        if (post) posts.push(post)
        fields = undefined
      }
    }
  }
  if (stack.length) throw new Error('Truncated RSS')
  return posts
}

export async function readFeed({ previousSource, latestPublished, now = Date.now(), fetcher = fetch } = {}) {
  const order = previousSource === 'tibo' ? ['fx', 'tibo', 'nitter'] : ['tibo', 'fx', 'nitter']
  const failed = []
  for (const source of order) {
    try {
      const data = await download(source, now, fetcher)
      const rows = source === 'fx' ? fxPosts(data) : rssPosts(data, source, now)
      const seen = new Set(), encoder = new TextEncoder()
      const posts = rows.filter(({ id, text, published }) => {
        if (typeof id !== 'string' || !postID.test(id) || seen.has(id) ||
            !text || /^RT\s+@/i.test(text) || encoder.encode(text).length > 32_768 ||
            !(published > 0 && published <= now + futureSkew)) return false
        seen.add(id)
        return true
      }).sort((a, b) => b.published - a.published).slice(0, 200)
      // A quiet timeline is valid. A feed that moved backwards isn't.
      if (posts.length && (latestPublished == null || posts[0].published >= latestPublished))
        return { source, posts, failed }
    } catch {
      // No upstream content, URLs or transport errors in logs or status responses.
    }
    failed.push(source)
  }
  throw new Error('No usable public feed')
}
