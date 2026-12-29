# Design notes

The app answers two separate questions. Which window is limiting an account now? Has a public announcement given a reason to check again?

~~~mermaid
flowchart LR
    CLI[Signed local Codex] -->|JSON over stdio| Q[Identity and quota validation]
    Q --> S[Per-profile snapshot and SQLite history]
    S --> UI[Menu bar and charts]
    F[Public HTTPS feeds] --> R[Author filter and local rules]
    R --> A[Deduplicated archive]
    A --> UI
    A -->|Completion report| V[Request a new quota read]
    V --> CLI
~~~

## Account reads

[CodexClient](../Sources/UsageCore/CodexClient.swift) verifies the executable's signing requirement before launch. Each process receives an allowlisted environment, a selected home and a fixed working directory. Requests and responses use local pipes. Cancellation, timeouts and bounded frames keep a broken peer from blocking the UI indefinitely.

A reading checks the user identity before and after fetching limits, and validates the workspace against the locally bound profile when available. A changed identity hides the previous snapshot. A failed connection can leave a timestamped historical reading in the panel. A missing field cannot turn into a valid zero or full quota.

[MonitorModel](../Sources/Monitor/MonitorModel.swift) limits parallel account reads to two. The next scheduled read considers the selected interval and actual window deadlines. A passed deadline invalidates the old value even in manual mode.

## History

[History](../Sources/UsageCore/History.swift) keeps a separate SQLite database for each profile. Samples belong to a quota pool and duration. The displayed decline sums only decreases between samples with the same unexpired reset deadline. Gaps, replenishments and changing windows limit what can be inferred. The graph downsamples by retaining local extrema.

## Public reports

[RadarFeed](../Sources/UsageCore/RadarFeed.swift) reads public timelines and filters parents, reposts and provider annotations. [RadarRules](../Sources/UsageCore/RadarRules.swift) can return both a completion report and an upcoming event for one post. Relative times are anchored to publication. Ambiguous wall times have no countdown.

[RadarArchive](../Sources/UsageCore/RadarArchive.swift) rotates providers and rejects a timeline older than the latest known post. It stores up to 200 posts and 2,048 IDs. Persistence precedes notification. A crash between those operations can suppress a notification. Old initial imports are quiet except for fresh announcements and still-actionable forecasts.

Only a newly read account snapshot can establish an observed increase. A full balance, missing baseline or delayed rollout may prevent confirmation. Public providers may omit replies or stop working. The UI keeps the last successful check separate from the latest attempt.

## Optional cloud monitor

A five-minute Cron Trigger calls one named SQLite Durable Object. The [feed adapter](../cloud/src/feeds.mjs) alternates TiboSay RSS and FxEmbed, with Nitter as a fallback. It rejects malformed, stale and regressing timelines. The [rule port](../cloud/src/rules.mjs) follows the desktop rules. It handles only public text. The desktop account reader has no cloud equivalent.

The [monitor](../cloud/src/monitor.mjs) serializes checks and tests, remembers up to 1,500 IDs and checkpoints a bounded outbox of 24 signals before sending. It retains recent completion timestamps to suppress older matching forecasts across mirrors. The first import skips posts older than five minutes. Later scans can catch up on two hours of posts. Each poll tries up to three deliveries, with forecasts first. An explicit deadline expires a forecast. Other signals expire after two hours. Failed deliveries are retried even when the next feed request fails. Each positive acknowledgement is persisted separately. A lost acknowledgement can cause a duplicate. Prolonged outages, bursts and mirror omissions can lose messages.

The [Worker](../cloud/src/worker.mjs) accepts a bearer token on GET /v1/status, POST /v1/test and POST /v1/check. The last two accept no payload and are limited to one attempt per 30 and 60 seconds respectively. The Mac client only uses the first two. Status never contains posts or secrets. The test route sends a fixed notification. A check reads fixed public sources and can dispatch real alerts. Cron runs independently of all three routes.

Run `node --test cloud/test/*.test.mjs` to exercise the Worker logic offline. The fixtures use invented IDs and text. The deployable module imports only Cloudflare runtime primitives and repository files.
