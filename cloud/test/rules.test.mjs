import test from "node:test";
import assert from "node:assert/strict";
import { classify } from "../src/rules.mjs";

// Keep these cases aligned with Tests/UsageCoreTests/RadarRulesTests.swift.
const published = Date.parse("2026-12-27T01:21:52Z");
const summer = Date.parse("2026-07-02T18:00:00Z");

function single(text, kind, at = published) {
  const results = classify(text, at);
  assert.equal(results.length, 1, text);
  assert.equal(results[0].kind, kind, text);
  return results[0];
}

test("a second announcement uses the author's local day and comes first", () => {
  const text = "Plus reset was stuck, but done now. Tomorrow there is another one. Lands by 4pm PST.";
  assert.deepEqual(classify(text, published), [
    {
      kind: "upcoming", summary: "即将重置使用额度", plans: null, scope: null,
      expected: Date.parse("2026-12-28T00:00:00Z"), timing: "最迟",
    },
    {
      kind: "completed", summary: "已宣布完成额度重置", plans: "Plus", scope: null,
      expected: null, timing: null,
    },
  ]);

  const [future, past] = classify("We just reset Pro limits, and we'll reset them again in the next 5 hours.", published);
  assert.equal(past.kind, "completed");
  assert.equal(past.plans, "Pro");
  assert.equal(future.kind, "upcoming");
  assert.equal(future.timing, "最迟");
  assert.equal(future.scope, null);
  assert.equal(future.expected, published + 5 * 3600000);
});

test("a reply without a precise deadline stays unknown", () => {
  for (const text of ["Tomorrow, we reset again.", "@someone We will reset again tomorrow"]) {
    assert.deepEqual(single(text, "upcoming"), {
      kind: "upcoming", summary: "即将重置使用额度",
      plans: null, scope: null, expected: null, timing: null,
    });
  }
});

test("extracts explicit windows and plans, collapses repeated signals", () => {
  const past = single("We’ve just reset everyone's weekly and 5-hour Codex limits!", "completed");
  assert.equal(past.scope, "全部账号 · 5 小时额度 · 每周额度");
  const future = single("We'll reset Codex usage limits for Plus and Pro in 2 hours", "upcoming");
  assert.equal(future.plans, "Plus、Pro");
  assert.equal(future.expected, Date.parse("2026-12-27T03:21:52Z"));
  assert.equal(future.timing, "预计");
  for (const text of [
    "Codex rate limits have been reset.", "Reset landed!", "We reset all Codex limits.",
    "Your weekly Codex quota is now back to 100%.", "Reset landed! Reset landed!",
  ]) {
    assert.equal(single(text, "completed").expected, null);
  }
});

test("resolves relative, fixed offset and daylight-saving clocks against publication", () => {
  for (const [text, iso, label] of [
    ["Reset lands before 1pm PST today", "2026-07-02T21:00:00Z", "最迟"],
    ["Second reset landing tomorrow by 4pm PDT.", "2026-07-03T23:00:00Z", "最迟"],
    ["Global reset tomorrow around 4:30 PM PT", "2026-07-03T23:30:00Z", "约"],
    ["Codex reset at 20:15 UTC today", "2026-07-02T20:15:00Z", "预计"],
    ["Reset lands within the next 30 min.", "2026-07-02T18:30:00Z", "最迟"],
    ["Codex reset in about half an hour.", "2026-07-02T18:30:00Z", "约"],
    ["Reset tomorrow at noon UTC", "2026-07-03T12:00:00Z", "预计"],
    ["Reset on 2026-07-10 at 12:30am PT", "2026-07-10T07:30:00Z", "预计"],
    ["Codex reset in 1.5 hours.", "2026-07-02T19:30:00Z", "预计"],
    ["Global reset tonight at midnight ET.", "2026-07-03T04:00:00Z", "预计"],
    ["Reset tomorrow at 4 p.m. Pacific Time", "2026-07-03T23:00:00Z", "预计"],
    ["Reset on 2026-12-10 by 8:30am ET", "2026-12-10T13:30:00Z", "最迟"],
  ]) {
    const result = single(text, "upcoming", summer);
    assert.equal(result.expected, Date.parse(iso), text);
    assert.equal(result.timing, label, text);
  }
});

test("does not invent a clock or send an expired forecast", () => {
  for (const text of [
    "Global reset tomorrow at 4pm.", "Reset tomorrow by EOD.", "Reset tomorrow at 4 PT",
    "Reset tomorrow at 25:00 UTC", "Reset tomorrow by 3-5pm PST", "Reset tomorrow at 9am UTC+8",
    "Reset tomorrow in 10-20 minutes", "Reset tomorrow at 4pm CST",
    "Reset on 2027-02-29 at 9am PT", "Reset next week at 10:30am ET",
    "Global reset in 1 hour and 15 minutes", "Reset in 9999 hours",
  ]) {
    const result = single(text, "upcoming");
    assert.equal(result.expected, null, text);
    assert.equal(result.timing, null, text);
  }
  assert.deepEqual(classify("Reset at 2pm PST today", published), []);
  for (const [time, at] of [["1:30am", "2026-11-01T01:21:52Z"], ["2:30am", "2026-03-08T01:21:52Z"]]) {
    for (const zone of ["PT", "ET"]) {
      const result = single("Global reset tomorrow at " + time + " " + zone, "upcoming", Date.parse(at));
      assert.equal(result.expected, null);
    }
  }
});

test("extra resets and limits changes do not imply an account has recovered", () => {
  for (const text of [
    "Banked reset is online.", "A banked reset has been activated and will land by 4pm PT.",
    "You now get extra Codex credits!", "We've raised Codex usage limits for Plus.",
    "We are reducing weekly limits for Free users.", "Codex limits just doubled!",
    "To all ChatGPT Business teams. We have a banked reset for you.",
  ]) {
    assert.equal(single(text, "adjustment").expected, null, text);
  }
  const gift = single("For ChatGPT Business teams. We have a banked reset at no extra cost.", "adjustment");
  assert.equal(gift.plans, "Business");
});

test("ignores speculation, jokes, historical resets, personal changes and ordinary conversation", () => {
  for (const text of [
    "We might reset Codex limits tomorrow", "When is the next Codex reset?",
    "How about I reset every day.", "No reset tomorrow.", "I didn't reset any limits.",
    "We reset Codex limits last week.", "Yesterday we increased limits for Plus.",
    "I just reset my password for Codex.", "Reset your API keys in 20 minutes.",
    "At 4pm PST, something was pressed.", "Working on the sound for my reset button",
    "Back to 100%. What's everyone building?", "What if we doubled Codex limits?",
    "3x usage means resets hit harder.", "I wish we had higher usage limits.",
    "A banked reset is a useful tool.", "Can I use Codex after the reset tomorrow?",
    "We'll reset all limits tomorrow, just kidding.", "Plus reset got stuck.",
    "We reset weekly limits every week.", "It's a long way to the next reset.",
    "Codex usage increased after launch.", "We reset Codex limits last Friday!",
    "I just reset my Codex app.", "Limits reset every 5 hours.", "We should reset Plus tomorrow.",
    "https://example.org/reset-tomorrow @reset", "", null,
  ]) {
    assert.deepEqual(classify(text, published), [], String(text));
  }
  assert.deepEqual(classify("Reset landed!", NaN), []);
});
