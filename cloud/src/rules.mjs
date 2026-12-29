// The Worker counterpart of Sources/UsageCore/RadarRules.swift. Only pass
// the author's own text. A completion signal reports an announcement, never
// the state of an individual subscription. All timestamps are Unix milliseconds.
export function classify(text, published) {
  if (typeof text !== "string" || !Number.isFinite(published) ||
      !Number.isFinite(new Date(published).getTime())) return [];

  const sentences = text.slice(0, 4096).toLowerCase()
    .replace(/https?:\/\/\S+|@\w+/g, " ")
    .replace(/[‘’]/g, "'")
    .replace(/[‐‑–—]/g, "-")
    .replace(/([ap])\.m\./g, "$1m")
    .replace(/\bat no extra (?:charge|cost)\b/g, "for free")
    .replace(/,? (?:and|then) (?=(?:we'll|we will|i'll|i will) reset\b)/g, "|")
    .replace(/(\?\s*|[!;\n]+|\.(?!\d))/g, "$1|")
    .replace(/\s+/g, " ")
    .split("|")
    .map(s => s.replace(/^[ .!,;]+|[ .!,;]+$/g, ""))
    .filter(Boolean);

  const signals = [];
  const seen = new Set();
  let priorReset = false;
  for (const [i, sentence] of sentences.entries()) {
    const followsReset = priorReset;
    priorReset = false;
    if (excluded(sentence)) continue;
    // "Another one" can have a separate deadline, sometimes in the next sentence.
    let clause = followsReset
      ? sentence.replace(/\b(another|second|next) one\b/g, "$1 reset")
      : sentence;
    const next = sentences[i + 1];
    if (next && /^(?:it |this one )?(?:lands?|landing|arrives?|arriving|at|by|before|around) /.test(next)
        && !/\breset/.test(next) && !excluded(next)) {
      clause += " " + next;
    }
    const result = detect(clause);
    if (!result) continue;
    const [kind, summary] = result;
    const eta = kind === "upcoming" ? estimate(clause, published) : null;
    if (eta && eta.expected <= published) continue;
    let plans = extractPlans(clause);
    if (!plans && i > 0 && /^(?:to |for |hey )/.test(sentences[i - 1])) {
      plans = extractPlans(sentences[i - 1]);
    }
    const signal = {
      kind, summary, plans, scope: extractScope(clause),
      expected: eta?.expected ?? null, timing: eta?.timing ?? null,
    };
    const key = JSON.stringify(signal);
    if (!seen.has(key)) {
      signals.push(signal);
      seen.add(key);
    }
    priorReset = kind !== "adjustment";
  }
  return signals.sort((a, b) => Number(b.kind === "upcoming") - Number(a.kind === "upcoming"));
}

function excluded(s) {
  return s.includes("?") ||
    /\b(?:no|not|never|without|wasn't|hasn't|haven't|didn't|don't|can't|won't|isn't|wouldn't|aren't|couldn't|shouldn't|cancelled|canceled|delayed|postponed)\b/.test(s) ||
    /\b(?:if|unless|maybe|perhaps|might|could|would|should we|we should|wish|hope|hoping|i think|thinking about|considering|joke|kidding|jk|rumou?rs?|imagine|how about|what if)\b/.test(s) ||
    /\b(?:remember|previously|yesterday|ago|last (?:time|night|week|month|year|\w+day)|used to|daily at|every (?:single |[0-9]+ )?(?:hours?|days?|weeks?|months?))\b/.test(s) ||
    /\b(?:passwords?|api keys?|api rate limits?|git|hard reset|factory reset|reset button|caches?|billing cycle|context window|settings|sessions?|servers?)\b/.test(s) ||
    /\b(?:my|his|her|your own) (?:codex |chatgpt )?(?:accounts?|app|usage|credits?|limits?|quota)\b/.test(s);
}

function detect(s) {
  if (/\b(?:banked|on-demand|redeemable|bonus|extra) (?:codex )?resets?\b/.test(s)) {
    if (/\b(?:online|live|activated|available|landed|landing|loaded|added|adding|giving|granted|shipped|credited|gets?|receive|arriv\w+|rolling out|we have|you have)\b/.test(s)) {
      return ["adjustment", "公布额外的额度重置机会"];
    }
    return null;
  }

  const quota = /\b(?:codex|limits?|usage|quotas?|credits?|allowance)\b/.test(s);
  if (quota && /\b(?:limits?|quota|credits?) (?:are |is )?(?:now )?(?:back to 100%|fully restored|fully replenished)/.test(s)) {
    return ["completed", "已宣布恢复使用额度"];
  }
  if (/\breset(?:s|ting)?\b/.test(s)) {
    const target = quota || /\b(?:global|everyone|all users|all accounts|plus|pro|weekly|5[- ]hour)\b/.test(s);
    const announcement = target ||
      /^(?:tomorrow,? )?(?:there is )?(?:(?:the|a|another|second|next|first|full|one more) )?reset\b/.test(s) ||
      /\b(?:we|i)(?:'ll| will)? reset (?:them |it )?(?:again|tomorrow|tonight)\b/.test(s);
    const landed = /\b(?:reset (?:has |just |is |was |is now )?(?:landed|done|completed?|live|finished|rolled out)|done now|reset successful|successfully reset|just reset|reset (?:is )?now live)\b/.test(s);
    if (announcement && landed) return ["completed", "已宣布完成额度重置"];

    const future = /\b(?:tomorrow|tonight|later today|soon|(?:in|within) (?:the next |about |around )?(?:\d+|an? |one |two |three |half )|(?:at|by|before|around) (?:\d|noon|midnight))/.test(s) ||
      /\breset (?:lands? |landing )?(?:today|this (?:evening|afternoon)|next week)$/.test(s);
    const plan = /\b(?:(?:will|going to|we'll|i'll|scheduled to) (?:be )?reset|(?:we're|i'm|we are|i am) resetting)\b/.test(s) ||
      /\breset (?:will (?:land|happen|roll)|is (?:scheduled|coming)|coming|planned|scheduled)\b/.test(s);
    if (announcement && (plan || future)) return ["upcoming", "即将重置使用额度"];

    const past = /\b(?:(?:we've|i've|we have|i have|we|i) (?:now |also |just )?reset|(?:have been|has been|were|was|are|is) (?:just |now |fully )?reset)\b/.test(s) ||
      /\b(?:limits?|quota) reset(?: now| just now)?$|\breset for everyone$/.test(s);
    if (target && past) return ["completed", "已宣布完成额度重置"];
  }
  if (!quota) return null;
  if (/\b(?:extra|additional|bonus|free|more) (?:codex )?(?:usage|credits?|quota|tokens?)\b/.test(s) &&
      /\b(?:gets?|getting|giving|granted|added|adding|available|receive|included|offering|now|live|giving away)\b/.test(s)) {
    return ["adjustment", "公布额外使用额度"];
  }
  const cap = /\b(?:limits?|quotas?|allowances?|credits?)\b/.test(s);
  if ((cap && /\b(?:increas(?:ed|ing)|rais(?:ed|ing)|boost(?:ed|ing)|doubl(?:ed|ing)|tripl(?:ed|ing)|lifted|upped)\b/.test(s)) ||
      /\b(?:now|giving|gets?|getting|announcing|enjoy)\b.*\b\d+x (?:codex )?(?:usage|limits?|quota)\b/.test(s)) {
    return ["adjustment", "宣布提高使用额度"];
  }
  if (cap && /\b(?:adjusted|adjusting|lowered|lowering|reduced|reducing|changed|changing|removed|removing|unlimited)\b/.test(s)) {
    return ["adjustment", "宣布调整使用限制"];
  }
  return null;
}

const planPatterns = [
  ["Plus", /\bplus\b/], ["Pro", /\bpro\b/], ["Business", /\bbusiness\b/],
  ["Enterprise", /\benterprise\b/], ["Edu", /\bedu\b/],
  ...["Free", "Go", "Team"].map(name => {
    const tier = name.toLowerCase();
    return [name, new RegExp("\\b(?:chatgpt " + tier + "|" + tier + " (?:tier|plan|users?|accounts?))\\b")];
  }),
];

function extractPlans(s) {
  return planPatterns.filter(([, pattern]) => pattern.test(s)).map(([name]) => name).join("、") || null;
}

function extractScope(s) {
  const values = [];
  if (/\b(?:all|every) paid\b/.test(s)) values.push("所有付费账号");
  else if (/\b(?:global|everyone|everybody|(?:all|every) (?:codex |chatgpt )?(?:users?|accounts?|plans?))\b/.test(s)) {
    values.push("全部账号");
  }
  // A delay of five hours says nothing about the affected quota window.
  const scope = s.replace(/\b(?:in|within|for) (?:the next |about |around )?(?:5|five|7|seven)[- ]?(?:hours?|hrs?|h|days?)\b/g, "");
  if (/\b(?:5|five)[- ]?(?:hours?|hrs?|h)\b/.test(scope)) values.push("5 小时额度");
  if (/\bdaily\b/.test(scope)) values.push("每日额度");
  if (/\b(?:weekly|(?:7|seven)[- ]?days?)\b/.test(scope)) values.push("每周额度");
  if (/\bmonthly\b/.test(s)) values.push("每月额度");
  return values.join(" · ") || null;
}

const HOUR = 3600000;
const DAY = 24 * HOUR;
const fixedHours = { pst: -8, pdt: -7, est: -5, edt: -4, gmt: 0, utc: 0 };
// Construct these once at module load so a scheduled call only formats the
// wall time. Use the runtime's time-zone data instead of hardcoding DST dates.
function clockFormatter(timeZone) {
  return new Intl.DateTimeFormat("en-US", {
    timeZone, year: "numeric", month: "numeric", day: "numeric",
    hour: "numeric", minute: "numeric", hourCycle: "h23",
  });
}
const pacific = clockFormatter("America/Los_Angeles");
const eastern = clockFormatter("America/New_York");

// Represent local calendar components on a UTC clock so day arithmetic is
// independent of the runtime's local zone.
function localClock(timestamp, zone) {
  if (zone in fixedHours) return timestamp + fixedHours[zone] * HOUR;
  const formatter = zone === "et" ? eastern : pacific;
  const parts = {};
  for (const {type, value} of formatter.formatToParts(timestamp)) {
    if (type !== "literal") parts[type] = Number(value);
  }
  return Date.UTC(parts.year, parts.month - 1, parts.day, parts.hour, parts.minute);
}

function resolveClock(wall, zone) {
  if (zone in fixedHours) return wall - fixedHours[zone] * HOUR;
  // PT and ET can observe either standard or daylight time. On a transition
  // day a wall clock can match zero or two instants. Neither is a safe ETA.
  const hours = zone === "et" ? [4, 5] : [7, 8];
  const candidates = hours.map(h => wall + h * HOUR).filter(t => localClock(t, zone) === wall);
  return candidates.length === 1 ? candidates[0] : null;
}

function estimate(s, published) {
  const relative = /\b(in|within)(?: the next)?(?: (about|around|roughly|approximately))? (\d+(?:\.\d+)?|an?|one|two|three|half an?) ?(minutes?|mins?|m|hours?|hrs?|h)\b/.exec(s);
  if (relative && !/\b(?:minutes?|hours?) (?:and )?\d/.test(s)) {
    const [matched, prefix, approx, amount, unit] = relative;
    const words = { a: 1, an: 1, one: 1, two: 2, three: 3, "half an": 0.5 };
    const value = words[amount] ?? Number(amount);
    const delay = value * (unit.startsWith("h") ? HOUR : 60000);
    if (!(delay > 0 && delay <= 31 * DAY)) return null;
    const deadline = prefix === "within" || matched.startsWith("in the next");
    return {expected: published + Math.round(delay), timing: deadline ? "最迟" : approx ? "约" : "预计"};
  }

  const clock = /\b(?:(by|before|around|about|at|approximately) )?(?:(noon|midnight)|(\d{1,2})(?::(\d{2}))? ?([ap]m)?) ?(utc|gmt|pst|pdt|pt|pacific time|est|edt|et)\b(?! *[+-]\d)/.exec(s);
  if (!clock || /\b(?:mon|tues|wednes|thurs|fri|satur|sun)day\b|\bnext (?:month|week)\b|\d+ ?(?:[ap]m)? ?(?:-|to|or) ?\d+[: ]?(?:\d\d)? ?(?:[ap]m|utc|gmt|pst|pdt|pt)\b/.test(s)) return null;
  const [, qualifier, named, hours, minutes, half, zone] = clock;
  let hour = Number(hours ?? (named === "noon" ? 12 : 0));
  const minute = Number(minutes ?? 0);
  if (half) {
    if (hour < 1 || hour > 12) return null;
    hour = hour % 12 + (half === "pm" ? 12 : 0);
  } else if (!named && !minutes && hour >= 1 && hour <= 12) {
    return null;
  }
  if (hour >= 24 || minute >= 60) return null;

  const explicit = /\b(\d{4}-\d\d-\d\d)\b/.exec(s);
  let date;
  if (explicit) {
    date = Date.parse(explicit[1] + "T00:00:00Z");
    if (!Number.isFinite(date) || new Date(date).toISOString().slice(0, 10) !== explicit[1]) return null;
  } else {
    if (/\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]* \d|\d{1,2}\/\d{1,2}|day after tomorrow/.test(s)) return null;
    date = Math.floor(localClock(published, zone) / DAY) * DAY;
    if (/\btomorrow\b/.test(s) || (named === "midnight" && /\btonight\b/.test(s))) date += DAY;
  }
  const expected = resolveClock(date + hour * HOUR + minute * 60000, zone);
  if (expected === null) return null;
  const timing = ["before", "by"].includes(qualifier) ? "最迟" :
    ["around", "about", "approximately"].includes(qualifier) ? "约" : "预计";
  return {expected, timing};
}
